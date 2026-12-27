// PowerSettings.swift: the everyday sleep and wake settings, read from `pmset -g custom` to be
// shown. PerfLimiter changes none of them here.
import Foundation

public struct PowerSettings: Equatable, Sendable {
    public struct Values: Equatable, Sendable {
        /// Minutes; 0 = never. nil = this Mac does not list it.
        public var displaySleep: Int?, systemSleep: Int?
        public var networkWake: Bool?, dimsOnBattery: Bool?
        /// 0 automatic, 1 low power, 2 high power.
        public var energyMode: Int?
        public init() {}
    }
    public var adapter: Values?
    public var battery: Values?

    public init(custom: String) {
        var source: String?
        var found: [String: Values] = [:]
        for line in custom.split(separator: "\n") {
            if !line.hasPrefix(" ") {
                source = line.hasPrefix("AC Power") ? "ac" : line.hasPrefix("Battery Power") ? "battery" : nil
                if let s = source { found[s] = Values() }
                continue
            }
            let words = line.split(separator: " ")
            guard let s = source, words.count >= 2, let number = Int(words[words.count - 1]) else { continue }
            switch words.dropLast().joined(separator: " ") {
            case "displaysleep": found[s]?.displaySleep = number
            case "sleep": found[s]?.systemSleep = number
            case "womp": found[s]?.networkWake = number != 0
            case "lessbright": found[s]?.dimsOnBattery = number != 0
            case "powermode", "lowpowermode": found[s]?.energyMode = number
            default: break
            }
        }
        adapter = found["ac"]; battery = found["battery"]
    }

    public static func minutes(_ m: Int?) -> String? { m.map { $0 == 0 ? "Never" : "After \($0) min" } }
    public static func onOff(_ v: Bool?) -> String? { v.map { $0 ? "On" : "Off" } }
    public static func energy(_ m: Int?) -> String? { m.map { $0 == 0 ? "Automatic" : $0 == 1 ? "Low Power" : $0 == 2 ? "High Power" : "Mode \($0)" } }

    public struct Row: Equatable, Sendable { public var name: String; public var value: String }
    /// One row per setting the Mac lists, each naming the power source.
    public var rows: [Row] {
        let kinds: [(String, (Values) -> String?)] = [
            ("Display sleeps", { Self.minutes($0.displaySleep) }), ("Mac sleeps", { Self.minutes($0.systemSleep) }),
            ("Wake for network access", { Self.onOff($0.networkWake) }), ("Dim the display on battery", { Self.onOff($0.dimsOnBattery) }),
            ("Energy mode", { Self.energy($0.energyMode) })]
        return kinds.compactMap { name, value in
            let parts = [("Adapter", adapter.flatMap(value)), ("Battery", battery.flatMap(value))].compactMap { source, v in v.map { "\(source): \($0)" } }
            return parts.isEmpty ? nil : Row(name: name, value: parts.joined(separator: " · "))
        }
    }
}
