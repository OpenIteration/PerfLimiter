// MachineReading.swift: which part of the computer a reading belongs to, and what the recorded past knows about a part.
//
// The panel, the Now page, the picture of the Mac and Replay all ask here, so that one reading always leads to one part
// and one part always to the same lane. Words and numbers only: nothing in it can set anything.
import Foundation

/// A reading somebody can follow into the picture of the Mac.
public enum MachineReading: String, CaseIterable, Sendable {
    case cpuUse, cpuPower, gpuUse, gpuPower, neural, memory, temperature, chipPower, macPower, fans, battery

    public init(_ r: PanelReading) {
        switch r {
        case .meter(.cpu): self = .cpuUse
        case .meter(.gpu): self = .gpuUse
        case .meter(.ane): self = .neural
        case .meter(.memory), .small(.memory): self = .memory
        case .small(.temperature): self = .temperature
        case .small(.chipPower): self = .chipPower
        case .small(.macPower): self = .macPower
        case .small(.fans): self = .fans
        case .small(.battery): self = .battery
        }
    }
    /// Every fan is a part of its own; which one is meant is decided by whoever knows their speeds.
    public var part: MachinePart {
        switch self {
        case .cpuUse, .cpuPower: return .cpu
        case .gpuUse, .gpuPower: return .gpu
        case .neural: return .neural
        case .memory: return .memory
        case .temperature: return .sensor
        case .chipPower, .macPower: return .power
        case .fans: return .fan(0)
        case .battery: return .battery
        }
    }
    /// What the reading is called where it stands beside the part.
    public var title: String {
        switch self {
        case .cpuUse: return "CPU"
        case .cpuPower: return "CPU power"
        case .gpuUse: return "GPU"
        case .gpuPower: return "GPU power"
        case .neural: return "Neural Engine"
        case .memory: return "Memory"
        case .temperature: return "Chip temperature"
        case .chipPower: return "Chip power"
        case .macPower: return "Whole Mac power"
        case .fans: return "Fan"
        case .battery: return "Battery"
        }
    }
}

/// What the history can say about a part at one instant, and what it cannot.
public enum MachinePast {
    public struct Line: Equatable, Sendable {
        public var name: String, value: String
        /// The minute it sums up, how far away it was read, or why there is nothing.
        public var note: String
        /// False: nothing was read then. `value` says so in words.
        public var read: Bool
    }
    public static let nothing = "Not recorded"
    /// For what the history knows nothing about.
    public static let none = [Line(name: "Reading", value: nothing, note: "", read: false)]

    /// `fans`: how many this Mac has. The history keeps one speed, that of the fastest.
    public static func metrics(_ p: MachinePart, fans: Int = 1) -> [(name: String, metric: HistoryMetric)] {
        switch p {
        case .cpu: return [("Busy", .cpuUsage), ("Power", .cpuPower), ("Level asked for", .cpuAsked)]
        case .gpu: return [("Busy", .gpuUsage), ("Power", .gpuPower), ("Level asked for", .gpuAsked), ("Power target held", .gpuCap)]
        case .memory: return [("In use", .memoryUsed), ("Pressure", .memoryPressure)]
        case .sensor: return [("Average in the chip", .temperature)]
        case .fan: return [(fans > 1 ? "Fastest of the \(fans) fans" : "Turning", .fanSpeed)]
        case .battery: return [("Charge", .batteryCharge)]
        case .power: return [("Whole Mac", .systemPower)]
        case .neural, .media, .display: return []
        }
    }
    /// What the card shows Live and the history does not keep.
    public static func unheld(_ p: MachinePart, fans: Int = 1) -> String {
        switch p {
        case .cpu, .gpu: return "The history keeps no clock speed."
        case .memory: return "The history keeps neither swap nor the graphics’ share."
        case .sensor: return "The history keeps the average, not the warmest sensor."
        case .fan: return "The history keeps no requested speed" + (fans > 1 ? ", and not which fan was the fastest." : ".")
        case .battery: return "The history keeps no flow, voltage or health."
        case .power: return "The history keeps neither the chip’s share nor the adapter’s rating."
        case .neural, .media, .display: return "The history keeps nothing about this part."
        }
    }
    public static func lines(_ p: MachinePart, at m: ReplayMoment, fans: Int = 1) -> [Line] {
        let all = metrics(p, fans: fans).map { name, metric in
            m.readings[metric].map { Line(name: name, value: ReplayWords.value($0, metric), note: ReplayWords.note($0, metric), read: true) }
                // A limit is written down only while there is one. Where nothing at all was read, that says nothing either.
                ?? (ReplayChange.limits.contains(metric) && !m.readings.isEmpty ? Line(name: name, value: "No limit recorded", note: "", read: false)
                    : m.nearest[metric].map { Line(name: name, value: "Not read then", note: "nearest reading " + (ReplayWords.away($0).isEmpty ? "right beside it" : ReplayWords.away($0)), read: false) }
                    ?? Line(name: name, value: nothing, note: "", read: false))
        }
        return all.isEmpty ? none : all
    }

    /// The lane of Replay a part has, by its title; nil: nothing of it is recorded.
    public static func lane(_ p: MachinePart) -> String? {
        switch p {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "Memory"
        case .sensor: return "Temperature"
        case .fan: return "Fans"
        case .battery: return "Battery"
        case .power: return "Power"
        case .neural, .media, .display: return nil
        }
    }
}
