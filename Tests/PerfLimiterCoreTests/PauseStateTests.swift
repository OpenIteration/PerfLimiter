// Optimize with a missing battery reading, after a long silence, and why it is idle.
import Testing
@testable import PerfLimiterCore

private func at(_ t: Double, _ percent: Double?, ac: Bool = false, gpu: Bool = false,
                allowed: Set<OptimizeControl> = Set(OptimizeControl.allCases)) -> PolicyInput {
    PolicyInput(time: t, batteryPercent: percent, onAC: ac, gpuSustained: gpu, allowed: allowed)
}

@Suite struct MissingBatteryReading {
    @Test func nothingIsStartedFromAReadingThatIsNotThere() {
        var s = PolicyState()
        let d = Policy.evaluate(at(0, nil), state: &s)
        #expect(d.band == .normal && d.actions.allSatisfy { $0.value == nil })
        #expect(d.why == "The battery charge cannot be read just now, so no battery rule is started.")
        #expect(d.actions.allSatisfy { $0.reason == "Battery charge not readable" })
        #expect(d.announce == nil)
    }
    @Test func theBandInForceIsKeptAndSaysWhy() {
        var s = PolicyState()
        _ = Policy.evaluate(at(0, 18), state: &s)
        let d = Policy.evaluate(at(5, nil), state: &s)
        #expect(d.band == .saver)
        #expect(d.why == "The battery charge cannot be read just now, so Saver stays as it was until a reading comes back.")
        #expect(d.actions.allSatisfy { !$0.reason.contains("unknown") })
    }
    @Test func unpluggingWithoutAReadingNeverClaimsThePowerAdapter() {
        var s = PolicyState()
        _ = Policy.evaluate(at(0, 60, ac: true), state: &s)
        for t in [5.0, 16, 21, 40] {
            let d = Policy.evaluate(at(t, nil), state: &s)
            #expect(!d.why.contains("power adapter") && d.actions.allSatisfy { !$0.reason.contains("power adapter") })
        }
        #expect(s.band == .normal)
    }
}

@Suite struct AfterALongSilence {
    /// One low reading before sleep and one after it, hours apart, are not two consistent readings.
    @Test func aChangeWaitingToBeConfirmedStartsAgain() {
        var s = PolicyState()
        _ = Policy.evaluate(at(0, 60), state: &s)
        _ = Policy.evaluate(at(40, 35), state: &s)                       // candidate: Balanced
        #expect(Policy.evaluate(at(8000, 35), state: &s).band == .normal)
        #expect(Policy.evaluate(at(8005, 35), state: &s).band == .balanced)
    }
    @Test func theBandInForceStaysAcrossTheGap() {
        var s = PolicyState()
        _ = Policy.evaluate(at(0, 18), state: &s)
        #expect(Policy.evaluate(at(8000, 17), state: &s).band == .saver)
    }
    @Test func aChargerPluggedInDuringTheGapIsStillDebounced() {
        var s = PolicyState()
        _ = Policy.evaluate(at(0, 18), state: &s)
        #expect(Policy.evaluate(at(8000, 90, ac: true), state: &s).band == .saver)
        #expect(Policy.evaluate(at(8011, 90, ac: true), state: &s).band == .saver)     // first of two readings
        #expect(Policy.evaluate(at(8016, 90, ac: true), state: &s).band == .desk)
    }
}

@Suite struct WhyNothingIsLimited {
    @Test func saidForEveryBandThatCanBeIdle() {
        var s = PolicyState()
        #expect(Policy.evaluate(at(0, 80, ac: true), state: &s).idleExplanation?.contains("power adapter") == true)
        var n = PolicyState()
        #expect(Policy.evaluate(at(0, 80), state: &n).idleExplanation?.contains("no battery rule") == true)
        var b = PolicyState()
        #expect(Policy.evaluate(at(0, 35, allowed: [.gpuCap]), state: &b).idleExplanation?.contains("GPU stays busy") == true)
        var u = PolicyState()
        #expect(Policy.evaluate(at(0, 15, allowed: []), state: &u).idleExplanation?.contains("not switched on") == true)
    }
    @Test func silentWhileSomethingIsLimited() {
        var s = PolicyState()
        #expect(Policy.evaluate(at(0, 15), state: &s).idleExplanation == nil)
    }
}
