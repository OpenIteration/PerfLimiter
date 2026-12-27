// HistoryCompare.swift — the same figures for the period before, and the notes of one kind.
import Foundation

public extension HistoryEvent.Kind {
    static let listed: [HistoryEvent.Kind] = [.charger, .mode, .change, .userOverride, .thermal, .reminder, .note]
    var title: String {
        switch self {
        case .charger: return "Charger"
        case .mode: return "Modes"
        case .change: return "Changes by PerfLimiter"
        case .userOverride: return "Changes by you"
        case .thermal: return "Heat"
        case .reminder: return "Reminders"
        case .note: return "Notes"
        }
    }
}

public extension Array where Element == HistoryEvent {
    /// Newest first; nil keeps every kind.
    func newestFirst(of kind: HistoryEvent.Kind?) -> [HistoryEvent] {
        filter { kind == nil || $0.kind == kind }.sorted { $0.time > $1.time }
    }
}

public extension HistoryStore {
    /// Fewer readings than this share of a period are not compared.
    static let comparisonCoverage = 0.1

    /// Lowest, mean and peak of the period before this one, from what is still kept.
    func previousPeriodText(_ metric: HistoryMetric, _ range: HistoryRange, now: Date) -> String {
        // Single readings go back 15 minutes only; what was before that is kept as minutes.
        // The minute in which this period began is left to this period.
        let v = view(metric, range, now: now.addingTimeInterval(-range.seconds), single: range == .minute, endedOnly: true)
        let head = "The \(range.rawValue) before"
        guard let lo = v.min, let mean = v.mean, let peak = v.peak else { return head + ": no readings kept." }
        let share = v.observedSeconds / range.seconds
        guard share >= Self.comparisonCoverage else { return head + ": too few readings to compare." }
        func n(_ x: Double) -> String { (abs(x) < 10 ? String(format: "%.1f", x) : String(format: "%.0f", x)) + " " + metric.unit }
        return head + ": min \(n(lo)) · mean \(n(mean)) · peak \(n(peak)) (readings cover \(Int((share * 100).rounded())) % of it)."
    }
}
