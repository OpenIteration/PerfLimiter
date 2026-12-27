// ReplayTimeline.swift — a stretch of the recorded past on one time axis: every metric and every note.
//
// It is a copy made once from the history and never changes, so a chart, a table and a drawing that
// ask for the same instant get the same answer. What it never does:
//   • draw or answer across a gap: sleep, the app closed, or a metric that was not read for a while;
//   • join a measured reading to an estimated one: that is a different source, not a change;
//   • make a reading up. An instant has the nearest reading and says how far away it was, or nothing.
import Foundation

public struct ReplayTimeline: Sendable, Identifiable {
    /// One time on the shared axis: a single reading, or one minute summed up.
    struct Frame: Sendable, Equatable {
        var start: Double, end: Double                  // seconds since 1970; equal for a single reading
        /// Nothing is missing between the frame before and this one.
        var joined: Bool
        /// How long after its end the reading still stands when nothing follows it.
        var reach: Double
        /// How many readings it sums up.
        var count = 1
        var isMinute: Bool { end > start }
        var middle: Double { (start + end) / 2 }
        /// After a single reading it takes this long until there is a gap.
        var silence: Double { max(HistoryStore.maxStep, 1.5 * reach) }
    }
    /// One metric on that axis. `.nan` where it was not read.
    struct Column: Sendable {
        var mean: [Double], low: [Double], high: [Double]
        /// Seconds of the frame this metric was really observed for.
        var seconds: [Double]
        var estimated: [Bool]
        var least = Double.infinity, most = -Double.infinity
        init(count: Int) {
            mean = .init(repeating: .nan, count: count); low = mean; high = mean
            seconds = .init(repeating: 0, count: count); estimated = .init(repeating: false, count: count)
        }
        func has(_ i: Int) -> Bool { mean.indices.contains(i) && !mean[i].isNaN }
    }

    public let id = UUID()
    public let from: Date, to: Date
    /// In order of time.
    public let events: [HistoryEvent]
    /// Notes older than this were dropped because only the newest are kept; nil when none are missing here.
    public let eventsCompleteFrom: Date?
    let frames: [Frame]
    let columns: [HistoryMetric: Column]

    public var isEmpty: Bool { frames.isEmpty }
    public var length: Double { to.timeIntervalSince(from) }
    public func has(_ metric: HistoryMetric) -> Bool { columns[metric] != nil }
    /// Some of what is shown is a minute summed up, not a single reading.
    public var hasMinutes: Bool { frames.contains(where: \.isMinute) }
    /// From here on every single reading is kept; before it, one figure per minute. nil: minutes only.
    public var readingsFrom: Date? { frames.first { !$0.isMinute }.map { Date(timeIntervalSince1970: $0.start) } }

    /// A minute observed for less than this may hide a gap at either end, so no line is drawn into it.
    static let wholeEnough = 25.0

    public init(samples: [HistorySample], minutes: [HistoryBucket], events: [HistoryEvent], from: Date, to: Date) {
        let to = max(from, to), lo = from.timeIntervalSince1970, hi = to.timeIntervalSince1970
        self.from = from; self.to = to
        self.events = events.filter { $0.time >= from && $0.time <= to }.sorted { $0.time < $1.time }
        eventsCompleteFrom = events.count >= HistoryStore.maxEvents ? events.map(\.time).min().flatMap { $0 > from ? $0 : nil } : nil

        let raw = Self.forward(samples.filter { $0.time <= to })
        let kept = Self.forward(minutes.filter { Double($0.t) <= hi && Double($0.t) + 60 > lo })
        // Single readings where they are complete, minutes before that. The minute in which the single
        // readings begin comes from the summary, which knows its first seconds too.
        var cut = Double.infinity
        if let first = raw.first?.time.timeIntervalSince1970 {
            let minute = (first / 60).rounded(.down) * 60
            cut = first <= lo ? lo : kept.contains { Double($0.t) == minute } ? minute + 60 : minute
        }
        let early = kept.filter { Double($0.t) + 60 <= cut }
        let lateFrom = raw.firstIndex { $0.time.timeIntervalSince1970 >= max(cut, lo) } ?? raw.endIndex, late = raw[lateFrom...]

        var frames: [Frame] = []
        let count = early.count + late.count
        frames.reserveCapacity(count)
        /// Seconds each single reading stands for.
        var stands: [Double] = []
        stands.reserveCapacity(late.count)
        for (i, b) in early.enumerated() {
            let most = b.stats.values.reduce(0) { max($0, $1.n) }
            var start = Double(b.t), joined = false
            if i > 0 {
                let was = early[i - 1], missing = b.t - was.t - 60
                joined = missing == 0 && was.seconds >= Self.wholeEnough && b.seconds >= Self.wholeEnough
                // Read once a minute, a reading can miss a whole clock minute. Its 60 seconds reach back over it.
                if missing == 60, most == 1, b.seconds >= 55, was.seconds >= Self.wholeEnough { joined = true; start -= 60 }
            }
            frames.append(Frame(start: start, end: Double(b.t) + 60, joined: joined, reach: 0, count: most))
        }
        for (k, s) in zip(late.indices, late) {
            let i = frames.count, t = s.time.timeIntervalSince1970
            var joined = false, seconds = 1.0
            // The reading just before the left edge counts too: it says whether the first one here follows on.
            if k > lateFrom || (k > 0 && early.isEmpty) {
                let d = s.time.timeIntervalSince(raw[k - 1].time)
                joined = d <= HistoryStore.longestStep(raw[k - 1], s)
                if joined { seconds = min(d, t - lo) }
            } else if let was = early.last {
                joined = t - frames[i - 1].end <= HistoryStore.longestStep(s, s) && was.seconds >= Self.wholeEnough
                if joined { seconds = t - frames[i - 1].end }
            }
            frames.append(Frame(start: t, end: t, joined: joined, reach: max(1, s.every)))
            stands.append(seconds)
        }
        /// One metric over all frames; nil when it was never read here.
        let sums = frames, weights = stands
        @Sendable func column(_ m: HistoryMetric) -> Column? {
            var c: Column?
            func put(_ i: Int, _ mean: Double, _ low: Double, _ high: Double, _ seconds: Double, _ estimated: Bool) {
                guard mean.isFinite, low.isFinite, high.isFinite else { return }
                if c == nil { c = Column(count: count) }
                c!.mean[i] = mean; c!.low[i] = low; c!.high[i] = high; c!.seconds[i] = seconds; c!.estimated[i] = estimated
                c!.least = min(c!.least, low); c!.most = max(c!.most, high)
            }
            let name = m.rawValue
            for (i, b) in early.enumerated() {
                guard let s = b.stats[name], s.n > 0 else { continue }
                put(i, s.mean, s.min, s.max, b.seconds * Double(s.n) / Double(max(sums[i].count, 1)), b.estimated?.contains(name) == true)
            }
            for (i, s) in late.enumerated() { if let v = s.values[m] { put(early.count + i, v, v, v, weights[i], s.estimated.contains(m)) } }
            return c
        }
        // Weeks of minutes are worked out one metric per core, because a person waits for them.
        let metrics = HistoryMetric.allCases
        var found = [Column?](repeating: nil, count: metrics.count)
        if early.count >= 2000 {
            found.withUnsafeMutableBufferPointer { all in
                nonisolated(unsafe) let all = all
                DispatchQueue.concurrentPerform(iterations: metrics.count) { all[$0] = column(metrics[$0]) }
            }
        } else { for i in metrics.indices { found[i] = column(metrics[i]) } }
        let columns = Dictionary(uniqueKeysWithValues: zip(metrics, found).compactMap { m, c in c.map { (m, $0) } })
        self.frames = frames; self.columns = columns
    }

    // MARK: a clock that was changed

    /// After the clock was set back some times come twice. There the newer readings count; everything read once stays.
    private static func forward(_ all: [HistorySample]) -> [HistorySample] {
        func after(_ i: Int) -> Double { all[i].time.timeIntervalSince(all[i - 1].time) }
        guard all.indices.dropFirst().contains(where: { after($0) <= 0 }) else { return all }
        var out: [HistorySample] = [], again: [ClosedRange<Date>] = [], end = all.endIndex
        // Unbroken pieces, newest first. A piece replaces what older ones say about its own time, and no more.
        for i in all.indices.reversed() where i == 0 || after(i) <= 0 || after(i) > HistoryStore.longestStep(all[i - 1], all[i]) {
            let piece = all[i..<end]; end = i
            out += piece.filter { s in !again.contains { $0.contains(s.time) } }
            again.append(piece.first!.time...piece.last!.time)
        }
        return out.sorted { $0.time < $1.time }
    }
    /// Of two summaries of one minute the newer, unless it saw only a small part of it.
    private static func forward(_ all: [HistoryBucket]) -> [HistoryBucket] {
        guard zip(all, all.dropFirst()).contains(where: { $0.t >= $1.t }) else { return all }
        return Dictionary(all.map { ($0.t, $0) }) { $1.seconds >= $0.seconds / 2 ? $1 : $0 }.values.sorted { $0.t < $1.t }
    }

    // MARK: one instant

    /// The last frame that starts at or before `t`; -1 when there is none.
    func index(at t: Double) -> Int {
        var lo = 0, hi = frames.count
        while lo < hi { let mid = (lo + hi) / 2; if frames[mid].start <= t { lo = mid + 1 } else { hi = mid } }
        return lo - 1
    }

    /// The nearest reading, if one stands for this instant. In a gap there is none.
    public func reading(_ metric: HistoryMetric, at instant: Date) -> ReplayReading? {
        guard let c = columns[metric] else { return nil }
        let t = instant.timeIntervalSince1970, i = index(at: t), next = i + 1
        let through = (i < 0 || c.has(i)) && c.has(next) && frames[next].joined
        var best: (Int, Double)?
        if c.has(i) {
            let past = max(0, t - frames[i].end)
            if past <= frames[i].reach || through { best = (i, -past) }
        }
        if c.has(next) {
            let ahead = frames[next].start - t
            if through || ahead <= (frames[next].isMinute ? 0 : 1), best.map({ ahead < -$0.1 }) ?? true { best = (next, ahead) }
        }
        guard let (k, away) = best else { return nil }
        return ReplayReading(value: c.mean[k], low: c.low[k], high: c.high[k], span: frames[k].isMinute ? 60 : 0,
                             away: away == 0 ? 0 : away, estimated: c.estimated[k])
    }

    /// Signed seconds from the instant to the nearest reading of any age; nil when there is none here.
    func distance(_ metric: HistoryMetric, at instant: Date) -> Double? {
        guard let c = columns[metric] else { return nil }
        let t = instant.timeIntervalSince1970, i = index(at: t)
        let before = stride(from: i, through: 0, by: -1).first(where: c.has).map { -max(0, t - frames[$0].end) }
        let after = (max(i + 1, 0)..<frames.count).first(where: c.has).map { frames[$0].start - t }
        guard let before, let after else { return before ?? after }
        return after < -before ? after : before
    }

    public func moment(at instant: Date) -> ReplayMoment {
        var m = ReplayMoment(instant: instant)
        for metric in columns.keys {
            if let r = reading(metric, at: instant) { m.readings[metric] = r } else { m.nearest[metric] = distance(metric, at: instant) }
        }
        return m
    }

    // MARK: the axis

    /// 0 at the start, 1 at the end.
    public func fraction(of instant: Date) -> Double { length > 0 ? instant.timeIntervalSince(from) / length : 0 }
    public func instant(at fraction: Double) -> Date { from.addingTimeInterval(min(max(fraction, 0), 1) * length) }
    public func holds(_ instant: Date) -> Bool { instant >= from && instant <= to }

    // MARK: drawing

    /// A stretch without a break in it, brought down to the width it is drawn at. Lowest and highest survive.
    public struct Run: Sendable, Equatable {
        public struct Point: Sendable, Equatable { public var x: Double, mean: Double, low: Double, high: Double }
        /// Where the observed time begins and ends, as a part of the axis.
        public var start: Double, end: Double
        public var points: [Point]
        public var estimated: Bool
    }
    public func runs(_ metric: HistoryMetric, across width: Int) -> [Run] {
        guard let c = columns[metric], length > 0, width > 0 else { return [] }
        let lo = from.timeIntervalSince1970
        func part(_ t: Double) -> Double { min(max((t - lo) / length, 0), 1) }
        var out: [Run] = [], last = -2, column = -1, weight = 0.0
        for i in frames.indices where c.has(i) {
            let f = frames[i], x = part(f.middle), here = min(Int(x * Double(width)), width - 1), w = max(c.seconds[i], 0.001)
            if last == i - 1, f.joined, out[out.count - 1].estimated == c.estimated[i] {
                let r = out.count - 1
                out[r].end = part(f.end)
                if here == column {
                    let p = out[r].points.count - 1, old = out[r].points[p]
                    out[r].points[p] = .init(x: old.x, mean: (old.mean * weight + c.mean[i] * w) / (weight + w), low: min(old.low, c.low[i]), high: max(old.high, c.high[i]))
                    weight += w
                } else { out[r].points.append(.init(x: x, mean: c.mean[i], low: c.low[i], high: c.high[i])); weight = w }
            } else {
                out.append(Run(start: part(f.start), end: part(f.end), points: [.init(x: x, mean: c.mean[i], low: c.low[i], high: c.high[i])], estimated: c.estimated[i]))
                weight = w
            }
            last = i; column = here
        }
        return out
    }

    /// Lowest and highest reading of a metric in this stretch. Kept, because it is asked for whenever the cursor moves.
    public func bounds(_ metric: HistoryMetric) -> (low: Double, high: Double)? { columns[metric].map { ($0.least, $0.most) } }

    /// Where nothing at all was read, the edges included.
    public var gaps: [ClosedRange<Date>] {
        guard length > 0 else { return [] }
        var out: [ClosedRange<Date>] = [], at = from.timeIntervalSince1970
        func add(_ a: Double, _ b: Double) { if b > a { out.append(Date(timeIntervalSince1970: a)...Date(timeIntervalSince1970: b)) } }
        for f in frames {
            if !f.joined, f.start - at > (f.isMinute ? 0 : 1) { add(at, f.start) }
            at = max(at, f.end)
        }
        let hi = to.timeIntervalSince1970
        if let l = frames.last { if hi - at > (l.isMinute ? 0 : l.silence) { add(at, hi) } } else { add(at, hi) }
        return out
    }

    // MARK: the same as rows

    public struct Row: Sendable, Equatable, Identifiable {
        public var start: Date, end: Date
        /// Means over what was read in this step; for a level (`isLevel`) the highest.
        public var means: [HistoryMetric: Double]
        public var estimated: Set<HistoryMetric>
        public var events: [HistoryEvent]
        /// The step it stands for. It stays the same while the edges of the stretch move on.
        public let id: Date
        /// Nothing was read between `start` and `end`.
        public var isGap: Bool { means.isEmpty }
    }
    /// Every step of the axis, oldest first. Steps without a reading in a row become one, so a night is one line.
    /// They begin at whole steps of the clock (12:00:05, 12:00:10), not at the left edge: a stretch that moves
    /// along by a second keeps its rows. The first and the last one can be cut short.
    public func rows(every step: Double, zone: TimeZone = .current) -> [Row] {
        guard length > 0, step > 0 else { return [] }
        let left = from.timeIntervalSince1970, shift = Double(zone.secondsFromGMT(for: to))
        let lo = ((left + shift) / step).rounded(.down) * step - shift, count = max(1, Int(((to.timeIntervalSince1970 - lo) / step).rounded(.up)))
        var sums = [[HistoryMetric: (Double, Double)]](repeating: [:], count: count), guessed = [Set<HistoryMetric>](repeating: [], count: count)
        func slot(_ t: Double) -> Int { min(max(Int((t - lo) / step), 0), count - 1) }
        let hi = to.timeIntervalSince1970
        for (m, c) in columns {
            func put(_ i: Int, _ k: Int, _ w: Double) {
                let old = sums[k][m]
                sums[k][m] = m.isLevel ? (max(old?.0 ?? 0, c.high[i]), 1) : ((old?.0 ?? 0) + c.mean[i] * w, (old?.1 ?? 0) + w)
                if c.estimated[i] { guessed[k].insert(m) }
            }
            for i in frames.indices where c.has(i) { put(i, slot(frames[i].middle), max(c.seconds[i], 0.001)) }
            // A minute, or a reading after a longer wait, stands for more than the row it is in: it fills the empty ones too.
            let own = sums.map { $0[m] != nil }
            for i in frames.indices where c.has(i) {
                let f = frames[i], a = max(f.isMinute ? f.start : f.start - (f.joined ? c.seconds[i] : 0), left)
                // Nothing newer yet, and not long enough for a gap.
                let b = i == frames.count - 1 && !f.isMinute && hi - f.end <= f.silence ? hi : f.end
                guard b > a else { continue }
                for k in slot(a)...slot(b) where !own[k] {
                    let w = min(b, lo + Double(k + 1) * step) - max(a, lo + Double(k) * step)
                    if w > 0.001 { put(i, k, w) }
                }
            }
        }
        let noted = Dictionary(grouping: events) { slot($0.time.timeIntervalSince1970) }
        var out: [Row] = []
        for k in 0..<count {
            let id = Date(timeIntervalSince1970: lo + Double(k) * step), a = max(from, id), b = min(to, Date(timeIntervalSince1970: lo + Double(k + 1) * step)), e = noted[k] ?? []
            if sums[k].isEmpty, e.isEmpty, let l = out.last, l.isGap, l.events.isEmpty { out[out.count - 1].end = b; continue }
            out.append(Row(start: a, end: b, means: sums[k].mapValues { $0.0 / $0.1 }, estimated: guessed[k], events: e, id: id))
        }
        return out
    }
}

public extension Array where Element == HistoryEvent {
    /// The first note after an instant, and the last one before it. Both expect the notes in order of time.
    func next(after t: Date) -> HistoryEvent? { first { $0.time.timeIntervalSince(t) > 0.001 } }
    func previous(before t: Date) -> HistoryEvent? { last { t.timeIntervalSince($0.time) > 0.001 } }
}
