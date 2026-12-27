// The list shown before "Limit performance" is used for the first time.
import Testing
import Foundation
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

@Suite struct FirstSwitchOn {
    @Test func askedUntilAccepted() {
        let name = "pl-test-activation-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(FirstActivation(defaults: defaults).needed)
        FirstActivation(defaults: defaults).accept()
        #expect(!FirstActivation(defaults: defaults).needed)
    }
    private func changes(cpu: Int, gpu: Int, cap: Bool = true) -> [String] {
        var c = LimitConfig(); c.linked = false; c.cpuLevel = cpu; c.gpuLevel = gpu
        let preview = CPULevelPreview(rule: c.cpuRule(level: c.effectiveCPU), cores: 10)
        return ActivationPreview.changes(config: c, preview: preview, hasGPUCap: cap)
    }
    @Test func theListNamesTheGPUCapAndTheEnergyMode() {
        let list = changes(cpu: 30, gpu: 50)
        #expect(list.first?.hasPrefix("GPU power capped at") == true)
        #expect(list.contains { $0.hasPrefix("Low Power Mode:") })
        #expect(list.contains { $0.contains("paused for part of every 100 ms") })
        #expect(!changes(cpu: 30, gpu: 50, cap: false).contains { $0.hasPrefix("GPU") })
    }
    @Test func atFullLevelsItSaysThatNothingIsSlowed() {
        var c = LimitConfig(); c.lowPowerModeAtOrBelow = nil; c.linked = false; c.cpuLevel = 100; c.gpuLevel = 100
        let preview = CPULevelPreview(rule: c.cpuRule(level: 100), cores: 10)
        #expect(ActivationPreview.changes(config: c, preview: preview, hasGPUCap: true) == ["At these levels nothing is slowed: no cap, no Low Power Mode, no pausing."])
    }
}
