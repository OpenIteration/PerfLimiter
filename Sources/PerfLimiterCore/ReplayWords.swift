// ReplayWords.swift — how Replay says things. In core so that the wording itself is tested: a gap is
// called a gap, an estimate an estimate, and a coincidence never a cause.
import Foundation

public enum ReplayWords {
    /// The words the panel uses for memory pressure.
    static func level(_ v: Double) -> String { v >= 3 ? "critical" : v > 1 ? "warning" : "normal" }
    public static func value(_ v: Double, _ m: HistoryMetric) -> String {
        if m.isLevel { return level(v) }
        let digits = m.unit == "rpm" || m.unit == "apps" || m.unit == "%" || abs(v) >= 99.95 ? 0 : 1
        let text = String.localizedStringWithFormat("%.\(digits)f", v == 0 ? 0 : v)
        return text + " " + (m == .appBudgets && text == "1" ? "app" : m.unit)
    }
    /// "≈" in front of an estimate. Of a level the highest in the minute.
    public static func value(_ r: ReplayReading, _ m: HistoryMetric) -> String { (r.estimated ? "≈ " : "") + value(m.isLevel ? r.high : r.value, m) }
    public static func difference(_ d: Double, _ m: HistoryMetric) -> String {
        let text = value(abs(d), m)
        // From 20 % to 30 % is ten points, not ten percent.
        return text == value(0, m) ? "no difference" : (d < 0 ? "−" : "+") + (m.unit == "%" ? text.dropLast(1) + (text == "1 %" ? "point" : "points") : text)
    }
    public static func difference(_ m: HistoryMetric, from a: ReplayMoment, to b: ReplayMoment) -> String {
        if m.isLevel, let x = a.readings[m], let y = b.readings[m] { return levels(x.high, y.high) }
        switch b.difference(m, from: a) {
        case .by(let x): return difference(x, m)
        case .otherSource: return "not comparable: one was estimated"
        case .missing: return a.readings[m] != nil ? "only at A" : b.readings[m] != nil ? "only at B" : "–"
        }
    }

    private static func levels(_ a: Double, _ b: Double) -> String { level(a) == level(b) ? "the same" : b > a ? "higher" : "lower" }

    /// "45 s", "3 min 20 s", "2 h 5 min", "3 days 4 h".
    public static func span(_ seconds: Double) -> String {
        let s = abs(seconds)
        if s < 0.95 { return String.localizedStringWithFormat("%.1f s", s) }
        let whole = Int(min(s, 1e9).rounded())
        func pair(_ big: Int, _ name: String, _ small: Int, _ smallName: String) -> String { "\(big) \(name)" + (small > 0 ? " \(small) \(smallName)" : "") }
        if whole < 60 { return "\(whole) s" }
        if whole < 3600 { return pair(whole / 60, "min", whole % 60, "s") }
        if whole < 86400 { return pair(whole / 3600, "h", whole % 3600 / 60, "min") }
        return pair(whole / 86400, whole < 172800 ? "day" : "days", whole % 86400 / 3600, "h")
    }
    /// Where the reading is, seen from the instant. Empty when it is right there.
    public static func away(_ seconds: Double) -> String { abs(seconds) < 0.5 ? "" : span(seconds) + (seconds < 0 ? " before" : " after") }

    /// What stands under a figure: the minute it sums up, its spread, and how far away it was read.
    public static func note(_ r: ReplayReading, _ m: HistoryMetric) -> String {
        var parts: [String] = []
        if r.span > 0 {
            func bare(_ v: Double) -> String { String(value(v, m).prefix { $0 != " " }) }
            parts.append(bare(r.low) == bare(r.high) ? (m.isLevel ? "all of the minute" : "mean of the minute") : "minute, \(bare(r.low)) to \(bare(r.high))")
        }
        if r.estimated { parts.append("estimated") }
        let far = away(r.away)
        if !far.isEmpty { parts.append("read \(far)") }
        return parts.joined(separator: ", ")
    }
    /// What stands in place of a figure.
    public static func missing(_ m: HistoryMetric, in moment: ReplayMoment) -> String {
        if ReplayChange.limits.contains(m) { return "none recorded" }
        guard let d = moment.nearest[m] else { return "not recorded in this time" }
        return "not read; nearest \(away(d).isEmpty ? "right beside it" : away(d))"
    }
    /// One sentence for VoiceOver.
    public static func spoken(_ moment: ReplayMoment) -> String {
        let read = HistoryMetric.replayOrder.compactMap { m in moment.readings[m].map { "\(m.title) \($0.estimated ? "about " : "")\(value(m.isLevel ? $0.high : $0.value, m))" } }
        return read.isEmpty ? "No readings at this moment." : read.joined(separator: ", ") + "."
    }

    // MARK: What changed?

    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded())) %" }
    /// Never a cause: PerfLimiter cannot know one.
    public static let coincidence = "These were recorded in the same stretch of time. That does not show that one led to the other."

    public static func summary(_ c: ReplayChange) -> String {
        if c.coverageBefore == 0, c.coverageDuring == 0 { return "Nothing was read in either stretch, so there is nothing to compare." }
        if c.tooThin { return "Too little was read to compare: \(percent(c.coverageDuring)) of this stretch and \(percent(c.coverageBefore)) of the one before." }
        let sure = c.lines.filter { if case .differs(let d) = $0.verdict { return difference(d, $0.metric) != "no difference" } else { return false } }.count
        let limits = c.held.filter { !$0.metric.isLevel && difference($0) != same }.count
        return "Readings cover \(percent(c.coverageDuring)) of this stretch and \(percent(c.coverageBefore)) of the one before. "
            + (sure == 0 ? "Nothing differs by more than its own ups and downs." : sure == 1 ? "One figure differs by more than its own ups and downs." : "\(sure) figures differ by more than their own ups and downs.")
            + (limits == 0 ? "" : limits == 1 ? " One limit differs." : " \(limits) limits differ.")
    }
    public static func verdict(_ l: ReplayChange.Line) -> String {
        switch l.verdict {
        case .differs(let d): return difference(d, l.metric)
        case .withinItsSwings(let d):
            let t = difference(d, l.metric)
            return t == "no difference" ? t : t + ", within its ups and downs"
        case .swingsUnknown(let d):
            let t = difference(d, l.metric)
            return t == "no difference" ? t : t + ", too few readings to know its ups and downs"
        case .tooThin: return "too few readings (\(percent(l.coverageBefore)) and \(percent(l.coverageDuring)))"
        case .otherSource: return "not comparable: part of it was estimated"
        }
    }
    public static func mean(_ v: Double?, _ m: HistoryMetric, estimated: Bool = false) -> String { v.map { (estimated ? "≈ " : "") + value($0, m) } ?? "not read" }
    public static func held(_ mean: Double?, _ share: Double, _ m: HistoryMetric) -> String {
        if m.isLevel { return mean.map { $0 > 1 ? "up to " + level($0) : level($0) } ?? "not read" }
        guard let mean, share > 0 else { return "none recorded" }
        return value(mean, m) + (share >= 0.995 ? " throughout" : " for \(share < 0.01 ? "under 1 %" : percent(share)) of the time")
    }
    public static let same = "the same"
    /// Where a limit or the memory pressure was, seen from one stretch to the other.
    public static func difference(_ h: ReplayChange.Held) -> String {
        guard h.comparable else { return "too few readings" }
        guard let a = h.before else { return "only in this stretch" }
        guard let b = h.during else { return "only in the stretch before" }
        if h.metric.isLevel { return levels(a, b) }
        let d = difference(b - a, h.metric)
        if d != "no difference" { return d }
        return held(a, h.shareBefore, h.metric) == held(b, h.shareDuring, h.metric) ? same : h.shareDuring > h.shareBefore ? "for longer" : "for less time"
    }
}

public extension HistoryMetric {
    /// The order Replay lists them in: load, power, heat, memory, fans, battery, limits.
    static let replayOrder: [HistoryMetric] = [.cpuUsage, .gpuUsage, .systemPower, .cpuPower, .gpuPower, .temperature, .memoryUsed, .memoryPressure, .fanSpeed, .batteryCharge,
                                               .cpuAsked, .gpuAsked, .gpuCap, .appBudgets]
}
