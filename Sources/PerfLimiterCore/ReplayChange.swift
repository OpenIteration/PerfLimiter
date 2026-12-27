// ReplayChange.swift — "What changed?": one stretch of the past beside the stretch of equal length just before it.
//
// It names differences and what was noted meanwhile. It never says that one led to the other: PerfLimiter
// sees figures, not causes. Where too little was read it says so and gives no difference.
import Foundation

public struct ReplayChange: Sendable, Equatable {
    public enum Verdict: Sendable, Equatable {
        case differs(Double)
        /// Smaller than the figure's own ups and downs in these two stretches.
        case withinItsSwings(Double)
        /// Too few readings to know the figure's own ups and downs.
        case swingsUnknown(Double)
        /// Read for less than half of one of the two.
        case tooThin
        /// Measured in one and estimated in the other, or a mixture.
        case otherSource
    }
    public struct Line: Sendable, Equatable, Identifiable {
        public var metric: HistoryMetric
        public var before: Double?, during: Double?
        /// The part of each stretch this metric was read for, 0…1.
        public var coverageBefore: Double, coverageDuring: Double
        public var estimatedBefore: Bool, estimatedDuring: Bool
        public var verdict: Verdict
        public var id: String { metric.rawValue }
    }
    /// A limit exists only while it is asked for, so it is told by how long it was there, not by a mean alone.
    /// Memory pressure is told here too, by its highest level.
    public struct Held: Sendable, Equatable, Identifiable {
        public var metric: HistoryMetric
        public var before: Double?, during: Double?
        /// The part of the observed time it was recorded, 0…1.
        public var shareBefore: Double, shareDuring: Double
        /// Enough was read in both stretches to set them side by side.
        public var comparable: Bool
        public var id: String { metric.rawValue }
    }

    public var from: Date, to: Date
    public var length: Double { to.timeIntervalSince(from) }
    public var beforeFrom: Date { from.addingTimeInterval(-length) }
    /// Only minutes are kept for part of it, so both stretches were moved to whole minutes.
    public var wholeMinutes: Bool
    /// The part of each stretch in which anything was read.
    public var coverageBefore: Double, coverageDuring: Double
    public var lines: [Line]
    public var held: [Held]
    /// What was noted inside the stretch, and inside the one before it.
    public var events: [HistoryEvent], eventsBefore: [HistoryEvent]
    /// Older notes were dropped, so the lists above may miss some.
    public var eventsMayBeMissing: Bool
    /// Too little was read to compare anything.
    public var tooThin: Bool { min(coverageBefore, coverageDuring) < Self.enough }

    /// Less than this part of a stretch is not compared.
    public static let enough = 0.5
    static let limits: [HistoryMetric] = [.cpuAsked, .gpuAsked, .gpuCap, .appBudgets]

    /// `timeline` must reach back to one length before `from`; what it does not hold counts as not read.
    public init?(_ timeline: ReplayTimeline, from: Date, to: Date) {
        var a = from.timeIntervalSince1970, b = to.timeIntervalSince1970
        guard b - a >= 1 else { return nil }
        let first = a - (b - a), frames = timeline.frames
        // Only what can lie in the two stretches, also after they were moved to whole minutes.
        let near = max(0, timeline.index(at: first - 240))..<max(max(0, timeline.index(at: first - 240)), timeline.index(at: b + 60) + 1)
        wholeMinutes = frames[near].contains { $0.isMinute && $0.end > first && $0.start < b }
        if wholeMinutes {
            a = (a / 60).rounded() * 60; b = (b / 60).rounded() * 60
            if b > timeline.to.timeIntervalSince1970 { b -= 60 }              // that minute is not over
            if b <= a { a = b - 60 }
        }
        let length = b - a, start = a - length
        /// 0 for the stretch before, 1 for the chosen one. A single reading belongs to the time up to it.
        func side(_ f: ReplayTimeline.Frame) -> Int? {
            let t = f.isMinute ? f.end : f.start
            return t > start + 0.0001 && t <= a + 0.0001 ? 0 : t > a && t <= b + 0.0001 ? 1 : nil
        }
        let sides = frames[near].map(side)
        struct Sum { var w = 0.0, x = 0.0, xx = 0.0, guessed = 0.0, count = 0, top = -Double.infinity
            var mean: Double? { w > 0 ? x / w : nil }
            var variance: Double { w > 0 ? max(0, xx / w - (x / w) * (x / w)) : 0 } }
        func sums(_ c: ReplayTimeline.Column) -> [Sum] {
            var s = [Sum(), Sum()]
            for i in near where c.has(i) {
                guard let k = sides[i - near.lowerBound] else { continue }
                let w = max(c.seconds[i], 0.001), v = c.mean[i]
                // Of a minute only the lowest, highest and mean are kept. The most they can have swung (Bhatia and Davis)
                // is counted, so a difference is rather called uncertain than clear.
                let inside = max(0, (c.high[i] - v) * (v - c.low[i]))
                s[k].w += w; s[k].x += v * w; s[k].xx += (v * v + inside) * w
                s[k].count += frames[i].count; s[k].top = max(s[k].top, c.high[i])
                if c.estimated[i] { s[k].guessed += w }
            }
            return s
        }
        // Anything read at all: per frame the metric that was read for longest.
        var seen = [0.0, 0.0]
        let read = timeline.columns.values.map(\.seconds)
        for i in near { if let k = sides[i - near.lowerBound] { seen[k] += read.reduce(0) { max($0, $1[i]) } } }
        func share(_ x: Double, of y: Double) -> Double { y > 0 ? min(1, x / y) : 0 }
        self.from = Date(timeIntervalSince1970: a); self.to = Date(timeIntervalSince1970: b)
        coverageBefore = share(seen[0], of: length); coverageDuring = share(seen[1], of: length)
        let readEnough = min(coverageBefore, coverageDuring) >= Self.enough

        lines = []; held = []
        for m in HistoryMetric.replayOrder {
            guard let c = timeline.columns[m] else { continue }
            let s = sums(c)
            guard s[0].w + s[1].w > 0 else { continue }
            if Self.limits.contains(m) || m.isLevel {
                func figure(_ x: Sum) -> Double? { m.isLevel ? (x.w > 0 ? x.top : nil) : x.mean }
                // No limit in a stretch that was read is an answer; no pressure level is only a missing reading.
                held.append(Held(metric: m, before: figure(s[0]), during: figure(s[1]), shareBefore: share(s[0].w, of: seen[0]), shareDuring: share(s[1].w, of: seen[1]),
                                 comparable: readEnough && (!m.isLevel || min(s[0].w, s[1].w) >= Self.enough * length)))
                continue
            }
            let before = share(s[0].w, of: length), during = share(s[1].w, of: length), verdict: Verdict
            if min(before, during) < Self.enough { verdict = .tooThin }
            else if s[0].guessed + s[1].guessed > 0, s[0].guessed < s[0].w || s[1].guessed < s[1].w { verdict = .otherSource }
            else if min(s[0].count, s[1].count) < 3 { verdict = .swingsUnknown(s[1].mean! - s[0].mean!) }
            else {
                let d = s[1].mean! - s[0].mean!
                verdict = abs(d) <= ((s[0].variance + s[1].variance) / 2).squareRoot() ? .withinItsSwings(d) : .differs(d)
            }
            lines.append(Line(metric: m, before: s[0].mean, during: s[1].mean, coverageBefore: before, coverageDuring: during,
                              estimatedBefore: s[0].guessed > 0, estimatedDuring: s[1].guessed > 0, verdict: verdict))
        }
        let notes = timeline.events.map { ($0, $0.time.timeIntervalSince1970) }
        events = notes.filter { $0.1 > a && $0.1 <= b }.map(\.0)
        eventsBefore = notes.filter { $0.1 > start && $0.1 <= a }.map(\.0)
        eventsMayBeMissing = timeline.eventsCompleteFrom.map { $0.timeIntervalSince1970 > start } ?? false
    }
}
