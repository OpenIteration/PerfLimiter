import Testing
@testable import PerfLimiterCore

@Suite struct SleepGateTests {
    @Test func checksWaitUntilTheWakeHandlerHasRun() {
        var g = SleepGate(); #expect(!g.holds(10))
        g.willSleep(10); #expect(g.holds(10) && g.holds(15))          // the timer fires first after the wake
        g.didWake(); #expect(!g.holds(15))
    }
    @Test func aWakeThatIsNeverAnnouncedDoesNotStopThemForGood() {
        var g = SleepGate(); g.willSleep(10)
        #expect(!g.holds(10 + SleepGate.longest))
    }
}
