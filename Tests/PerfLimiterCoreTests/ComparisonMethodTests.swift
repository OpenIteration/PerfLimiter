// Made-up runs and clocks: how a comparison proceeds, and what may be suggested from it.
import Testing
@testable import PerfLimiterCore

private let calm = ComparisonConditions(onAC: true, lowPowerMode: false, hot: false, system: "A")

@Suite struct OneThingAtATime {
    @Test func exactlyOneDifference() {
        #expect(ComparisonSetup.variable(["gpu": "100", "cpu": "100"], ["gpu": "50", "cpu": "100"]) == "gpu")
        #expect(ComparisonSetup.variable(["gpu": "100"], ["gpu": "100"]) == nil)
        #expect(ComparisonSetup.variable(["gpu": "100", "cpu": "100"], ["gpu": "50", "cpu": "50"]) == nil)
        #expect(ComparisonSetup.variable([:], ["fans": "full"]) == "fans")
    }
}

@Suite struct TheSchedule {
    @Test func orderTurnsRoundEveryPair() {
        #expect(ComparisonSchedule.full.runs.map(\.isBaseline) == [true, false, false, true, true, false])
        #expect(ComparisonSchedule.full.seconds == 240 && !ComparisonSchedule.full.isPreliminary)
        #expect(ComparisonSchedule.quick.isPreliminary && ComparisonSchedule.quick.runs.count == 2)
    }
    @Test func warmUpThenTheMeasuredWindowThenTheNext() {
        var p = ComparisonProgress(schedule: .full, now: 1000, conditions: calm)
        let first = ComparisonSchedule.Run(pair: 0, isBaseline: true)
        #expect(p.step(now: 1000, conditions: calm) == .warmUp(first))
        #expect(p.step(now: 1009.9, conditions: calm) == .warmUp(first))
        #expect(p.step(now: 1010, conditions: calm) == .measure(first))
        #expect(p.step(now: 1040, conditions: calm) == .warmUp(.init(pair: 0, isBaseline: false)))
        #expect(p.step(now: 1239.9, conditions: calm) == .measure(.init(pair: 2, isBaseline: false)))
        #expect(p.step(now: 1240, conditions: calm) == .finished)
    }
    @Test(arguments: [(false, false, false, "A", "power source"), (true, true, false, "A", "Low Power Mode"), (true, false, true, "A", "hot"), (true, false, false, "B", "macOS")])
    func aChangeStopsItForGood(onAC: Bool, low: Bool, hot: Bool, system: String, words: String) {
        var p = ComparisonProgress(schedule: .full, now: 0, conditions: calm)
        let changed = ComparisonConditions(onAC: onAC, lowPowerMode: low, hot: hot, system: system)
        guard case .stopped(let why) = p.step(now: 20, conditions: changed) else { Issue.record("not stopped"); return }
        #expect(why.contains(words))
        #expect(p.step(now: 21, conditions: calm) == .stopped(why))
    }
    @Test func theEnergyModeMayChangeWhenItIsWhatIsCompared() {
        var p = ComparisonProgress(schedule: .full, now: 0, conditions: calm, comparingEnergyMode: true)
        var low = calm; low.lowPowerMode = true
        #expect(p.step(now: 20, conditions: low) == .measure(.init(pair: 0, isBaseline: true)))
        p.cancel()
        #expect(p.step(now: 21, conditions: calm) == .stopped("You stopped it."))
    }
}

@Suite struct KeepTheSpeed {
    /// Three pairs; work per second and joules relative to 100 and 1000.
    private func result(_ work: [Double], _ joules: [Double]?) -> ComparisonResult {
        let runs = work.indices.flatMap { i in
            [ComparisonRun(arm: "base", pair: i, seconds: 30, work: 100, joules: joules == nil ? nil : 1000),
             ComparisonRun(arm: "x", pair: i, seconds: 30, work: work[i], joules: joules?[i])]
        }
        return Comparison.compare(runs, baseline: "base", candidate: "x")
    }
    private var a: ComparisonResult { result([99, 98, 99], [800, 810, 790]) }     // keeps speed, saves a fifth
    private var b: ComparisonResult { result([97, 96, 98], [700, 690, 710]) }     // keeps speed, saves more
    private var c: ComparisonResult { result([70, 72, 71], [400, 390, 410]) }     // saves most, too slow

    @Test func theFixtureABC() {
        #expect(SpeedKeptFilter.standing(a) == .keepsSpeed && SpeedKeptFilter.standing(b) == .keepsSpeed && SpeedKeptFilter.standing(c) == .tooSlow)
        #expect(SpeedKeptFilter.choose([("A", a), ("B", b), ("C", c)]) == .use("B"))
        #expect(SpeedKeptFilter.choose([("C", c)]) == .none)
    }
    @Test func overlapsAreNotDecided() {
        let near = result([98, 97, 98], [705, 695, 705])
        #expect(SpeedKeptFilter.choose([("B", b), ("near", near)]) == .tooCloseToCall(["near", "B"]))      // per unit of work "near" uses a little less
        let straddles = result([96, 94, 97], [700, 700, 700])
        #expect(SpeedKeptFilter.standing(straddles) == .tooCloseToCall)
        #expect(SpeedKeptFilter.choose([("s", straddles), ("C", c)]) == .tooCloseToCall(["s"]))
    }
    @Test func noEnergyOrTooFewPairsSuggestsNothing() {
        #expect(SpeedKeptFilter.choose([("A", result([99, 99, 99], nil))]) == .none)
        #expect(SpeedKeptFilter.standing(result([99, 99], [800, 800])) == .notEnoughData)
        #expect(SpeedKeptFilter.choose([("A", result([99, 99, 99], [1100, 900, 800]))]) == .none)      // not a saving in every pair
    }
}
