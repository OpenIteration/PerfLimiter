// Fast user switching with made-up users, on the same controller the helper uses, against a
// pretend device. The two-account test on a real Mac is not done here.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct AnotherPersonAtTheScreen {
    @Test func theSamePersonAndTheLoginWindowChangeNothing() {
        var o = ConsoleOwner()
        o.claim(console: 501)
        let same = o.changed(console: 501), login = o.changed(console: nil), back = o.changed(console: 501)
        #expect(!same && !login && !back && o.uid == 501)
    }
    @Test func someoneElseEndsItOnce() {
        var o = ConsoleOwner()
        o.claim(console: 501)
        o.claim(console: 502)                                        // a later request does not move the owner
        let other = o.changed(console: 502), again = o.changed(console: 502)
        #expect(other && !again && o.uid == 502)
    }
    @Test func limitsResumedWithNobodyLoggedInBelongToTheFirstWhoArrives() {
        var o = ConsoleOwner()
        let nobody = o.changed(console: nil), first = o.changed(console: 501), second = o.changed(console: 502)
        #expect(!nobody && !first && second)
    }
}
