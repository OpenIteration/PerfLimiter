// CtlWords.swift: what `plctl` prints for the first line of its status and for each line of `watch`.
// Here and not in plctl, so that the tests can read it.
import Foundation
import PerfLimiterCore

public enum CtlWords {
    /// "OFF — macOS manages" only when nothing is held and nothing waits to be given back.
    public static func limits(_ s: HelperStatus) -> String {
        let c = s.config
        if s.applied { return "ON" }
        if c.wantsOverclock { return "OFF — Sustained performance is on" }
        var held: [String] = []
        if c.wantsFixedFans { held.append("fans") }
        if let mb = c.gpuMemoryMB { held.append("GPU memory \(mb / 1024) GB") }
        if !held.isEmpty { return "OFF — held: " + held.joined(separator: ", ") }
        let pending: [String] = s.restorePending.map(\.title)
        if !pending.isEmpty { return "OFF — restore pending: " + pending.joined(separator: ", ") }
        if s.recordUnreadable == true { return "OFF — a setting may still be changed" }
        return "OFF — macOS manages"
    }

    public static let watchHeader = "  time   CPU%  cores  CPU W   GPU%  GPU W  cap W  ANE W  P-MHz  GPU-MHz  SoC°C  chipW   sysW"

    /// One line of `plctl watch`. "-" is a figure this Mac did not give, which is not 0; "~" stands before
    /// an estimate. Only the helper knows its own GPU cap, so without it the cap is "?", not "none".
    public static func watchLine(_ s: TelemetrySample, seconds: Double, fromHelper: Bool) -> String {
        func number(_ v: Double, _ digits: Int = 1) -> String { String(format: "%.\(digits)f", v) }
        func read(_ v: Double) -> String { v > 0 ? number(v) : "-" }
        let cpuQuality: ReadingQuality = s.quality(of: .cpu)
        var cpu = "-"
        if cpuQuality != .unavailable { cpu = (cpuQuality == .estimated ? "~" : "") + number(s.cpuPowerW) }
        let gpu: String = s.quality(of: .gpu) == .unavailable ? "-" : number(s.gpuPowerW)
        let ane: String = s.quality(of: .ane) == .unavailable ? "-" : number(s.anePowerW, 2)
        var cap = "?"
        if fromHelper { cap = s.gpuCapW.map { number($0) } ?? "none" }
        let cores: Double = s.cpuUsage * Double(s.totalCores)
        let columns: [(text: String, width: Int)] = [
            (number(s.cpuUsage * 100), 5), (number(cores), 5), (cpu, 5), (number(s.gpuUsage * 100), 5), (gpu, 5), (cap, 5),
            (ane, 5), (number(s.pClusterMHz, 0), 5), (number(s.gpuMHz, 0), 7), (read(s.socTempC), 5), (read(s.socPowerW), 5), (read(s.systemPowerW), 5),
        ]
        var line: String = right(number(seconds, 0), 5) + "s"
        for c in columns { line += "  " + right(c.text, c.width) }
        return line
    }

    private static func right(_ text: String, _ width: Int) -> String {
        String(repeating: " ", count: max(0, width - text.count)) + text
    }
}
