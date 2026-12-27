// The Desk profile, expiry, undo, and resuming Optimize after a restart.
import Testing
import Foundation
@testable import PerfLimiterCore

private func input(_ time: Double, _ percent: Double, onAC: Bool = false, allowed: Set<OptimizeControl> = Set(OptimizeControl.allCases)) -> PolicyInput {
    PolicyInput(time: time, batteryPercent: percent, onAC: onAC, gpuSustained: true, allowed: allowed)
}
private func values(_ d: Decision) -> [OptimizeControl: Double] {
    Dictionary(uniqueKeysWithValues: d.actions.compactMap { a in a.value.map { (a.control, $0) } })
}

@Suite struct DeskProfile {
    @Test func byDefaultTheAdapterReleasesEverything() {
        var s = PolicyState()
        let d = Policy.evaluate(input(0, 50, onAC: true), state: &s)
        #expect(d.band == .desk && values(d).isEmpty && d.expiresAt == nil)
    }
    @Test func anEditedProfileAppliesWhatWasApproved() {
        var c = PolicyConfig(); c.gpuDesk = 70; c.brightnessDesk = 80
        var s = PolicyState()
        let d = Policy.evaluate(input(0, 50, onAC: true, allowed: [.gpuCap]), state: &s, config: c)
        #expect(values(d) == [.gpuCap: 70])
        #expect(d.skipped == ["brightness: not approved, left alone"])
        #expect(d.why == "On the power adapter: your Desk profile applies.")
    }
    @Test func theProfileIsKeptInOrder() {
        var c = PolicyConfig(); c.gpuDesk = 0; c.brightnessDesk = 1; c.expiresAfterMinutes = -5
        let v = c.validated()
        #expect(v.gpuDesk == 10 && v.brightnessDesk == 25 && v.expiresAfterMinutes == 0)
    }
}

@Suite struct ExpiryAndUndo {
    @Test func changesEndByThemselvesAndReturnAtTheNextLevel() {
        var c = PolicyConfig(); c.expiresAfterMinutes = 10
        var s = PolicyState()
        let first = Policy.evaluate(input(0, 18), state: &s, config: c)
        #expect(first.expiresAt == 600 && !values(first).isEmpty)
        #expect(!values(Policy.evaluate(input(599, 18), state: &s, config: c)).isEmpty)
        let after = Policy.evaluate(input(600, 18), state: &s, config: c)
        #expect(values(after).isEmpty && after.released && after.expiresAt == nil)
        _ = Policy.evaluate(input(700, 8), state: &s, config: c)
        let deeper = Policy.evaluate(input(716, 8), state: &s, config: c)
        #expect(deeper.band == .reserve && !values(deeper).isEmpty && !deeper.released)
    }
    @Test func zeroMinutesNeverEnds() {
        var c = PolicyConfig(); c.expiresAfterMinutes = 0
        var s = PolicyState()
        _ = Policy.evaluate(input(0, 18), state: &s, config: c)
        let later = Policy.evaluate(input(1e6, 18), state: &s, config: c)
        #expect(!values(later).isEmpty && later.expiresAt == nil)
    }
    @Test func undoHoldsUntilTheLevelChanges() {
        var s = PolicyState()
        _ = Policy.evaluate(input(0, 18), state: &s)
        s.undo()
        let undone = Policy.evaluate(input(5, 18), state: &s)
        #expect(values(undone).isEmpty && undone.released)
        #expect(Set(undone.actions.map(\.control)) == Set(OptimizeControl.allCases))
        _ = Policy.evaluate(input(100, 8), state: &s)
        #expect(!values(Policy.evaluate(input(116, 8), state: &s)).isEmpty)
    }
}

@Suite struct ResumeOptimizeAfterRestart {
    @Test func onlyAnAnnouncedRestartLeavesAMark() {
        #expect(OptimizeResume.remember(poweringOff: true, optimizeOn: true, optedIn: true))
        #expect(!OptimizeResume.remember(poweringOff: false, optimizeOn: true, optedIn: true))        // Quit, or a crash
        #expect(!OptimizeResume.remember(poweringOff: true, optimizeOn: false, optedIn: true))        // switched off by hand
        #expect(!OptimizeResume.remember(poweringOff: true, optimizeOn: true, optedIn: false))
    }
    @Test func eachBlockerIsEnough() {
        func resume(remembered: Bool = true, optedIn: Bool = true, disabled: Bool = false, ready: Bool = true, pending: Bool = false, manual: Bool = false) -> Bool {
            OptimizeResume.resume(remembered: remembered, optedIn: optedIn, disabled: disabled, helperReady: ready, restorePending: pending, manualLimitsOn: manual)
        }
        #expect(resume())
        #expect(!resume(remembered: false) && !resume(optedIn: false) && !resume(disabled: true))
        #expect(!resume(ready: false) && !resume(pending: true) && !resume(manual: true))
    }
}
