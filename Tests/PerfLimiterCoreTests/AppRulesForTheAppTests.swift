// Decisions the app takes from what the helper says. The views only show them.
import Testing
@testable import PerfLimiterCore
import PerfLimiterShared

@Suite struct FanMemoryTests {
    @Test func aSpeedTheHelperEndedIsNotRemembered() {
        var app = LimitConfig(); app.overclock = true; app.fanRPM = 4000
        var helper = app; helper.clearFanRequest()                              // sleep or heat
        #expect(LimitConfig.fansWereTakenBack(app: app, helper: helper))
        #expect(!LimitConfig.fansWereTakenBack(app: app, helper: app))
        helper.overclock = nil                                                  // everything ended: handled on its own
        #expect(!LimitConfig.fansWereTakenBack(app: app, helper: helper))
    }
}

private func status(cpu: Int, gpu: Int, fields: [(String, String)] = [], on: Bool = true) -> HelperStatus {
    var s = HelperStatus()
    s.config.enabled = on; s.config.linked = false; s.config.cpuLevel = cpu; s.config.gpuLevel = gpu; s.applied = on
    s.fields = fields.map { FieldStatus(key: FieldKey($0.0), title: $0.1, unit: "", capability: .direct, method: "",
                                        original: nil, requested: nil, applied: nil, state: .applied, note: "", lastCheck: nil) }
    return s
}

@Suite struct ManagerLineTests {
    private func line(_ s: HelperStatus, reachable: Bool = true) -> String { ManagerLine.text(status: s, reachable: reachable, overclockOn: false) }
    @Test func pausingAppsIsAChange() {
        for cpu in [90, 60] {
            #expect(line(status(cpu: cpu, gpu: 100)) == "PerfLimiter manages: CPU time budget (pauses busy apps)")
            #expect(status(cpu: cpu, gpu: 100).limitsSomething)
        }
        #expect(line(status(cpu: 40, gpu: 100, fields: [("power.mode", "Energy mode")])) == "PerfLimiter manages: CPU time budget (pauses busy apps), Energy mode")
        #expect(ManagerLine.text(status: status(cpu: 60, gpu: 100), reachable: true, overclockOn: false, optimizeBand: "Saver").hasSuffix("(pauses busy apps)"))
    }
    @Test func nothingLimitedIsNotCalledLimited() {
        #expect(line(status(cpu: 100, gpu: 100)) == "PerfLimiter is on — nothing changed yet")
        #expect(!status(cpu: 100, gpu: 100).limitsSomething)
        #expect(!status(cpu: 100, gpu: 100, fields: [("fan.speed", "Fan")]).limitsSomething)
        #expect(status(cpu: 100, gpu: 50, fields: [("gpu.cap", "GPU power cap")]).limitsSomething)
    }
    @Test func aDimmedDisplayIsAChangeToo() {
        #expect(ManagerLine.text(status: status(cpu: 100, gpu: 100), reachable: true, overclockOn: false, userHeld: ["Display brightness"]) == "PerfLimiter manages: Display brightness")
    }
    @Test func aSilentHelperIsNotSaidToManage() {
        let s = status(cpu: 60, gpu: 50, fields: [("gpu.cap", "GPU power cap")])
        #expect(line(s, reachable: false) == "The helper is not answering — what is applied now is not known")
        #expect(ManagerLine.text(status: nil, reachable: false, overclockOn: false) == "Managed by macOS")
    }
}

@Suite struct GPUWordsTests {
    private func words(_ change: (inout LimitConfig) -> Void, hasCap: Bool = true, held: Double? = nil) -> String {
        var c = LimitConfig(); c.gpuReferenceWatts = 68; c.gpuLevel = 50; change(&c)
        return GPUWords.subtitle(config: c, hasCap: hasCap, readBackW: held)
    }
    @Test func cappedOnlyWhenItIs() {
        #expect(words { _ in } == "GPU will be capped at 34 W")                       // limits off
        #expect(words { $0.enabled = true } == "GPU cap of 34 W asked for")           // not read back
        #expect(words({ $0.enabled = true }, held: 34) == "GPU capped at 34 W")
        #expect(words { $0.overclock = true; $0.linked = true; $0.cpuLevel = 50 } == "GPU: level not used during Sustained performance")
        #expect(words({ $0.enabled = true; $0.linked = true; $0.cpuLevel = 50 }, hasCap: false) == "GPU: no power cap on this Mac")
        #expect(words { $0.gpuLevel = 100 } == "GPU: no limit")
    }
}

@Suite struct CalibrationTests {
    @Test func theMeasurementAsksForNothingThatSlowsTheGPU() {
        var c = LimitConfig(); c.enabled = true; c.linked = true; c.cpuLevel = 30; c.gpuLevel = 30
        let p = c.calibrationProbe()
        #expect(p.effectiveGPU == 100 && !p.cpuRule(level: p.effectiveCPU).asksForLowPowerMode)
        c.lowPowerModeAtOrBelow = 100
        #expect(!c.calibrationProbe().cpuRule(level: c.calibrationProbe().effectiveCPU).asksForLowPowerMode)
    }
}

@Suite struct DisplayFollowsTests {
    @Test func limitsFoundOnAtLaunchReachTheDisplay() {
        #expect(BoostRule.displayMustFollow(firstLook: true, wasOn: false, isOn: true))
        #expect(BoostRule.displayMustFollow(firstLook: false, wasOn: false, isOn: true))          // plctl
        #expect(BoostRule.displayMustFollow(firstLook: false, wasOn: true, isOn: false))
        #expect(BoostRule.displayMustFollow(firstLook: false, wasOn: false, isOn: false))
        #expect(!BoostRule.displayMustFollow(firstLook: false, wasOn: true, isOn: true))          // nothing new: a hand-set brightness is left alone
    }
}

@Suite struct GPUMemoryInForceTests {
    @Test func theReadBackCountsAndZeroMeansMacOS() throws {
        let r = try #require(GPUMemoryRange(totalMB: 65_536, defaultMB: 49_152))
        #expect(r.inForce(57_344) == 57_344)             // set by another program or plctl
        #expect(r.inForce(16_384) == 16_384)             // lower than macOS's own
        #expect(r.inForce(0) == 49_152 && r.inForce(nil) == 49_152)
    }
}

@Suite struct BackgroundWordsTests {
    @Test func neverIsSaidAsNever() {
        #expect(CPULevelPreview.backgroundDetail(wanted: false, threshold: -1) == "Never used.")
        #expect(CPULevelPreview.backgroundDetail(wanted: false, threshold: 30) == "Used at CPU ≤ 30 %.")
        #expect(!CPULevelPreview.backgroundDetail(wanted: true, threshold: 30).contains("only"))
    }
}
