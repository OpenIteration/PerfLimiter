// CPULevel.swift — what one position of the CPU slider leads to. The helper decides with these
// rules and the app previews them, so the two cannot say different things.
import Foundation

public struct CPULevelRule: Equatable, Sendable {
    /// The CPU level in percent, 100 = no limit.
    public var level: Int
    /// "Pause and resume heavy apps to hold the CPU budget".
    public var timeBudgetOn: Bool
    /// Low Power Mode is asked for at this level or lower (nil = never).
    public var lowPowerAtOrBelow: Int?
    /// Busy apps get background priority at this level or lower (below 0 = never).
    public var backgroundAtOrBelow: Int
    public init(level: Int, timeBudgetOn: Bool, lowPowerAtOrBelow: Int?, backgroundAtOrBelow: Int) {
        self.level = level; self.timeBudgetOn = timeBudgetOn
        self.lowPowerAtOrBelow = lowPowerAtOrBelow; self.backgroundAtOrBelow = backgroundAtOrBelow
    }

    public var asksForLowPowerMode: Bool { lowPowerAtOrBelow.map { level <= $0 } ?? false }
    public var pausesApps: Bool { timeBudgetOn && level < 100 }
    /// Background priority is given by the pause loop, so it needs the time budget.
    public var usesBackgroundPriority: Bool { pausesApps && level <= backgroundAtOrBelow }
}

/// What one request does with the energy mode of both power sources.
public enum EnergyModeStep: Equatable, Sendable {
    case fastest, lowPower, release
    /// Nothing is written: an earlier write of the same request did not take.
    case leave

    /// Giving a mode back is never held up by a failed write: what is no longer asked for must not stay.
    public static func next(overclock: Bool, asksForLowPowerMode: Bool, earlierWriteFailed: Bool) -> EnergyModeStep {
        if !overclock && !asksForLowPowerMode { return .release }
        if earlierWriteFailed { return .leave }
        return overclock ? .fastest : .lowPower
    }
    /// For `leave`: a mode held for the other choice, High Power or Low Power, that this request no longer asks for.
    public static func isOver(held: ControlValue?, overclock: Bool) -> Bool {
        guard let held else { return false }
        return (held == .number(1)) == overclock
    }
}

/// The words for that rule. A preview of what will be asked for, never a report of what is applied.
public struct CPULevelPreview: Equatable, Sendable {
    public var rule: CPULevelRule
    /// Logical cores the time budget is a share of.
    public var cores: Int
    /// false = this Mac has no Low Power Mode; nil = not known (no helper to ask).
    public var lowPowerAvailable: Bool?
    /// Sustained performance ignores the CPU level.
    public var sustained: Bool
    public init(rule: CPULevelRule, cores: Int, lowPowerAvailable: Bool? = nil, sustained: Bool = false) {
        self.rule = rule; self.cores = max(cores, 1); self.lowPowerAvailable = lowPowerAvailable; self.sustained = sustained
    }

    /// Whether there is anything to say under the slider.
    public var hasEffects: Bool { !sustained && (rule.level < 100 || rule.asksForLowPowerMode) }

    public var budget: String {
        if sustained { return "CPU: level not used during Sustained performance" }
        if rule.level >= 100 { return "CPU: no limit" }
        if !rule.timeBudgetOn { return "CPU: time budget is off, no app is paused" }
        // Even at 0 % every slowed app keeps short slices, so "0 cores" would not be true.
        if rule.level <= 0 { return "CPU: smallest time budget, busy apps still run briefly" }
        return String(format: "CPU ≈ time budget of %.1f of %d cores", Double(rule.level) / 100 * Double(cores), cores)
    }

    public var lowPower: String {
        if lowPowerAvailable == false { return "Low Power Mode: this Mac doesn’t offer it" }
        guard let t = rule.lowPowerAtOrBelow, t >= 0 else { return "Low Power Mode: never requested" }
        let from = t >= 100 ? "at every level" : "at \(t) % or lower"
        return rule.asksForLowPowerMode ? "Low Power Mode: requested Mac-wide (\(from))"
                                        : "Low Power Mode: not requested (only \(from))"
    }

    public var background: String {
        let t = rule.backgroundAtOrBelow
        if t < 0 { return "Background priority: never used" }
        if !rule.timeBudgetOn { return "Background priority: not used while the time budget is off" }
        let from = t >= 100 ? "below 100 %" : "at \(t) % or lower"
        return rule.usesBackgroundPriority ? "Background priority: for busy apps (\(from))"
                                           : "Background priority: not used (only \(from))"
    }

    /// The same, under the row that says whether it is on. `wanted` = the level in use asks for it.
    public static func backgroundDetail(wanted: Bool, threshold: Int) -> String {
        if threshold < 0 { return "Never used." }
        return wanted ? "For busy apps: favours the efficiency cores. Not a hard rule." : "Used at CPU ≤ \(threshold) %."
    }

    public static let budgetExplanation = "The CPU level is an approximate time budget, not a clock speed and not a number of reserved cores. When apps want more than that share of all cores’ time, the busy ones are paused for part of every 100 ms, so they can stutter, and sound or video they are playing can crackle or drop out. System processes, excluded apps and commands running in a terminal window are never paused (a shell would take the pause for Ctrl-Z), so total use can be higher."
    public static let lowPowerExplanation = "Low Power Mode is macOS’s own setting and affects the whole Mac."
    public static let backgroundExplanation = "Background priority is macOS’s lowest priority. It favours the efficiency cores and can also slow an app’s disk and network traffic. It is not a hard rule."
}

/// What the GPU slider will ask for, said beside the CPU preview before and while limits are on.
/// The same sum the helper does.
public struct GPULevelPreview: Equatable, Sendable {
    public var level: Int
    public var referenceWatts: Double, floorWatts: Double
    public var supported: Bool, sustained: Bool
    public init(level: Int, referenceWatts: Double, floorWatts: Double, supported: Bool, sustained: Bool = false) {
        self.level = level; self.referenceWatts = referenceWatts; self.floorWatts = floorWatts
        self.supported = supported; self.sustained = sustained
    }
    /// The power target that will be asked for; nil = no limit.
    public var watts: Double? {
        supported && !sustained && level < 100 ? max(floorWatts, referenceWatts * Double(max(level, 0)) / 100) : nil
    }
    public var hasEffects: Bool { watts != nil }
    public var text: String {
        if !supported { return "GPU: this Mac’s driver offers no power limit" }
        if sustained { return "GPU: level not used during Sustained performance" }
        guard let watts else { return "GPU: no limit" }
        return String(format: "GPU: power target %.0f W (%d %% of %.0f W), for every app", watts, level, referenceWatts)
    }
    public static let explanation = "A power target for the whole GPU, set in the driver. It applies to every app. Experimental."
}
