// OwnWork.swift: PerfLimiter's own load and costly sampling stop when macOS says the Mac is too
// hot. Cooling is never changed here.
import Foundation

public enum OwnWork {
    /// Full GPU loads and powermetrics runs. A thermal state this build does not know counts as hot.
    public static func allowed(_ thermal: ProcessInfo.ThermalState) -> Bool {
        switch thermal {
        case .nominal, .fair: return true
        case .serious, .critical: return false
        @unknown default: return false
        }
    }
    /// The "100 %" GPU power to keep. A measurement taken while hot reads low (the GPU is slowed,
    /// or the test load was stopped), so nothing lowers the stored figure then. The helper cannot
    /// tell a measurement from a figure typed in, so that waits too, and the helper says so.
    public static func referenceWatts(requested: Double, stored: Double, thermal: ProcessInfo.ThermalState) -> Double {
        allowed(thermal) ? requested : max(requested, stored)
    }
}

/// What a GPU power measurement may be used for.
public enum GPUMeasurement {
    public static let tooHot = "This Mac is too hot for a full GPU load just now. Nothing was measured or changed; try again when it has cooled."
    /// `hot` = macOS reported serious heat at any time while the load ran.
    public static func result(peakWatts: Double, previousWatts: Double, hot: Bool) -> (referenceWatts: Double, message: String) {
        if hot {
            return (previousWatts, String(format: "The Mac became too hot while measuring, so the result would read low. Kept %.0f W.", previousWatts))
        }
        guard peakWatts.isFinite, peakWatts > 5 else {
            return (previousWatts, String(format: "Could not measure GPU power; kept %.0f W.", previousWatts))
        }
        return (peakWatts.rounded(), String(format: "Full GPU load drew %.0f W. That is now 100 %%.", peakWatts.rounded()))
    }
}
