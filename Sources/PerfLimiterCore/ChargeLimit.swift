// ChargeLimit.swift: the highest charge, set through something the person already has. PerfLimiter writes nothing to the hardware and
// its helper has no part in it.
//
// Two ways. `batt`, a free tool the person installed: its own service sets the limit and says which values this Mac takes. Without it,
// Apple's "Set Battery Charge Limit" action in five shortcuts the person made. Apple offers 80 to 100 % only, so below 80 % needs batt.
import Foundation

/// The part of `batt status --json` that matters here. Anything missing or strange makes it nil, never a guess.
public struct BattStatus: Equatable, Sendable {
    public var limit: Int                 // 100 = no limit
    public var charge: Int?
    public var pending: Bool
    public var canLimit: Bool
    public var offered: [Int]
    public var calibrating: Bool
    /// Charging to 100 % once now; the limit applies again after that.
    public var once: Bool

    public init?(json: Data) {
        struct Raw: Decodable {
            struct Charging: Decodable { var chargeLimitPending: Bool?, chargingToFullOverride: Bool? }
            struct Battery: Decodable { var currentChargePercent: Int? }
            struct Configuration: Decodable { var enabled: Bool?, upperLimitPercent: Int, chargeOnceTargetPercent: Int? }
            struct Calibration: Decodable { var phase: String? }
            struct Compatibility: Decodable { var chargingControl: Bool?, supportedLimits: [Int]? }
            var charging: Charging?, battery: Battery?, configuration: Configuration, calibration: Calibration?, compatibility: Compatibility?
        }
        guard let r = try? JSONDecoder().decode(Raw.self, from: json), (1...100).contains(r.configuration.upperLimitPercent) else { return nil }
        limit = r.configuration.enabled == false ? 100 : r.configuration.upperLimitPercent
        charge = r.battery?.currentChargePercent.flatMap { (0...100).contains($0) ? $0 : nil }
        pending = r.charging?.chargeLimitPending ?? false
        once = r.configuration.chargeOnceTargetPercent != nil || r.charging?.chargingToFullOverride == true
        canLimit = r.compatibility?.chargingControl ?? false
        offered = Set(r.compatibility?.supportedLimits ?? []).filter { (1...100).contains($0) }.sorted()
        calibrating = !["", "idle"].contains((r.calibration?.phase ?? "").lowercased())
    }
}

public enum ChargeLimitRoute: Equatable, Sendable {
    /// The values batt says this Mac takes.
    case batt([Int])
    /// Apple's action, one shortcut per value. Those that are there.
    case shortcuts(made: [Int])
}

public enum ChargeLimitPlan {
    public static let lowest = 20, highest = 100
    public static let apple = [80, 85, 90, 95, 100]
    public static let battPlaces = ["/opt/homebrew/bin/batt", "/usr/local/bin/batt"]
    public static let shortcuts = "/usr/bin/shortcuts"
    public static let battURL = "https://github.com/charlie0129/batt"

    /// For the Terminal, by the person's own hand: PerfLimiter installs nothing.
    public static let battInstall = "brew install batt && sudo brew services start batt"

    /// Every percent from 20 to 100, and of those only what the tool reports for this Mac.
    public static func steps(offered: [Int]) -> [Int] { (lowest...highest).filter(Set(offered).contains) }
    public static func choices(_ r: ChargeLimitRoute) -> [Int] {
        switch r { case .batt(let v): return v; case .shortcuts: return apple }
    }
    public static func nearest(_ v: Double, in all: [Int]) -> Int? { v.isFinite ? all.min { (abs(Double($0) - v), $1) < (abs(Double($1) - v), $0) } : nil }

    public static func shortcutName(_ percent: Int) -> String { "PerfLimiter Charge \(percent)" }
    /// Only whole names out of `shortcuts list`.
    public static func made(list: String) -> [Int] {
        let names = Set(list.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) })
        return apple.filter { names.contains(shortcutName($0)) }
    }
    /// The one command for one choice, as separate words; nil for anything that is not offered.
    public static func command(_ percent: Int, _ route: ChargeLimitRoute, batt: String?) -> (tool: String, words: [String])? {
        guard choices(route).contains(percent), (lowest...highest).contains(percent) else { return nil }
        switch route {
        case .batt: return batt.map { ($0, ["limit", String(percent)]) }
        case .shortcuts(let made): return made.contains(percent) ? (shortcuts, ["run", shortcutName(percent)]) : nil
        }
    }
    /// Where charging stops at once: the highest limit this Mac takes that is not above the charge. nil under 20 %, and when the limit in force holds it already.
    public static func stop(_ s: BattStatus) -> Int? {
        guard s.canLimit, !s.once, let c = s.charge, let v = s.offered.last(where: { $0 <= c }), v >= lowest, v < s.limit else { return nil }
        return v
    }
    /// batt's command for one of the exact values it offers.
    public static func exact(_ percent: Int, _ s: BattStatus, batt: String?) -> (tool: String, words: [String])? {
        guard s.canLimit, s.offered.contains(percent), (lowest...highest).contains(percent) else { return nil }
        return batt.map { ($0, ["limit", String(percent)]) }
    }
    /// What a tool said, short enough to show: its last line with text, without control characters.
    public static func said(_ out: String) -> String {
        let line = out.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty } ?? ""
        let plain = String(String.UnicodeScalarView(line.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        return plain.count > 180 ? plain.prefix(180) + "…" : plain
    }
    public static func refusedPermission(_ out: String) -> Bool {
        let t = out.lowercased()
        return ["permission denied", "not permitted", "not allowed", "not authorized", "forbidden", "must be root", "run as root", "403"].contains { t.contains($0) }
    }
    /// What a choice means, before it is set.
    public static func meaning(_ percent: Int, charge: Double?) -> String {
        if percent >= 100 { return "100 % takes the limit off: the battery charges fully." }
        if let c = charge, c > Double(percent) + 0.5 { return "The battery is above this now. On the power adapter macOS may use it down to \(percent) % before it holds there." }
        return percent < 50 ? "Charging is asked to stop at \(percent) %. That leaves little time away from the adapter." : "Charging is asked to stop at \(percent) %."
    }
    public static let keeps = "macOS keeps the limit after PerfLimiter quits. It may still charge to 100 % now and then to keep its battery reading right."
}
