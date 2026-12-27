// Failure cases not covered elsewhere: one restore of several failing, and somebody else changing
// a setting while its restore is still pending. TESTING.md lists where each case is tested.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct PartialFailure {
    private func twoHeld() -> (ControlCoordinator, FakeAdapter, FakeAdapter) {
        let ac = mode("ac", 0), screen = brightness(80)
        let (c, _) = rig([ac, screen])
        let t = c.beginSession()!
        _ = c.apply(acKey, .number(1), token: t)
        _ = c.apply(screen.descriptor.key, .number(40), token: t)
        return (c, ac, screen)
    }
    @Test func oneFailingRestoreDoesNotHoldBackTheOthers() {
        let (c, ac, screen) = twoHeld()
        ac.failRelease = true
        let report = c.turnOff(reason: "test")
        #expect(!report.clean && report.pending.map(\.key) == [acKey])
        #expect(screen.hardware == .number(80) && ac.hardware == .number(1))
        #expect(c.mode == .recoveryPending)
        ac.failRelease = false
        #expect(c.retryPending().clean)
        #expect(ac.hardware == .number(0) && c.mode == .monitoring)
    }
    @Test func aChangeByHandWhileARestoreIsPendingIsKept() {
        let (c, ac, _) = twoHeld()
        ac.failRelease = true
        _ = c.turnOff(reason: "test")
        ac.hardware = .number(2)                          // somebody picks High Power meanwhile
        ac.failRelease = false
        let writes = ac.writes.count
        #expect(c.retryPending().clean)
        #expect(ac.hardware == .number(2) && ac.writes.count == writes)
    }
}
