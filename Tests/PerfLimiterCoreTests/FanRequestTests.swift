import Testing
@testable import PerfLimiterShared

@Suite struct FanRequests {
    @Test func theRequestBecomesWhatIsHeld() {
        var c = LimitConfig(); c.fanRPM = 9999
        c.recordFans(held: [5777, 5777]); #expect(c.fanRPM == 5777 && c.fanRPMs == nil)
        c.fanRPM = 9999
        c.recordFans(held: [5777, 6200]); #expect(c.fanRPM == nil && c.fanRPMs == [5777, 6200])
        c.recordFans(held: [5000, 5000]); #expect(c.fanRPMs == [5000, 5000] && c.fanRPM == nil)
    }
    @Test func aRequestInRangeKeepsItsForm() {
        var c = LimitConfig(); c.fanRPM = 3000
        c.recordFans(held: [3000, 3000]); #expect(c.fanRPM == 3000 && c.fanRPMs == nil)
        c.recordFans(held: []); #expect(c.fanRPM == 3000)
    }
}
