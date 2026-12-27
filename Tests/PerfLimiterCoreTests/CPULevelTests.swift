import Testing
@testable import PerfLimiterCore
@testable import PerfLimiterShared

@Suite struct CPULevelTests {
    private func preview(_ level: Int, budget: Bool = true, lpm: Int? = 50, background: Int = 30, cores: Int = 16,
                         available: Bool? = nil, sustained: Bool = false) -> CPULevelPreview {
        CPULevelPreview(rule: CPULevelRule(level: level, timeBudgetOn: budget, lowPowerAtOrBelow: lpm, backgroundAtOrBelow: background),
                        cores: cores, lowPowerAvailable: available, sustained: sustained)
    }

    @Test func thresholdsIncludeTheirOwnLevel() {
        #expect(preview(50).rule.asksForLowPowerMode); #expect(!preview(60).rule.asksForLowPowerMode)
        #expect(preview(30).rule.usesBackgroundPriority); #expect(!preview(40).rule.usesBackgroundPriority)
        #expect(preview(0, lpm: 0, background: 0).rule.asksForLowPowerMode); #expect(preview(0, lpm: 0, background: 0).rule.usesBackgroundPriority)
    }

    @Test func neverMeansNever() {
        let p = preview(0, lpm: nil, background: -1)
        #expect(!p.rule.asksForLowPowerMode && !p.rule.usesBackgroundPriority)
        #expect(p.lowPower == "Low Power Mode: never requested"); #expect(p.background == "Background priority: never used")
    }

    @Test func backgroundPriorityNeedsTheTimeBudget() {
        let p = preview(20, budget: false)
        #expect(!p.rule.pausesApps && !p.rule.usesBackgroundPriority)
        #expect(p.background == "Background priority: not used while the time budget is off")
        #expect(p.budget == "CPU: time budget is off, no app is paused")
        #expect(p.rule.asksForLowPowerMode)                 // Low Power Mode does not need it
    }

    @Test func noLimitAtOneHundred() {
        let p = preview(100)
        #expect(!p.rule.pausesApps && !p.rule.usesBackgroundPriority && !p.hasEffects); #expect(p.budget == "CPU: no limit")
        #expect(p.lowPower == "Low Power Mode: not requested (only at 50 % or lower)")
        #expect(p.background == "Background priority: not used (only at 30 % or lower)")
    }

    /// Optimize asks for Low Power Mode with the CPU slider at 100 %.
    @Test func lowPowerModeCanBeAskedForWithoutACPULimit() {
        let p = preview(100, lpm: 100)
        #expect(p.hasEffects); #expect(p.lowPower == "Low Power Mode: requested Mac-wide (at every level)")
    }

    @Test func theBudgetIsAShareOfTheCores() {
        #expect(preview(40).budget == "CPU ≈ time budget of 6.4 of 16 cores")
        #expect(preview(50, cores: 8).budget == "CPU ≈ time budget of 4.0 of 8 cores")
        #expect(preview(0).budget == "CPU: smallest time budget, busy apps still run briefly")
        #expect(preview(50, cores: 0).cores == 1)
    }

    @Test func activeAndInactiveLinesNameTheThreshold() {
        #expect(preview(40).lowPower == "Low Power Mode: requested Mac-wide (at 50 % or lower)")
        #expect(preview(70).lowPower == "Low Power Mode: not requested (only at 50 % or lower)")
        #expect(preview(30).background == "Background priority: for busy apps (at 30 % or lower)")
        #expect(preview(70).background == "Background priority: not used (only at 30 % or lower)")
    }

    @Test func aMacWithoutLowPowerModeIsNotPromisedIt() {
        #expect(preview(10, available: false).lowPower == "Low Power Mode: this Mac doesn’t offer it")
        #expect(preview(10, available: true).lowPower.contains("requested Mac-wide"))
    }

    @Test func sustainedPerformanceIgnoresTheLevel() {
        let p = preview(10, sustained: true)
        #expect(!p.hasEffects); #expect(p.budget == "CPU: level not used during Sustained performance")
    }

    @Test func theSliderIsExplainedAsAnApproximateTimeBudget() {
        let text = CPULevelPreview.budgetExplanation
        #expect(text.contains("approximate time budget") && text.contains("not a clock speed"))
        #expect(text.contains("stutter") && text.contains("sound or video"))           // audio is named too
    }

    /// The preview and the helper both build their rule from the saved settings.
    @Test func theSettingsBecomeTheRule() {
        var c = LimitConfig()
        #expect(c.cpuRule(level: 40) == CPULevelRule(level: 40, timeBudgetOn: true, lowPowerAtOrBelow: 50, backgroundAtOrBelow: 30))
        c.lowPowerModeAtOrBelow = nil; c.efficiencyCoresAtOrBelow = -1; c.dutyCycleEnabled = false
        #expect(c.cpuRule(level: 0) == CPULevelRule(level: 0, timeBudgetOn: false, lowPowerAtOrBelow: nil, backgroundAtOrBelow: -1))
    }
}

@Suite struct GPUChangeInThePreview {
    private func gpu(_ level: Int, supported: Bool = true, sustained: Bool = false) -> GPULevelPreview {
        GPULevelPreview(level: level, referenceWatts: 60, floorWatts: 1, supported: supported, sustained: sustained)
    }
    @Test func thePowerTargetIsNamedWithItsScope() {
        #expect(gpu(50).text == "GPU: power target 30 W (50 % of 60 W), for every app")
        #expect(gpu(0).watts == 1)                                  // never below the floor
    }
    @Test func fullLevelChangesNothing() {
        #expect(gpu(100).text == "GPU: no limit" && !gpu(100).hasEffects)
    }
    @Test func noPromiseWithoutTheControl() {
        #expect(!gpu(10, supported: false).hasEffects && gpu(10, supported: false).text.contains("no power limit"))
        #expect(!gpu(10, sustained: true).hasEffects)
    }
}
