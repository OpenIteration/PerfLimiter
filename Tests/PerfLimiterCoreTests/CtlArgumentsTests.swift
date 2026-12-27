// What `plctl` accepts before it changes anything, and what its other-part commands leave alone.
import Testing
import PerfLimiterCore
import PerfLimiterShared

@Suite struct CommandLineArguments {
    @Test(arguments: [["set", "--cpu", "80%"], ["set", "--cpu", "8O"], ["set", "--cpu=80"], ["set", "--cpu"], ["set", "--minutes", "8h"],
                      ["set", "--gpu", "--link"], ["set", "--cpus", "50"], ["set", "50"], ["set", "--fan", "fast"], ["set", "--fan", "3000,"],
                      ["prefs", "--link"], ["fan", "3000", "--minute", "5"], ["gpu-memory", "32", "64"], ["performance", "on", "--fan"]])
    func aMistakeStopsBeforeAnythingChanges(args: [String]) {
        #expect(CtlArguments.problem(args) != nil)
    }
    @Test(arguments: [["set"], ["set", "--unlink", "--cpu", "100", "--gpu", "30"], ["set", "--link", "--cpu", "40", "--minutes", "480"],
                      ["set", "--fan", "3000,2400", "--no-lpm", "--duty", "--lpm-at", "50", "--gpu-ref", "60", "--automatic"],
                      ["set", "--fan", "auto", "--no-duty"], ["prefs", "--cpu", "50", "--unlink"], ["fan", "auto"], ["fan", "3000", "--minutes", "5"],
                      ["gpu-memory", "info"], ["performance", "on", "--fans", "--gpu-memory"], ["overclock", "on", "--no-fans", "--no-gpu-memory"],
                      ["performance"], ["status"], ["off"], []])
    func theDocumentedFormsPass(args: [String]) {
        #expect(CtlArguments.problem(args) == nil)
    }
    @Test func aLaterCommandDoesNotCutALongerAuthorizationShort() {
        #expect(CtlArguments.minutes(asked: nil, leaseSeconds: nil) == 60)
        #expect(CtlArguments.minutes(asked: nil, leaseSeconds: 90) == 60)
        #expect(CtlArguments.minutes(asked: nil, leaseSeconds: 28_770) == 480)
        #expect(CtlArguments.minutes(asked: 5, leaseSeconds: 28_770) == 5)
    }
    @Test func endingSustainedPerformanceTakesOnlyWhatCameWithIt() {
        var c = LimitConfig()
        c.enabled = true; c.cpuLevel = 40; c.overclock = true; c.fanRPMs = [6000, 6000]; c.gpuMemoryMB = 40_960
        var offered = c; offered.endPerformance(offerMB: 40_960)
        #expect(offered.overclock == nil && !offered.wantsFixedFans && offered.gpuMemoryMB == nil && offered.enabled && offered.cpuLevel == 40)
        var chosen = c; chosen.endPerformance(offerMB: 44_032)
        #expect(chosen.gpuMemoryMB == 40_960)
    }
    /// `plctl fan auto` after `plctl overclock on`: nothing is left that would open a new session.
    @Test func theFansOnTheirOwnEndSustainedPerformanceAndItsMemorySize() {
        var c = LimitConfig()
        c.overclock = true; c.fanRPMs = [6000, 6000]; c.gpuMemoryMB = 40_960
        var auto = c; auto.beginFansAlone(offerMB: 40_960)
        #expect(!auto.wantsManaging && auto.gpuMemoryMB == nil)
        var chosen = c; chosen.beginFansAlone(offerMB: 44_032)          // a size chosen by hand stays
        #expect(chosen.gpuMemoryMB == 40_960 && !chosen.wantsOverclock && !chosen.wantsFixedFans)
        var without = c; without.overclock = nil; without.beginFansAlone(offerMB: 40_960)
        #expect(without.gpuMemoryMB == 40_960)
    }
}
