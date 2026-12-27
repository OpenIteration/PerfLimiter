// PanelReading.swift: the control behind each reading of the panel. One click on the reading opens it.
import Foundation

public enum PanelReading: Hashable, Sendable {
    case meter(PanelMetric), small(PanelSensor)

    /// The page and the place on it. A reading without a control of its own opens where it is explained.
    public func place(hasFan: Bool) -> (page: String, spot: PaletteSpot?) {
        switch self {
        case .meter(.cpu), .small(.chipPower): return ("limits", .cpuLevel)
        case .meter(.gpu): return ("limits", .gpuLevel)
        case .meter(.ane): return ("monitor", .neuralEngine)
        case .meter(.memory), .small(.memory): return ("monitor", .memoryWarning)
        case .small(.temperature), .small(.fans): return hasFan ? ("limits", .fans) : ("limits", .cpuLevel)
        case .small(.macPower): return ("optimize", .optimize)
        case .small(.battery): return ("battery", nil)
        }
    }
    /// What a click opens, for the help tag and for VoiceOver.
    public func opens(hasFan: Bool, hasGPUCap: Bool) -> String {
        switch self {
        case .meter(.cpu), .small(.chipPower): return "Opens the CPU limit."
        case .meter(.gpu): return hasGPUCap ? "Opens the GPU limit." : "Opens Limits: this Mac’s GPU takes no limit."
        case .meter(.ane): return "Opens its graph. macOS offers no limit for it."
        case .meter(.memory), .small(.memory): return "Opens the memory warning."
        case .small(.temperature), .small(.fans): return hasFan ? "Opens the fan speed." : "Opens the CPU limit: this Mac has no fan."
        case .small(.macPower): return "Opens Optimize, which saves power on battery."
        case .small(.battery): return "Opens the battery page."
        }
    }
}
