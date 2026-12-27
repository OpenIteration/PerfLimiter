import Testing
@testable import PerfLimiterCore

@Suite struct RestartResumeTests {
    /// Restart with the app running: it quits first (limits released), then the helper stops.
    @Test func limitsComeBackAfterARestartWithTheAppRunning() {
        var notice = PowerOffNotice(); notice.announce(100)
        let remembered = RestartResume.remember(poweringOff: notice.holds(101), limitsOn: true, resumeAfterRestart: true)
        #expect(remembered)
        #expect(RestartResume.resume(limitsOn: false, remembered: remembered, cleanStop: true, resumeAfterRestart: true, safeMode: false))
    }
    @Test func anOrdinaryQuitStaysOff() {
        var notice = PowerOffNotice()
        #expect(!notice.holds(100))
        notice.announce(100)                                                  // a restart that was cancelled
        #expect(!notice.holds(100 + PowerOffNotice.holdsFor))
        #expect(!RestartResume.remember(poweringOff: false, limitsOn: true, resumeAfterRestart: true))
    }
    @Test func theSwitchAndTheSafetyRulesStillDecide() {
        #expect(!RestartResume.remember(poweringOff: true, limitsOn: true, resumeAfterRestart: false))
        #expect(!RestartResume.remember(poweringOff: true, limitsOn: false, resumeAfterRestart: true))
        #expect(!RestartResume.resume(limitsOn: true, remembered: true, cleanStop: false, resumeAfterRestart: true, safeMode: false))
        #expect(!RestartResume.resume(limitsOn: true, remembered: true, cleanStop: true, resumeAfterRestart: false, safeMode: false))
        #expect(!RestartResume.resume(limitsOn: false, remembered: true, cleanStop: true, resumeAfterRestart: true, safeMode: true))
        #expect(RestartResume.resume(limitsOn: true, remembered: false, cleanStop: true, resumeAfterRestart: true, safeMode: false))
    }
}
