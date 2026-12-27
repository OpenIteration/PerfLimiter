// HardwarePast.swift: the parts of the Mac with what was read at one instant of the past, in place of what they do now.
// It takes plain values and gives plain values. No part of the past has a way to a control: `way` and `graph` are empty.
import Foundation
import PerfLimiterCore

extension HardwareFacts {
    /// What the history can be asked about. A second graphics device or a power supply for the desk is not in it.
    static func kept(_ i: ExplorerItem) -> MachinePart? { i.part == .power && i.id != "power" ? nil : i.part }

    static func past(_ items: [ExplorerItem], at moment: ReplayMoment, fans: Int) -> [ExplorerItem] {
        items.map { live in
            var i = live
            let part = kept(live), lines = part.map { MachinePast.lines($0, at: moment, fans: fans) } ?? MachinePast.none
            i.facts = lines.map { HardwareFact(name: $0.name, value: $0.value, quality: nil, note: $0.note) }
            // One speed is kept for all fans. Beside a single fan it must not pass for that fan's own.
            if case .fan = part, fans > 1, lines[0].read { i.brief = "fastest of \(fans): " + lines[0].value }
            i.source = "PerfLimiter’s own history on this Mac"; i.updated = nil
            i.note = part.map { MachinePast.unheld($0, fans: fans) } ?? "The history keeps nothing about this device."
            i.way = nil; i.graph = nil
            return i
        }
    }

    /// The part a reading belongs to, among those this Mac has. Of several fans the one that turns fastest, which is the one the panel shows.
    static func item(for r: MachineReading, in items: [ExplorerItem], _ s: Seen) -> ExplorerItem? {
        switch r.part {
        case .power: return items.first { $0.id == "power" }
        case .fan:
            let fastest = s.fans.max { $0.actualRPM < $1.actualRPM }
            return items.first { $0.id == fastest.map { "fan-\($0.index)" } } ?? items.first { $0.id == "fan-none" }
        default: return items.first { $0.part == r.part }
        }
    }
    /// The figure somebody came with, by its name on the card; nil: the first one, which is the reading itself.
    static func lead(_ r: MachineReading) -> String? {
        switch r {
        case .cpuPower, .gpuPower: return "Power"
        case .chipPower: return chipShare
        default: return nil
        }
    }
    static let chipShare = "Of that, the chip"
}
