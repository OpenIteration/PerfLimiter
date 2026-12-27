// ClusterLoad.swift — the load of each kind of core, from the per-core readings.
import Foundation

public struct ClusterLoad: Equatable, Sendable {
    /// 0...1, the mean over the cores of that kind; nil where the Mac has none.
    public var performance: Double?, efficiency: Double?

    /// macOS numbers the efficiency cores first on Apple Silicon (read from the registry of a
    /// Mac16,5, 24 December 2026; not checked on other chips). nil when the counts do not add up
    /// to the number of readings, so that a guess is never shown.
    public init?(perCore: [Double], performanceCores: Int, efficiencyCores: Int) {
        guard performanceCores >= 0, efficiencyCores >= 0, !perCore.isEmpty,
              perCore.count == performanceCores + efficiencyCores, perCore.allSatisfy(\.isFinite) else { return nil }
        func mean(_ a: ArraySlice<Double>) -> Double? { a.isEmpty ? nil : a.reduce(0, +) / Double(a.count) }
        efficiency = mean(perCore.prefix(efficiencyCores))
        performance = mean(perCore.suffix(performanceCores))
    }
}
