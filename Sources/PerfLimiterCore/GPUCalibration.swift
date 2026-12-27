// GPUCalibration.swift: where the "100 % GPU power" figure came from, and when to distrust it.
import Foundation

public struct GPUCalibration: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable { case measured, typed }
    public var watts: Double
    public var date: Date
    public var source: Source
    /// The macOS version and build at the time. The GPU driver is part of macOS.
    public var system: String

    public init(watts: Double, date: Date, source: Source, system: String) {
        self.watts = watts; self.date = date; self.source = source; self.system = system
    }

    public func isStale(system now: String) -> Bool { system != now }

    /// What to show under the figure. `record` may be nil (a figure nobody measured or typed here).
    public static func note(_ record: GPUCalibration?, figure: Double, system: String, date: (Date) -> String) -> String {
        guard let r = record, abs(r.watts - figure) < 0.5 else { return "An estimate, or set elsewhere: not measured by PerfLimiter here." }
        let how = r.source == .measured ? "Measured" : "Typed in"
        let base = "\(how) on \(date(r.date)), \(r.system)."
        return r.isStale(system: system) ? base + " macOS and its GPU driver have changed since: calibrate again." : base
    }

    /// The end of a measurement. `kept` is what the helper stored, which is higher than `measured`
    /// when it refused to lower the figure on a hot Mac.
    public static func result(measured: Double?, kept: Double) -> String {
        guard let m = measured else { return "Could not measure GPU power; 100 % stays at \(Int(kept.rounded())) W." }
        if kept > m + 0.5 {
            return "The load drew \(Int(m.rounded())) W, but the Mac is too hot for that to count: 100 % stays at \(Int(kept.rounded())) W. Calibrate again when it has cooled."
        }
        return "Full GPU load drew \(Int(m.rounded())) W. That is now 100 %."
    }
}
