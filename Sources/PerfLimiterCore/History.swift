// History.swift — one bounded, timestamped sample stream for every chart and "What changed?".
//
// Rules this file keeps (brief §08):
//   • Nothing is invented. A minute with no readings is a gap; it is never filled in.
//   • Energy (Wh) is power added up over observed seconds only — never across sleep or a gap.
//   • Short spikes survive: every bucket keeps its minimum and maximum, not only its average.
//   • Bounded memory and disk: 15 minutes of 1-second readings in memory, one small line per
//     minute on disk, dropped after the retention period the person chose.
//   • Only numbers and PerfLimiter's own event sentences are stored. No app names, window titles,
//     URLs, serial numbers or other identifiers.
import Foundation

public enum HistoryMetric: String, CaseIterable, Codable, Sendable {
    case systemPower, cpuPower, gpuPower, cpuUsage, gpuUsage, memoryUsed, batteryCharge, temperature
    /// The GPU level that was asked for and the power target really held, while there is one.
    case gpuAsked, gpuCap
    /// The CPU level asked for and how many apps had a budget, while there is one; and the fastest fan.
    case cpuAsked, appBudgets, fanSpeed
    /// What macOS says about memory: 1 normal, 2 warning, 4 critical. Told in words, never as a mean.
    case memoryPressure

    public var title: String {
        switch self {
        case .systemPower: return "Whole Mac power"
        case .cpuPower: return "CPU power"
        case .gpuPower: return "GPU power"
        case .cpuUsage: return "CPU use"
        case .gpuUsage: return "GPU use"
        case .memoryUsed: return "Memory used"
        case .batteryCharge: return "Battery charge"
        case .temperature: return "Chip temperature"
        case .gpuAsked: return "GPU level asked for"
        case .gpuCap: return "GPU power target held"
        case .cpuAsked: return "CPU level asked for"
        case .appBudgets: return "Apps with a budget"
        case .fanSpeed: return "Fan speed (fastest fan)"
        case .memoryPressure: return "Memory pressure"
        }
    }
    public var unit: String {
        switch self {
        case .systemPower, .cpuPower, .gpuPower, .gpuCap: return "W"       // a target is not energy used
        case .cpuUsage, .gpuUsage, .batteryCharge, .gpuAsked, .cpuAsked: return "%"
        case .appBudgets: return "apps"
        case .fanSpeed: return "rpm"
        case .memoryUsed: return "GB"
        case .temperature: return "°C"
        case .memoryPressure: return "level"
        }
    }
    /// A step on a short scale of words, where only the highest one says something about a stretch of time.
    public var isLevel: Bool { self == .memoryPressure }
    /// True for metrics measured in watts, where energy (Wh) can be added up.
    public var isPower: Bool { self == .systemPower || self == .cpuPower || self == .gpuPower }
}

/// One reading. A metric that was not available at that moment is simply absent.
public struct HistorySample: Sendable, Equatable {
    public var time: Date
    public var values: [HistoryMetric: Double]
    /// How far apart readings were meant to be when this one was taken.
    public var every: TimeInterval
    /// Metrics whose value here was estimated, not measured.
    public var estimated: Set<HistoryMetric>
    public init(time: Date, values: [HistoryMetric: Double], every: TimeInterval = 1, estimated: Set<HistoryMetric> = []) {
        self.time = time; self.values = values; self.every = every; self.estimated = estimated
    }
}

public struct Stat: Codable, Sendable, Equatable {
    public var min: Double, max: Double, sum: Double, n: Int
    public var mean: Double { n > 0 ? sum / Double(n) : 0 }
    public init(_ v: Double) { min = v; max = v; sum = v; n = 1 }
    public mutating func add(_ v: Double) { min = Swift.min(min, v); max = Swift.max(max, v); sum += v; n += 1 }
    public mutating func merge(_ o: Stat) { min = Swift.min(min, o.min); max = Swift.max(max, o.max); sum += o.sum; n += o.n }

    // Saved compactly as [min, max, sum, n], rounded to 0.01 — about a third of the keyed form.
    private enum Keys: String, CodingKey { case min, max, sum, n }
    private static func r(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(Self.r(min)); try c.encode(Self.r(max)); try c.encode(Self.r(sum)); try c.encode(n)
    }
    public init(from decoder: Decoder) throws {
        if var c = try? decoder.unkeyedContainer() {
            min = try c.decode(Double.self); max = try c.decode(Double.self); sum = try c.decode(Double.self); n = try c.decode(Int.self)
        } else {
            let c = try decoder.container(keyedBy: Keys.self)       // lines written by an earlier build
            min = try c.decode(Double.self, forKey: .min); max = try c.decode(Double.self, forKey: .max)
            sum = try c.decode(Double.self, forKey: .sum); n = try c.decode(Int.self, forKey: .n)
        }
    }
}

/// One minute of readings, summarised.
public struct HistoryBucket: Codable, Sendable, Equatable {
    /// Start of the minute, seconds since 1970.
    public var t: Int
    /// Seconds actually observed inside this minute (0…60).
    public var seconds: Double
    public var stats: [String: Stat]
    /// Watt-seconds added up over observed seconds, per power metric.
    public var joules: [String: Double]
    /// Metrics with at least one estimated reading in this minute; absent when there is none.
    public var estimated: [String]? = nil
    /// The same minute with numbers rounded for saving.
    var rounded: HistoryBucket {
        var b = self
        b.seconds = (seconds * 10).rounded() / 10
        b.joules = joules.mapValues { ($0 * 10).rounded() / 10 }
        return b
    }
}

public struct HistoryEvent: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable { case charger, mode, change, userOverride, thermal, reminder, note }
    public var time: Date
    public var kind: Kind
    public var text: String
    public var id: String { "\(time.timeIntervalSince1970)-\(text)" }
    public init(time: Date, kind: Kind, text: String) { self.time = time; self.kind = kind; self.text = text }
}

/// One day's battery-health reading (for the long trend). `segment` changes when the battery
/// appears to be a different pack, so two packs are never drawn as one curve.
public struct BatteryDay: Codable, Sendable, Equatable {
    public var day: String            // yyyy-MM-dd, local
    public var cycles: Int?
    public var maxCapacityPercent: Double?
    public var segment: Int
}

public enum HistoryRange: String, CaseIterable, Sendable {
    case minute = "1 min", quarter = "15 min", hour = "1 h", day = "24 h", week = "7 days", month = "30 days"
    public var seconds: TimeInterval {
        switch self { case .minute: return 60; case .quarter: return 900; case .hour: return 3600; case .day: return 86400; case .week: return 604800; case .month: return 2_592_000 }
    }
    /// Width of one drawn point, in seconds.
    public var step: TimeInterval {
        switch self { case .minute: return 1; case .quarter: return 5; case .hour: return 60; case .day: return 600; case .week: return 3600; case .month: return 14400 }
    }
}

/// One drawn point. `stat == nil` means nothing was observed there: a gap, drawn as a gap.
public struct HistoryPoint: Sendable, Equatable {
    public var start: Date
    public var stat: Stat?
}

public struct HistoryView: Sendable {
    public var metric: HistoryMetric
    public var range: HistoryRange
    public var points: [HistoryPoint]
    /// Seconds that were really observed inside the range.
    public var observedSeconds: Double
    public var min: Double?, mean: Double?, peak: Double?
    /// Energy in watt-hours over the observed seconds only; nil for non-power metrics.
    public var wattHours: Double?
    public var events: [HistoryEvent]
    /// Some or all of what is drawn was estimated.
    public var estimated = false
    /// When the last point ends: the moment this view was made for.
    public var end: Date? { points.last?.start.addingTimeInterval(range.step) }

    public var coverageText: String {
        func words(_ s: Double) -> String {
            if s < 90 { return "\(Int(s.rounded())) s" }
            if s < 5400 { return "\(Int((s / 60).rounded())) min" }
            if s < 172800 { return String(format: "%.1f h", s / 3600) }
            return String(format: "%.1f days", s / 86400)
        }
        if observedSeconds <= 0 { return "No readings in the last \(range.rawValue)." }
        return "Readings cover \(words(observedSeconds)) of the last \(range.rawValue). Gaps (sleep, app closed) are left empty."
    }
}

public final class HistoryStore: @unchecked Sendable {
    public static let rawSeconds: TimeInterval = 900
    public static let maxEvents = 400
    /// A reading stands for at most this many seconds, or one and a half reading intervals where
    /// those are longer. Longer silences are gaps.
    public static let maxStep: TimeInterval = 5
    /// The interval changes when a window opens or closes, so the reading before counts too.
    static func longestStep(_ a: HistorySample, _ b: HistorySample) -> TimeInterval { Swift.max(maxStep, 1.5 * Swift.max(a.every, b.every)) }

    private let lock = NSLock()
    private var raw: [HistorySample] = []
    private var buckets: [HistoryBucket] = []          // finished minutes, oldest first
    /// False after the clock was set back: some times are there twice then, or not in order.
    private var inOrder = true
    private var open: HistoryBucket?
    private var lastSample: HistorySample?
    private var unsaved: [HistoryBucket] = []
    private var unsavedEvents: [HistoryEvent] = []
    public private(set) var events: [HistoryEvent] = []
    public private(set) var batteryDays: [BatteryDay] = []
    public var retentionDays: Int

    public init(retentionDays: Int = 7) { self.retentionDays = Swift.max(1, retentionDays) }

    // MARK: writing

    public func add(_ s: HistorySample) {
        lock.lock(); defer { lock.unlock() }
        // Time going backwards (clock change) starts fresh rather than corrupting a bucket.
        let dt: Double, gap: Bool
        if let l = lastSample {
            let d = s.time.timeIntervalSince(l.time), limit = Self.longestStep(l, s)
            dt = d <= 0 ? 0 : Swift.min(d, limit); gap = d > limit
        } else { dt = 1; gap = false }
        lastSample = s
        raw.append(s)
        let cutoff = s.time.addingTimeInterval(-Self.rawSeconds)
        // After a gap also inside: a clock set back and put right again leaves older readings between newer ones.
        if let first = raw.first, gap || first.time < cutoff { raw.removeAll { $0.time < cutoff } }

        let minute = Int(s.time.timeIntervalSince1970 / 60) * 60
        if let o = open, o.t != minute { finishLocked(o); open = nil }
        var b = open ?? HistoryBucket(t: minute, seconds: 0, stats: [:], joules: [:])
        // After a gap the first reading counts for one second, not for the whole silence.
        let weight = gap ? 1 : dt
        b.seconds = Swift.min(60, b.seconds + weight)
        for (m, v) in s.values where v.isFinite {
            if var st = b.stats[m.rawValue] { st.add(v); b.stats[m.rawValue] = st } else { b.stats[m.rawValue] = Stat(v) }
            if m.isPower { b.joules[m.rawValue, default: 0] += v * weight }
            if s.estimated.contains(m), b.estimated?.contains(m.rawValue) != true { b.estimated = (b.estimated ?? []) + [m.rawValue] }
        }
        open = b
    }

    private func finishLocked(_ b: HistoryBucket) {
        if let l = buckets.last, l.t >= b.t { inOrder = false }
        buckets.append(b); unsaved.append(b)
        // Bounded by number and not by age: a date set ahead for a moment must not empty it. `prune` looks at the age.
        let most = retentionDays * 1440
        if buckets.count > most { buckets.removeFirst(buckets.count - most) }
    }

    /// Under memory pressure: the second-by-second readings older than `seconds` go. The saved
    /// per-minute history stays. Returns how many were dropped.
    @discardableResult
    public func trimRaw(keeping seconds: TimeInterval, now: Date) -> Int {
        lock.lock(); defer { lock.unlock() }
        let before = raw.count, cutoff = now.addingTimeInterval(-seconds)
        raw.removeAll { $0.time < cutoff }
        raw = Array(raw)                                    // gives the spare capacity back
        return before - raw.count
    }

    public func log(_ e: HistoryEvent) {
        lock.lock(); defer { lock.unlock() }
        events.append(e); unsavedEvents.append(e)
        if events.count > Self.maxEvents { events.removeFirst(events.count - Self.maxEvents) }
    }

    /// Records today's battery-health reading. Returns a sentence when the battery looks like a
    /// different pack (cycle count went down), so the app can say so instead of drawing one curve.
    @discardableResult
    public func recordBatteryDay(day: String, cycles: Int?, maxCapacityPercent: Double?) -> String? {
        lock.lock(); defer { lock.unlock() }
        var segment = batteryDays.last?.segment ?? 0
        var note: String?
        if let c = cycles, let last = batteryDays.last(where: { $0.cycles != nil })?.cycles, c < last {
            segment += 1
            note = "The cycle count went down from \(last) to \(c). The battery may have been replaced, so its trend starts fresh from today."
        }
        let rec = BatteryDay(day: day, cycles: cycles, maxCapacityPercent: maxCapacityPercent, segment: segment)
        if let i = batteryDays.firstIndex(where: { $0.day == day }) {
            if batteryDays[i] == rec { return nil }
            batteryDays[i] = rec
        } else { batteryDays.append(rec) }
        if batteryDays.count > 1500 { batteryDays.removeFirst(batteryDays.count - 1500) }
        batteryDirty = true
        return note
    }
    private var batteryDirty = false

    public func purge() {
        lock.lock(); defer { lock.unlock() }
        raw = []; buckets = []; inOrder = true; open = nil; lastSample = nil; unsaved = []; unsavedEvents = []; events = []; batteryDays = []; batteryDirty = false
    }

    // MARK: reading

    public func view(_ metric: HistoryMetric, _ range: HistoryRange, now: Date) -> HistoryView {
        view(metric, range, now: now, single: range == .minute || range == .quarter)
    }

    /// Adds up values by the seconds they stand for: readings come every second or every half minute.
    private struct Weighted {
        var stat: Stat, sum: Double, seconds: Double
        init(_ s: Stat, _ w: Double) { let w = Swift.max(w, 0.001); stat = s; sum = s.mean * w; seconds = w }
        mutating func add(_ o: Weighted) { stat.merge(o.stat); sum += o.sum; seconds += o.seconds }
        var mean: Double { sum / seconds }
        /// Lowest, highest and how many as they were, with the mean over time.
        var overTime: Stat { var s = stat; s.sum = mean * Double(s.n); return s }
    }

    /// `single`: from the single readings of the last 15 minutes. Otherwise from the minutes.
    /// `endedOnly`: without the minute that was not over at `now`; it holds readings from after it.
    func view(_ metric: HistoryMetric, _ range: HistoryRange, now: Date, single: Bool, endedOnly: Bool = false) -> HistoryView {
        lock.lock(); defer { lock.unlock() }
        let from = now.addingTimeInterval(-range.seconds)
        let step = range.step
        let count = Int(range.seconds / step)
        var slots = [Weighted?](repeating: nil, count: count), total: Weighted?
        var observed = 0.0
        var joules = 0.0
        var estimated = false
        func put(_ x: Weighted, _ i: Int) { if slots[i] == nil { slots[i] = x } else { slots[i]!.add(x) } }
        func sumUp(_ x: Weighted) { if total == nil { total = x } else { total!.add(x) } }
        func slot(_ t: TimeInterval) -> Int? {
            let i = Int((t - from.timeIntervalSince1970) / step)
            return i >= 0 && i < count ? i : nil
        }
        if single {
            var prev: HistorySample?
            for s in raw where s.time <= now {
                let d = prev.map { s.time.timeIntervalSince($0.time) } ?? 1
                let w = d > Self.longestStep(prev ?? s, s) || d <= 0 ? 1 : d
                prev = s                              // also the one just before the range: it dates this one
                guard s.time > from, let v = s.values[metric], let i = slot(s.time.timeIntervalSince1970) else { continue }
                observed += w
                if s.estimated.contains(metric) { estimated = true }
                if metric.isPower { joules += v * w }
                // A reading taken after a longer wait stands for all of it, so it fills those points too.
                let first = Swift.max(0, i - Swift.max(0, Int(w / step) - 1))
                let share = w / Double(i - first + 1)
                for k in first...i { put(Weighted(Stat(v), share), k) }
                sumUp(Weighted(Stat(v), w))
            }
        } else {
            let lo = Int(from.timeIntervalSince1970)
            func add(_ b: HistoryBucket) {
                // Placed by its start; a minute that straddles the left edge goes in the first slot.
                guard let st = b.stats[metric.rawValue], let i = slot(Swift.max(Double(b.t), from.timeIntervalSince1970)) else { return }
                observed += b.seconds
                if b.estimated?.contains(metric.rawValue) == true { estimated = true }
                joules += b.joules[metric.rawValue] ?? 0
                // A metric read in only part of the minute counts for that part.
                let most = b.stats.values.reduce(1) { Swift.max($0, $1.n) }
                let x = Weighted(st, b.seconds * Double(st.n) / Double(most))
                put(x, i); sumUp(x)
            }
            // Looked at in place: a page that is open asks with every reading, and up to 43,200 minutes are kept.
            let last = now.timeIntervalSince1970 - (endedOnly ? 60 : 0)
            func inside(_ t: Int) -> Bool { t + 60 > lo && Double(t) <= last }
            for i in buckets.indices where inside(buckets[i].t) { add(buckets[i]) }
            if let o = open, inside(o.t) { add(o) }
        }
        let points = slots.enumerated().map { HistoryPoint(start: from.addingTimeInterval(Double($0.offset) * step), stat: $0.element?.overTime) }
        return HistoryView(metric: metric, range: range, points: points, observedSeconds: Swift.min(observed, range.seconds),
                           min: total?.stat.min, mean: total?.mean, peak: total?.stat.max,
                           wattHours: metric.isPower && observed > 0 ? joules / 3600 : nil,
                           events: events.filter { $0.time > from && $0.time <= now }, estimated: estimated)
    }

    /// A copy of one stretch of the past, for Replay. The store itself is not changed by anything done with it.
    public func replay(from: Date, to: Date) -> ReplayTimeline {
        lock.lock()
        let samples = raw, notes = events, kept = buckets, last = open, sorted = inOrder && (open.map { o in buckets.last.map { $0.t < o.t } ?? true } ?? true)
        lock.unlock()
        var minutes: [HistoryBucket]
        if sorted {
            // Weeks may be kept: only the minutes of this stretch are looked at.
            func first(_ holds: (HistoryBucket) -> Bool) -> Int {
                var a = 0, b = kept.count
                while a < b { let mid = (a + b) / 2; if holds(kept[mid]) { b = mid } else { a = mid + 1 } }
                return a
            }
            let lo = from.timeIntervalSince1970, hi = Swift.max(from, to).timeIntervalSince1970
            let start = first { Double($0.t) + 60 > lo }
            minutes = Array(kept[start..<Swift.max(start, first { Double($0.t) > hi })])
        } else { minutes = kept }
        if let last { minutes.append(last) }
        return ReplayTimeline(samples: samples, minutes: minutes, events: notes, from: from, to: to)
    }

    /// Readings further apart than this do not cover the time between them in a run's energy.
    static let longestEnergyStep: TimeInterval = 6
    /// Measured whole-Mac power since `from`, each reading with the seconds it stands for. Only what
    /// the last `rawSeconds` still hold; estimated readings and gaps are left out.
    public func measuredPower(from: Date, to: Date) -> [TaskTrial.TracePoint] {
        lock.lock(); defer { lock.unlock() }
        var out: [TaskTrial.TracePoint] = [], prev: HistorySample?
        for s in raw where s.time <= to {
            defer { prev = s }
            guard s.time > from, let w = s.values[.systemPower], w > 0, !s.estimated.contains(.systemPower) else { continue }
            let at = s.time.timeIntervalSince(from), d = prev.map { s.time.timeIntervalSince($0.time) } ?? 1
            // A reading long after the one before is a snapshot, not a measurement of the gap.
            let stands = d > Self.longestEnergyStep || d <= 0 ? 1 : d
            out.append(.init(at: at, watts: w, seconds: Swift.min(stands, at)))
        }
        return out
    }

    /// Drops what is older than the retention period from memory, and from what is still to be saved.
    public func prune(now: Date) {
        lock.lock(); defer { lock.unlock() }
        let cutoff = now.timeIntervalSince1970 - Double(retentionDays) * 86400
        buckets.removeAll { Double($0.t) < cutoff }; unsaved.removeAll { Double($0.t) < cutoff }
        events.removeAll { $0.time.timeIntervalSince1970 < cutoff }; unsavedEvents.removeAll { $0.time.timeIntervalSince1970 < cutoff }
    }

    public var storedMinutes: Int { lock.lock(); defer { lock.unlock() }; return buckets.count }

    // MARK: saving (one small line per minute; the caller decides when to write)

    private struct Line: Codable { var b: HistoryBucket?; var e: HistoryEvent? }

    /// Lines not yet written to disk. Calling this marks them as written.
    public func takeUnsavedLines() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        var out: [String] = []
        for b in unsaved { if let d = try? enc.encode(Line(b: b.rounded, e: nil)), let s = String(data: d, encoding: .utf8) { out.append(s) } }
        for e in unsavedEvents { if let d = try? enc.encode(Line(b: nil, e: e)), let s = String(data: d, encoding: .utf8) { out.append(s) } }
        unsaved = []; unsavedEvents = []
        return out
    }

    /// Up to 2.5.0 a CPU power that was not known was saved as 0 W. Those minutes can be told by the memory pressure they lack.
    private static func withoutFalseZero(_ b: HistoryBucket) -> HistoryBucket {
        let cpu = HistoryMetric.cpuPower.rawValue
        guard b.stats[HistoryMetric.memoryPressure.rawValue] == nil, let s = b.stats[cpu], s.max <= 0 else { return b }
        var b = b
        b.stats[cpu] = nil; b.joules[cpu] = nil
        return b
    }

    /// Loads saved lines, dropping anything older than the retention period and any line that
    /// cannot be read. Returns true when lines were dropped (the caller then rewrites the file).
    @discardableResult
    public func load(lines: [String], now: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        let cutoff = now.timeIntervalSince1970 - Double(retentionDays) * 86400
        var dropped = false
        var bs: [HistoryBucket] = [], es: [HistoryEvent] = []
        for l in lines where !l.isEmpty {
            guard let d = l.data(using: .utf8), let line = try? dec.decode(Line.self, from: d) else { dropped = true; continue }
            if let b = line.b { if Double(b.t) >= cutoff { bs.append(Self.withoutFalseZero(b)) } else { dropped = true } }
            if let e = line.e { if e.time.timeIntervalSince1970 >= cutoff { es.append(e) } else { dropped = true } }
        }
        // Two lines for the same minute (two copies of the app ran): keep the fuller one.
        var byMinute: [Int: HistoryBucket] = [:]
        for b in bs { if let cur = byMinute[b.t] { if b.seconds > cur.seconds { byMinute[b.t] = b }; dropped = true } else { byMinute[b.t] = b } }
        buckets = byMinute.values.sorted { $0.t < $1.t }; inOrder = true
        events = Array(es.sorted { $0.time < $1.time }.suffix(Self.maxEvents))
        if es.count > Self.maxEvents { dropped = true }
        return dropped
    }

    /// Everything currently kept, ready to be written as a whole. Taking it is quick and counts as saved; the slow part
    /// is `Whole.data`, which needs the store no more and can run on another thread.
    struct Whole: Sendable {
        let minutes: [HistoryBucket], events: [HistoryEvent]
        var data: Data {
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
            var out = Data()
            func add(_ l: Line) { autoreleasepool { if let d = try? enc.encode(l) { out.append(d); out.append(0x0a) } } }
            for b in minutes { add(Line(b: b.rounded, e: nil)) }
            for e in events { add(Line(b: nil, e: e)) }
            return out
        }
    }
    func takeWhole() -> Whole {
        lock.lock(); defer { lock.unlock() }
        unsaved = []; unsavedEvents = []
        return Whole(minutes: buckets, events: events)
    }
    /// The time of a saved line; nil when it cannot be read.
    static func time(ofLine l: Data) -> Double? {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return (try? dec.decode(Line.self, from: l)).flatMap { $0.b.map { Double($0.t) } ?? $0.e?.time.timeIntervalSince1970 }
    }

    public func takeBatteryDaysIfChanged() -> Data? {
        lock.lock(); defer { lock.unlock() }
        guard batteryDirty else { return nil }
        batteryDirty = false
        return try? JSONEncoder().encode(batteryDays)
    }
    public func loadBatteryDays(_ d: Data) {
        lock.lock(); defer { lock.unlock() }
        if let v = try? JSONDecoder().decode([BatteryDay].self, from: d) { batteryDays = BatteryDay.repaired(v) }
    }

    // MARK: export (only when the person asks)

    /// Per-minute table as CSV. Numbers and times only — nothing that identifies the Mac or its user.
    public func exportCSV() -> String {
        lock.lock(); defer { lock.unlock() }
        let f = ISO8601DateFormatter()
        var out = "minute_start_utc,observed_seconds"
        for m in HistoryMetric.allCases { out += ",\(m.rawValue)_min_\(m.unit),\(m.rawValue)_mean_\(m.unit),\(m.rawValue)_max_\(m.unit)" }
        out += "\n"
        let all = open.map { buckets + [$0] } ?? buckets
        for b in all {
            out += "\(f.string(from: Date(timeIntervalSince1970: Double(b.t)))),\(Int(b.seconds.rounded()))"
            for m in HistoryMetric.allCases {
                if let s = b.stats[m.rawValue] { out += String(format: ",%.2f,%.2f,%.2f", s.min, s.mean, s.max) } else { out += ",,," }
            }
            out += "\n"
        }
        return out
    }

    /// The same per-minute table as JSON, for the same reason and with the same content as the CSV:
    /// numbers and times only. Event sentences, battery days and anything naming this Mac stay out.
    public func exportJSON() -> Data {
        lock.lock(); defer { lock.unlock() }
        let f = ISO8601DateFormatter()
        func r(_ v: Double) -> Double { (v * 100).rounded() / 100 }
        let all = open.map { buckets + [$0] } ?? buckets
        let minutes: [[String: Any]] = all.map { b in
            var row: [String: Any] = ["minute_start_utc": f.string(from: Date(timeIntervalSince1970: Double(b.t))),
                                      "observed_seconds": Int(b.seconds.rounded())]
            for m in HistoryMetric.allCases {
                if let s = b.stats[m.rawValue] { row[m.rawValue] = ["min": r(s.min), "mean": r(s.mean), "max": r(s.max)] }
            }
            return row
        }
        let units = Dictionary(uniqueKeysWithValues: HistoryMetric.allCases.map { ($0.rawValue, $0.unit) })
        let root: [String: Any] = ["schema": "perflimiter.history", "schema_version": 1, "units": units, "minutes": minutes]
        return (try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .prettyPrinted])) ?? Data()
    }
}

/// Reads and writes the history files. Appends are small; a full rewrite happens only when old
/// lines were dropped at launch, when the file begins with lines past the limit, or for a shorter limit.
/// Everything that writes goes through one queue, so an append can never fall between a rewrite's copy and its file.
public struct HistoryFiles {
    public var directory: String
    /// The app sets this: weeks of minutes take half a second to write, and Stop must never wait for that.
    public var inBackground = false
    private let queue = DispatchQueue(label: "com.perflimiter.history", qos: .utility)
    public init(directory: String) { self.directory = directory }
    private func run(_ work: @escaping @Sendable () -> Void) { if inBackground { queue.async(execute: work) } else { queue.sync(execute: work) } }
    /// Returns when everything asked for so far is on disk.
    public func finish() { queue.sync {} }
    /// Called on the main thread when everything asked for so far is on disk.
    public func whenDone(_ done: @escaping @MainActor @Sendable () -> Void) { queue.async { DispatchQueue.main.async { MainActor.assumeIsolated { done() } } } }
    var log: String { directory + "/history.jsonl" }
    var days: String { directory + "/battery-days.json" }

    /// True when every saved line was too old. Then nothing is dropped yet, because the date may be the wrong one.
    @discardableResult
    public func load(into store: HistoryStore, now: Date) -> Bool {
        var allOld = false
        // Byte by byte: one torn line must not hide the rest, which the next rewrite would then drop.
        if let data = FileManager.default.contents(atPath: log) {
            let text = String(decoding: data, as: UTF8.self)
            let lines = text.split(separator: "\n").map(String.init)
            if store.load(lines: lines, now: now) {
                // The newest line is at the end, because lines are only added there.
                let newest = store.storedMinutes == 0 && store.events.isEmpty ? lines.reversed().lazy.compactMap { HistoryStore.time(ofLine: Data($0.utf8)) }.first : nil
                if let newest { store.load(lines: lines, now: Date(timeIntervalSince1970: newest)); allOld = true } else { rewrite(from: store) }
            }
        }
        if let d = FileManager.default.contents(atPath: days) { store.loadBatteryDays(d) }
        return allOld
    }
    public func flush(_ store: HistoryStore) {
        let lines = store.takeUnsavedLines()
        let changedDays = store.takeBatteryDaysIfChanged(), log = log, days = days
        guard !lines.isEmpty || changedDays != nil else { return }
        run {
            if !lines.isEmpty {
                if !FileManager.default.fileExists(atPath: log) { FileManager.default.createFile(atPath: log, contents: nil, attributes: [.posixPermissions: 0o600]) }
                if let h = FileHandle(forWritingAtPath: log) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8)) }
            }
            try? changedDays?.write(to: URL(fileURLWithPath: days), options: .atomic)
        }
    }
    public func rewrite(from store: HistoryStore) {
        let all = store.takeWhole(), log = log
        run {
            try? all.data.write(to: URL(fileURLWithPath: log), options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: log)
        }
    }
    /// The file begins with a line from before `limit`. The oldest line is the first one, because lines are only added at the end.
    public func beginsBefore(_ limit: Date) -> Bool {
        guard let h = FileHandle(forReadingAtPath: log) else { return false }
        defer { try? h.close() }
        guard let head = try? h.read(upToCount: 16_384), let line = head.split(separator: 0x0a).first else { return false }
        return HistoryStore.time(ofLine: Data(line)).map { $0 < limit.timeIntervalSince1970 } ?? false
    }
    /// Makes the file hold only what the retention period allows. Appending alone never removes
    /// a line, and memory forgets old minutes without the file knowing.
    public func trim(_ store: HistoryStore, now: Date) {
        store.prune(now: now)
        rewrite(from: store)
        flush(store)                                        // the battery days, if they changed
    }
    public func purge(_ store: HistoryStore) {
        store.purge()
        // Waited for, after anything still being written: deleted means deleted.
        queue.sync {
            try? FileManager.default.removeItem(atPath: log)
            try? FileManager.default.removeItem(atPath: days)
        }
    }
    public var bytesOnDisk: Int {
        [log, days].reduce(0) { $0 + (((try? FileManager.default.attributesOfItem(atPath: $1))?[.size] as? Int) ?? 0) }
    }
}

public extension HistoryView {
    /// One line per figure: this view beside an earlier one of the same metric.
    func comparison(with earlier: HistoryView) -> [String] {
        guard metric == earlier.metric else { return ["The frozen chart shows \(earlier.metric.title). Choose it again to compare."] }
        func text(_ v: Double) -> String { (abs(v) < 10 ? String(format: "%.1f", v) : String(format: "%.0f", v)) + " " + metric.unit }
        func line(_ name: String, _ now: Double?, _ then: Double?) -> String? {
            guard let now, let then else { return nil }
            let d = now - then
            return "\(name): \(text(now)) now, \(text(then)) frozen (\(d < 0 ? "−" : "+")\(text(abs(d))))"
        }
        let lines = [line("Mean", mean, earlier.mean), line("Peak", peak, earlier.peak), line("Lowest", min, earlier.min)].compactMap { $0 }
        return lines.isEmpty ? ["Nothing to compare: one of the two has no readings."] : lines
    }
}
