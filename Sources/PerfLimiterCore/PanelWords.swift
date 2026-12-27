// PanelWords.swift: the short lines of the menu-bar window.
import Foundation

public enum PanelWords {
    /// "On the power adapter", "On battery, 62 %". `batteryFraction` is below 0 without a battery.
    public static func powerSource(onAC: Bool, batteryFraction: Double) -> String {
        guard batteryFraction >= 0 else { return "On mains power" }
        let percent = "\(Int((batteryFraction * 100).rounded())) %"
        return onAC ? "On the power adapter, battery \(percent)" : "On battery, \(percent)"
    }
    /// How long a budget still runs. A budget whose time is up is never said to be running.
    public static func timeLeft(_ seconds: Double?) -> String {
        guard let s = seconds else { return "until the app quits" }
        if s <= 0 { return "time is up, ending" }
        if s < 60 { return "under a minute left" }
        let minutes = Int((s / 60).rounded(.up))
        return minutes < 60 ? "\(minutes) min left" : "\(minutes / 60) h \(minutes % 60) min left"
    }
    /// The levels asked for, in a few words. A level of 100 % limits nothing and is left out. `gpu` is nil without a power cap.
    public static func levels(cpu: Int, gpu: Int?) -> String {
        if cpu >= 100, gpu ?? 100 >= 100 { return gpu == nil ? "Limits on, at 100 %" : "Limits on, both at 100 %" }
        let gpu = gpu ?? 100
        if cpu == gpu { return "CPU and GPU \(cpu) %" }
        return [cpu < 100 ? "CPU \(cpu) %" : nil, gpu < 100 ? "GPU \(gpu) %" : nil].compactMap { $0 }.joined(separator: " · ")
    }
    /// Optimize: its level or why it waits, and a percentage only where it set one. `level` is nil before its first decision.
    public static func optimize(level: String?, pause: String?, cpu: Int, gpu: Int?) -> String {
        if let pause { return "Optimize: " + pause.prefix(1).lowercased() + pause.dropFirst() }
        guard let level else { return "Optimize is starting" }
        return "Optimize is on: " + level.capitalized + (cpu < 100 || gpu ?? 100 < 100 ? ", " + levels(cpu: cpu, gpu: gpu) : "")
    }
    /// What the helper really holds; `held` is nil while it does not answer. A level asked for is never said to be in force by itself.
    public static func inForce(_ held: [String]?, sending: Bool) -> String {
        guard let held else { return "The helper does not answer, so it is not known whether this is in force." }
        if held.isEmpty { return sending ? "Asking the helper for it…" : "Nothing is slowed down at the moment." }
        return "In force: \(held.joined(separator: ", "))."
    }
}

extension AppRuleStatus {
    /// Whether the budget may be shown as in force.
    public var showsAsActive: Bool { state.isLive && (secondsLeft.map { $0 > 0 } ?? true) }
}
