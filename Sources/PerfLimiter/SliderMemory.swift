// SliderMemory.swift: the person's own sliders as they were before Optimize. Kept in the preferences,
// so that they also come back after a crash during Optimize.
import Foundation
import PerfLimiterShared

struct SliderMemory {
    static let key = "manualSlidersBeforeOptimize"
    var defaults: UserDefaults = .standard

    var saved: LimitConfig? { defaults.data(forKey: Self.key).flatMap(LimitConfig.from) }
    /// Keeps the first one: a second start must not remember Optimize's own levels.
    func remember(_ c: LimitConfig) { if defaults.data(forKey: Self.key) == nil { defaults.set(c.json(), forKey: Self.key) } }
    /// Puts the remembered positions into `config` and forgets them. False when none were kept.
    @discardableResult
    func giveBack(to config: inout LimitConfig) -> Bool {
        guard let own = saved else { return false }
        defaults.removeObject(forKey: Self.key)
        config.linked = own.linked; config.cpuLevel = own.cpuLevel; config.gpuLevel = own.gpuLevel
        config.lowPowerModeAtOrBelow = own.lowPowerModeAtOrBelow
        return true
    }
    /// Changes what will be given back. Optimize sets the live Low Power Mode threshold itself, so
    /// one chosen while it runs belongs here.
    func change(_ edit: (inout LimitConfig) -> Void) {
        guard var own = saved else { return }
        edit(&own)
        defaults.set(own.json(), forKey: Self.key)
    }
}
