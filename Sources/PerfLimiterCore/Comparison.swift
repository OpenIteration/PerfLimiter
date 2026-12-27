// Comparison.swift: what may be said after trying the same work with and without a limit.
// Pure: it only judges runs somebody measured. It claims nothing from too little.
import Foundation

public struct ComparisonRun: Codable, Equatable, Sendable {
    /// Which setting this run had ("unlimited", "GPU 50 %").
    public var arm: String
    /// Runs taken back to back share a number; the order within a pair should alternate.
    public var pair: Int
    public var seconds: Double
    /// Work finished (tokens, frames, files): the same unit in every run.
    public var work: Double
    /// Energy used, nil when it was not measured.
    public var joules: Double?
    public var completed: Bool
    /// macOS reported serious thermal pressure during the run.
    public var hot: Bool
    public init(arm: String, pair: Int, seconds: Double, work: Double, joules: Double? = nil, completed: Bool = true, hot: Bool = false) {
        self.arm = arm; self.pair = pair; self.seconds = seconds; self.work = work
        self.joules = joules; self.completed = completed; self.hot = hot
    }
    var valid: Bool {
        completed && seconds.isFinite && seconds > 0 && work.isFinite && work > 0 && (joules.map { $0.isFinite && $0 > 0 } ?? true)
    }
}

/// The candidate's value divided by the baseline's, over the pairs.
public struct Spread: Equatable, Sendable {
    public var median, low, high: Double
    init?(_ values: [Double]) {
        let v = values.sorted()
        guard !v.isEmpty else { return nil }
        median = v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
        low = v[0]; high = v[v.count - 1]
    }
}

public struct ComparisonResult: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable { case faster, slower, noClearDifference, inconclusive(String) }
    public var verdict: Verdict
    /// Work per second, candidate over baseline.
    public var rate: Spread?
    /// Energy per unit of work; nil unless every counted pair was measured.
    public var energyPerWork: Spread?
    public var pairsCounted: Int
    public var pairsTried: Int
    public var failedRuns: Int
}

public enum Comparison {
    public static let minimumPairs = 3
    /// A difference smaller than this is not told apart from noise.
    public static let smallestEffect = 0.03

    public static func compare(_ runs: [ComparisonRun], baseline: String, candidate: String) -> ComparisonResult {
        let mine = runs.filter { $0.arm == baseline || $0.arm == candidate }
        let pairs = Dictionary(grouping: mine, by: \.pair)
        let counted: [(b: ComparisonRun, c: ComparisonRun)] = pairs.keys.sorted().compactMap { n in
            let b = pairs[n]!.filter { $0.arm == baseline }, c = pairs[n]!.filter { $0.arm == candidate }
            guard b.count == 1, c.count == 1, b[0].valid, c[0].valid else { return nil }
            return (b[0], c[0])
        }
        let rate = Spread(counted.map { ($0.c.work / $0.c.seconds) / ($0.b.work / $0.b.seconds) })
        let energies = counted.compactMap { p -> Double? in
            guard let b = p.b.joules, let c = p.c.joules else { return nil }
            return (c / p.c.work) / (b / p.b.work)
        }
        var result = ComparisonResult(verdict: .noClearDifference, rate: rate,
                                      energyPerWork: energies.count == counted.count ? Spread(energies) : nil,
                                      pairsCounted: counted.count, pairsTried: pairs.count, failedRuns: mine.filter { !$0.valid }.count)
        if baseline == candidate { result.verdict = .inconclusive("A setting cannot be compared with itself.") }
        else if counted.count < minimumPairs { result.verdict = .inconclusive("At least \(minimumPairs) complete pairs are needed; there are \(counted.count).") }
        else if counted.contains(where: { $0.b.hot || $0.c.hot }) { result.verdict = .inconclusive("The Mac was too hot during a run, so the numbers cannot be compared.") }
        else if let r = rate, r.low > 1, r.median >= 1 + smallestEffect { result.verdict = .faster }
        else if let r = rate, r.high < 1, r.median <= 1 - smallestEffect { result.verdict = .slower }
        return result
    }
}
