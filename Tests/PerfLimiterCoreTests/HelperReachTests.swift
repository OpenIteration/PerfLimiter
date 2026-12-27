// What the app believes about the helper through drops and unreadable replies.
import Testing
@testable import PerfLimiterCore

@Suite struct HelperDisconnect {
    @Test func aBrokenConnectionIsBelievedAtOnce() {
        var h = HelperReach(reachable: true)
        h.disconnected()
        #expect(!h.reachable)
        h.heartbeat(true)
        #expect(h.reachable)
    }
    @Test func oneMissingStatusIsForgivenAndTwoAreNot() {
        var h = HelperReach(reachable: true)
        h.statusMissing()
        #expect(h.reachable && h.unreadable == 1)
        h.statusMissing()
        #expect(!h.reachable && h.unreadable == 2)
        h.heartbeat(true)                      // alive but not understood: still not reachable
        #expect(!h.reachable)
        h.statusRead()
        #expect(h.reachable && h.unreadable == 0)
    }
    @Test func aHelperThatNeverAnsweredIsNotCalledUnreadable() {
        var h = HelperReach()
        for _ in 0..<5 { h.statusMissing() }
        #expect(h.unreadable == 0 && !h.reachable)
    }
    @Test func theCountIsBounded() {
        var h = HelperReach(reachable: true)
        for _ in 0..<50 { h.statusMissing() }
        #expect(h.unreadable == 9)
    }
}
