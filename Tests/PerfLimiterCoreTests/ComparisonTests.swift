// Made-up runs: what may and may not be claimed from them.
import Testing
@testable import PerfLimiterCore

@Suite struct Comparisons {
    private func runs(_ rates: [(Double, Double)], joules: (Double, Double)? = nil) -> [ComparisonRun] {
        rates.enumerated().flatMap { i, r in
            [ComparisonRun(arm: "off", pair: i, seconds: 10, work: r.0, joules: joules?.0),
             ComparisonRun(arm: "50", pair: i, seconds: 10, work: r.1, joules: joules?.1)]
        }
    }
    private func judge(_ r: [ComparisonRun]) -> ComparisonResult { Comparison.compare(r, baseline: "off", candidate: "50") }
    private func inconclusive(_ r: ComparisonResult) -> Bool { if case .inconclusive = r.verdict { return true }; return false }

    @Test func clearlySlowerWithItsEnergy() {
        let r = judge(runs([(100, 70), (102, 69), (98, 72)], joules: (400, 200)))
        #expect(r.verdict == .slower && r.pairsCounted == 3)
        #expect(r.rate?.median == 0.7)
        #expect((r.energyPerWork?.median ?? 0) < 0.75)
    }
    @Test func clearlyFaster() { #expect(judge(runs([(100, 120), (100, 118), (100, 125)])).verdict == .faster) }
    @Test func oneRunEitherWayIsNotADifference() {
        #expect(judge(runs([(100, 90), (100, 104), (100, 92)])).verdict == .noClearDifference)
        #expect(judge(runs([(100, 99), (100, 98), (100, 99)])).verdict == .noClearDifference)     // too small to tell
    }
    @Test func tooFewPairsOrFailedRuns() {
        #expect(inconclusive(judge(runs([(100, 50), (100, 50)]))))
        var r = runs([(100, 50), (100, 50), (100, 50)])
        r[1].completed = false
        let j = judge(r)
        #expect(inconclusive(j) && j.pairsCounted == 2 && j.pairsTried == 3 && j.failedRuns == 1)
    }
    @Test func aHotRunSpoilsTheComparison() {
        var r = runs([(100, 50), (100, 50), (100, 50)])
        r[3].hot = true
        #expect(inconclusive(judge(r)))
    }
    @Test func energyOnlyWhenEveryCountedPairHasIt() {
        var r = runs([(100, 50), (100, 50), (100, 50)], joules: (10, 5))
        r[0].joules = nil
        #expect(judge(r).energyPerWork == nil && judge(r).verdict == .slower)
    }
    @Test func nothingIsNotAResult() {
        #expect(inconclusive(judge([])))
        #expect(inconclusive(Comparison.compare(runs([(1, 1), (1, 1), (1, 1)]), baseline: "off", candidate: "off")))
    }
}
