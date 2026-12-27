// The person's own sliders across Optimize, and what "Not now" for a helper update is said to.
import Testing
import Foundation
import PerfLimiterShared
@testable import PerfLimiter

@Suite struct OwnSlidersAcrossOptimize {
    private func memory() -> (SliderMemory, () -> Void) {
        let name = "perflimiter.tests.sliders." + UUID().uuidString
        return (SliderMemory(defaults: UserDefaults(suiteName: name)!), { UserDefaults.standard.removePersistentDomain(forName: name) })
    }
    private var own: LimitConfig {
        var c = LimitConfig(); c.linked = false; c.cpuLevel = 70; c.gpuLevel = 90; c.lowPowerModeAtOrBelow = 30; return c
    }

    @Test func takingOverGivesBackEveryOwnSliderNotOptimizesValues() {
        let (m, done) = memory(); defer { done() }
        m.remember(own)
        var live = LimitConfig(); live.linked = true; live.cpuLevel = 100; live.gpuLevel = 40; live.lowPowerModeAtOrBelow = nil
        m.remember(live)                                          // a second start keeps the first
        #expect(m.giveBack(to: &live))
        #expect(!live.linked && live.cpuLevel == 70 && live.gpuLevel == 90 && live.lowPowerModeAtOrBelow == 30)
        #expect(m.saved == nil && !m.giveBack(to: &live))
    }
    @Test func aThresholdChosenWhileOptimizeRunsIsWhatComesBack() {
        let (m, done) = memory(); defer { done() }
        m.remember(own)
        m.change { $0.lowPowerModeAtOrBelow = 50 }
        var live = LimitConfig(); m.giveBack(to: &live)
        #expect(live.lowPowerModeAtOrBelow == 50 && live.cpuLevel == 70)
        m.change { $0.cpuLevel = 10 }                             // nothing kept, nothing made up
        #expect(m.saved == nil)
    }
}

@Suite struct HelperUpdatePutOff {
    @Test func anotherBuildOfTheSameVersionIsAskedAbout() {
        let a = HelperInstaller.updateMark(version: "2.5.0", helper: Data("one".utf8))
        #expect(a == HelperInstaller.updateMark(version: "2.5.0", helper: Data("one".utf8)))
        #expect(a != HelperInstaller.updateMark(version: "2.5.0", helper: Data("two".utf8)))
        #expect(HelperInstaller.updateMark(version: "2.5.0", helper: nil) == "2.5.0")
    }
}
