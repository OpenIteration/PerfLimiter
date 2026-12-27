// BoostRule.swift — how far Extra brightness may go, and when it has to end by itself.
import Foundation

/// The rule by itself, so it can be tested without a screen.
public enum BoostRule {
    public static let most = 1.6                       // about 500 → 800 nits on a MacBook Pro
    public static func factor(headroom: Double) -> Double { headroom.isFinite ? min(max(headroom, 1), most) : 1 }
    /// The normal brightness goes back to where it was only if it still stands at the maximum
    /// PerfLimiter set. Any other value was chosen since then, by the person or by macOS, and stays.
    public static func restoresBrightness(original: Double, now: Double) -> Bool { original < 99 && now >= 98.5 }
    /// Extra brightness starts only with the normal brightness at maximum: the colour table is
    /// meant for a full backlight. nil = it may start; otherwise why it does not.
    public static func startRefusal(atMaximum: Bool) -> String? {
        atMaximum ? nil : "the normal brightness could not be set to maximum"
    }
    /// The brightness counts as maximum from here (in percent).
    public static func isMaximum(_ percent: Double) -> Bool { percent >= 99 }
    /// Why the boost has to end by itself, or nil.
    public static func stopReason(thermal: ProcessInfo.ThermalState, onAC: Bool, batteryPercent: Double?) -> String? {
        if thermal == .serious || thermal == .critical { return "macOS reports that the Mac is too hot" }
        if !onAC, let p = batteryPercent, p <= 20 { return "the battery is at 20 % or less" }
        return nil
    }
    /// Dimming and Extra brightness pull the same screen in opposite directions, so only one of them runs.
    public static func dimmingReason(limitsOn: Bool, ceilingOn: Bool, optimizeOn: Bool, optimizeDims: Bool) -> String? {
        guard limitsOn else { return nil }
        if optimizeOn { return optimizeDims ? "Optimize is dimming the display" : nil }
        return ceilingOn ? "“Dim the built-in display” is on in Settings" : nil
    }
    /// The app has just taken over what the helper says: must the display follow? Always while
    /// limits are off, and whenever on or off is news, including the first look after launch.
    public static func displayMustFollow(firstLook: Bool, wasOn: Bool, isOn: Bool) -> Bool { firstLook || !isOn || wasOn != isOn }
    /// What macOS reports for this screen, in words.
    public static func headroomText(display: String, potential: Double, now: Double) -> String {
        guard potential.isFinite, now.isFinite, potential > 1 else { return "\(display): macOS reports no extra brightness for this screen." }
        return String(format: "%@: macOS reports room for up to %.1f times the normal signal, %.1f times right now. PerfLimiter uses at most %.1f times, and less when macOS gives less.", display, potential, max(now, 1), most)
    }
}

/// What "Sustained performance" would do to the energy mode, said before it starts.
public enum EnergyModeText {
    /// - lowNow: Low Power Mode is on at this moment. - lowAnywhere: it is set for at least one power source.
    public static func before(highPower: Bool, lowNow: Bool, lowAnywhere: Bool, onAC: Bool) -> String {
        let other = onAC ? "the battery" : "the power adapter"
        let low = lowNow ? "Low Power Mode is on now and is switched off while this runs."
            : lowAnywhere ? "Low Power Mode is set for \(other). That is switched off too while this runs, and comes back afterwards." : nil
        if highPower { return "macOS changes to High Power Mode." + (low.map { " " + $0 } ?? "") }
        return "This Mac has no High Power Mode. " + (low ?? "Low Power Mode is already off, so the energy mode stays as it is.")
    }
}
