// StatusWords.swift: what the app may say is being done. From what the helper read back and the
// rules it runs by, never from the position of a slider alone.
import Foundation
import PerfLimiterCore

public extension HelperStatus {
    /// The CPU pause budget is at work. It changes no stored setting, so it is never among `fields`.
    var pausesApps: Bool {
        applied && config.enabled && !config.wantsOverclock && config.cpuRule(level: config.effectiveCPU).pausesApps
    }
    private var held: [FieldStatus] { (fields ?? []).filter { $0.state == .applied } }
    /// Everything PerfLimiter is doing to the Mac, in words.
    var holds: [String] { holds(without: []) }
    /// The same, less the settings named: what a certain button does not give back.
    func holds(without fields: Set<String>) -> [String] {
        (pausesApps ? ["CPU time budget (pauses busy apps)"] : []) + held.filter { !fields.contains($0.key.field) }.map(\.title)
    }
    /// Something is really slowed or capped. A fan speed or the GPU memory size is not a limit.
    var limitsSomething: Bool { pausesApps || (applied && held.contains { $0.key.field == "gpu.cap" || $0.key.field == "power.mode" }) }
}

/// One line that says who is managing the Mac right now. Never an all-clear while a restore is
/// pending, and nothing about "now" while the helper does not answer.
public enum ManagerLine {
    public static let recordUnreadable = "The record of earlier changes cannot be read, so a setting may still be changed. Check the energy mode in System Settings → Battery (on a desktop Mac: Energy)"
    /// `userHeld` are the settings the app itself holds (the display). `optimizeBand` is nil while
    /// Optimize is off; `optimizePause` says what a paused Optimize waits for.
    public static func text(status: HelperStatus?, reachable: Bool, overclockOn: Bool, userHeld: [String] = [], userPending: [String] = [],
                            helperInstalled: Bool = false, asking: Bool = false, optimizeBand: String? = nil, optimizePause: String? = nil) -> String {
        func waiting(_ names: [String]) -> String { "Restore pending — " + names.joined(separator: ", ") }
        guard let st = status else {
            // What the app could not give back is known without the helper.
            if !userPending.isEmpty { return waiting(userPending) }
            // A helper that is installed and has not said a word is not an all-clear.
            if helperInstalled { return asking ? "Asking the helper what is applied" : "The helper is not answering — what is applied now is not known" }
            return "Managed by macOS"
        }
        if !reachable { return "The helper is not answering — what is applied now is not known" }
        let pending = st.restorePending.map(\.title) + userPending
        if !pending.isEmpty { return waiting(pending) }
        if st.recordUnreadable == true { return recordUnreadable }
        let holds = st.holds + userHeld, list = holds.joined(separator: ", ")
        if let band = optimizeBand {
            if let p = optimizePause { return "Optimize — \(p.lowercased())" }
            return "Optimize · \(band)" + (holds.isEmpty ? " — nothing changed" : " — " + list)
        }
        if overclockOn { return "Sustained performance is on" + (holds.isEmpty ? "" : " — PerfLimiter holds: " + list) }
        if st.applied { return holds.isEmpty ? "PerfLimiter is on — nothing changed yet" : "PerfLimiter manages: " + list }
        // Limits off, fans held by themselves.
        if !holds.isEmpty { return "PerfLimiter holds: " + list + " — CPU and GPU are managed by macOS" }
        return "Managed by macOS"
    }
}

/// The words under the GPU slider.
public enum GPUWords {
    /// `readBackW` is the cap the helper reports as held (nil = none, or not known).
    public static func subtitle(config c: LimitConfig, hasCap: Bool, readBackW: Double?) -> String {
        if !hasCap { return "GPU: no power cap on this Mac" }
        if c.wantsOverclock { return "GPU: level not used during Sustained performance" }
        if c.effectiveGPU >= 100 { return "GPU: no limit" }
        let watts = { (w: Double) in w >= 10 ? String(format: "%.0f W", w) : String(format: "%.1f W", w) }
        let asked = max(c.gpuFloorWatts, c.gpuReferenceWatts * Double(c.effectiveGPU) / 100)
        if !c.enabled { return "GPU will be capped at \(watts(asked))" }
        guard let held = readBackW else { return "GPU cap of \(watts(asked)) asked for" }
        return "GPU capped at \(watts(held))"
    }
}

/// What switching "Limit performance" on would ask for, listed before it is done the first time.
public enum ActivationPreview {
    public static func changes(config c: LimitConfig, preview: CPULevelPreview, hasGPUCap: Bool) -> [String] {
        var out: [String] = []
        if hasGPUCap, c.effectiveGPU < 100 {
            var on = c; on.enabled = false
            out.append(GPUWords.subtitle(config: on, hasCap: true, readBackW: nil).replacingOccurrences(of: "GPU will be capped at", with: "GPU power capped at") + ", for every app.")
        }
        out.append(preview.lowPower + ".")
        if preview.rule.pausesApps { out.append(preview.budget + ": busy apps are paused for part of every 100 ms.") }
        if preview.rule.usesBackgroundPriority { out.append(preview.background + ".") }
        let changesNothing = !preview.rule.pausesApps && !preview.rule.asksForLowPowerMode && !(hasGPUCap && c.effectiveGPU < 100)
        if changesNothing { return ["At these levels nothing is slowed: no cap, no Low Power Mode, no pausing."] }
        return out
    }
}

public extension HelperStatus {
    /// Why one limit at `level` is not shown to be in force; nil when the helper's answer shows that it
    /// is. A comparison must not credit a limit that was never applied.
    func limitMissing(gpu: Bool, level: Int) -> String? {
        let name = "\(gpu ? "GPU" : "CPU") limit \(level) %"
        let asked = gpu ? config.effectiveGPU : config.effectiveCPU
        guard applied, config.enabled, asked == level else { return "The \(name) was not in force: the helper did not confirm it." }
        if gpu {
            let watts = max(config.gpuFloorWatts, config.gpuReferenceWatts * Double(level) / 100)
            guard let held = gpuCapW, abs(held - watts) < 1 else { return "The \(name) was not in force: no such GPU power limit was read back." }
        } else {
            let rule = config.cpuRule(level: level)
            guard rule.pausesApps || (rule.asksForLowPowerMode && lowPowerMode) else { return "The \(name) was not in force: nothing was holding the CPU back." }
        }
        return nil
    }
}

/// The note in History when "Limit performance" is switched off. It is written before the helper
/// has answered, so it says what goes back, not that it is back, and it names all that stays on.
public enum OffWords {
    /// What the helper answered after limits were switched off: whether they are on, or nothing at all.
    public static func answer(stillOn: Bool?) -> String {
        switch stillOn {
        case false?: return "Limits are switched off."
        case true?: return "The limits are still on."
        case nil: return "The helper did not answer, so the limits may still be on."
        }
    }
    public static func note(fans: Bool, gpuMemory: Bool, appBudgets: Int, extraBrightness: Bool = false, keepAwake: Bool = false) -> String {
        var stays: [String] = []
        if fans { stays.append("custom fans") }
        if gpuMemory { stays.append("custom GPU memory") }
        if appBudgets > 0 { stays.append("\(appBudgets) app budget\(appBudgets == 1 ? "" : "s")") }
        if extraBrightness { stays.append("Extra brightness") }
        if keepAwake { stays.append("Keep awake") }
        return note(stays: stays)
    }
    /// `stays` as StopPreview lists it, so that the note and the preview cannot differ.
    public static func note(stays: [String]) -> String {
        "Limits switched off: CPU, GPU, energy mode and the brightness ceiling go back to macOS."
            + (stays.isEmpty ? "" : " Still active: \(stays.joined(separator: ", ")).")
    }
}
