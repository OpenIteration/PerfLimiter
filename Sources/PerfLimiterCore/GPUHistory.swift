// GPUHistory.swift — what was asked of the GPU beside what was seen, and the last measured work rate.
import Foundation

public extension HistoryMetric {
    /// What to record about the GPU limit at this moment. Nothing while no limit is asked or held:
    /// a gap then means "no limit", never "0".
    static func gpuLimit(level: Int?, capWatts: Double?) -> [HistoryMetric: Double] {
        var out: [HistoryMetric: Double] = [:]
        if let level, level < 100 { out[.gpuAsked] = Double(max(level, 0)) }
        if let w = capWatts, w > 0 { out[.gpuCap] = w }
        return out
    }
    /// The other things recorded for Replay: the CPU level and the app budgets only while there are any, the
    /// fastest fan and the memory pressure. 0 rpm is a reading (a fan at rest); a Mac without fans has none.
    static func alsoHeld(cpuLevel: Int?, appBudgets: Int, fans: [Double], memoryPressure: Int? = nil) -> [HistoryMetric: Double] {
        var out: [HistoryMetric: Double] = [:]
        if let cpuLevel, cpuLevel < 100 { out[.cpuAsked] = Double(max(cpuLevel, 0)) }
        if appBudgets > 0 { out[.appBudgets] = Double(appBudgets) }
        if let rpm = fans.filter(\.isFinite).max() { out[.fanSpeed] = rpm }
        if let p = memoryPressure, p > 0 { out[.memoryPressure] = Double(p) }
        return out
    }
}

public enum GPUThroughput {
    /// `free` and `capped` are units of the test load finished per second.
    public static func text(free: Double, capped: Double, level: Int, date: String) -> String? {
        guard free > 0, capped >= 0, free.isFinite, capped.isFinite else { return nil }
        return "Last check of this Mac (\(date)): with a \(level) % power target the test load did \(Int((capped / free * 100).rounded())) % of the work per second it did without one. Other programs can behave differently."
    }
}
