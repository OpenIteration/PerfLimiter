// PowerAlerts.swift — optional notes about the battery: low, unplugged, falling while plugged in,
// charging paused. Each is said once per occasion, all are off until chosen, and none changes
// anything on the Mac. The charge reminder (ChargeReminder.swift) is the matching "high" note.
import Foundation

public struct PowerAlertConfig: Equatable, Sendable, Codable {
    public var low = false, lowAt = 20.0
    public var unplugged = false
    public var fallingOnAdapter = false
    public var chargingPaused = false
    public init() {}
    public var anyOn: Bool { low || unplugged || fallingOnAdapter || chargingPaused }
}

public enum PowerAlert: String, CaseIterable, Sendable { case low, unplugged, fallingOnAdapter, chargingPaused }

public struct PowerAlertState: Equatable, Sendable {
    var last: TimeInterval?, wasOnAC: Bool?
    var lowSaid = false, fallingSaid = false, pausedSaid = false
    var highest: Double?, pausedSince: TimeInterval?
    public init() {}
}

public enum PowerAlerts {
    /// The low note comes again only after the charge has been this far above the level.
    public static let lowRearm = 5.0
    /// Points lost on the adapter before it is mentioned.
    public static let fallingPoints = 5.0
    /// How long charging has to stand still before it is mentioned.
    public static let pausedSeconds: TimeInterval = 600
    /// Above this, not charging simply means the battery is full enough.
    public static let pausedBelow = 95.0
    /// A longer silence than this (sleep) starts the timing again.
    public static let gapSeconds: TimeInterval = 120

    public static func evaluate(percent: Double?, onAC: Bool, isCharging: Bool, fullyCharged: Bool, time: TimeInterval,
                                config: PowerAlertConfig, state: inout PowerAlertState) -> [(alert: PowerAlert, text: String)] {
        if let l = state.last, time - l > gapSeconds || time < l { state.pausedSince = nil }
        state.last = time
        var out: [(PowerAlert, String)] = []
        let wasOnAC = state.wasOnAC
        state.wasOnAC = onAC
        if wasOnAC != onAC { state.highest = nil; state.pausedSince = nil; state.fallingSaid = false; state.pausedSaid = false }
        let now = percent.map { Int($0.rounded()) }

        if wasOnAC == true, !onAC, config.unplugged {
            out.append((.unplugged, "The power adapter was disconnected" + (now.map { " at \($0) %." } ?? ".")))
        }
        guard let p = percent, let n = now else { return out }

        if p >= config.lowAt + lowRearm || onAC { state.lowSaid = false }
        if config.low, !onAC, p <= config.lowAt, !state.lowSaid {
            state.lowSaid = true
            out.append((.low, "The battery is at \(n) %."))
        }
        guard onAC else { return out }

        if isCharging { state.highest = p } else { state.highest = max(state.highest ?? p, p) }
        if config.fallingOnAdapter, !isCharging, !state.fallingSaid, let top = state.highest, top - p >= fallingPoints {
            state.fallingSaid = true
            out.append((.fallingOnAdapter, "On the power adapter, the battery went from \(Int(top.rounded())) % to \(n) %. The Mac may be using more than the adapter gives, or macOS is holding the charge lower."))
        }
        if !isCharging, !fullyCharged, p < pausedBelow {
            if state.pausedSince == nil { state.pausedSince = time }
        } else { state.pausedSince = nil }
        if config.chargingPaused, !state.pausedSaid, let since = state.pausedSince, time - since >= pausedSeconds {
            state.pausedSaid = true
            out.append((.chargingPaused, "Plugged in and not charging at \(n) %. macOS does this for Optimised Battery Charging, a charge limit or heat; System Settings → Battery says which applies."))
        }
        return out
    }
}

/// What to do before leaving the desk. Guidance only: how long a charge lasts depends on the use,
/// so no time and no percentage is promised.
public enum TravelGuide {
    public static func steps(percent: Double?, onAC: Bool, lowPowerModeOn: Bool) -> [String] {
        var out: [String] = []
        if let p = percent {
            let n = Int(p.rounded())
            if p >= 99 { out.append("The battery is full (\(n) %).") }
            else if onAC { out.append("The battery is at \(n) %. Leave it plugged in; if macOS is holding it at a limit, choose \u{201C}Charge to Full Now\u{201D} from the battery menu.") }
            else { out.append("The battery is at \(n) %. Plug in before you leave.") }
        } else { out.append("The battery level could not be read. Check it in the menu bar.") }
        out.append("Take the power adapter and its cable.")
        if !lowPowerModeOn { out.append("To make a charge last longer, Low Power Mode is in System Settings → Battery.") }
        out.append("A dimmer screen and fewer busy apps also use less.")
        return out
    }
}
