// PanelChoice.swift: which meters and small readings the panel shows, and in which order. At most
// three meters, so the panel still fits a small screen.
import Foundation

public enum PanelMetric: String, Codable, CaseIterable, Sendable {
    case cpu, gpu, ane, memory
    public var title: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .ane: return "Neural Engine"
        case .memory: return "Memory"
        }
    }
}

public enum PanelSensor: String, Codable, CaseIterable, Sendable {
    case temperature, chipPower, macPower, memory, fans, battery
    public var title: String {
        switch self {
        case .temperature: return "Temperature"
        case .chipPower: return "Chip power"
        case .macPower: return "Whole Mac power"
        case .memory: return "Memory"
        case .fans: return "Fan speed"
        case .battery: return "Battery level"
        }
    }
}

public struct PanelChoice: Codable, Hashable, Sendable {
    public static let mostPinned = 3
    /// The small readings stand in rows of three. Only where three wide figures do not fit does a row turn into two.
    public static let perRow = 3
    public private(set) var pinned: [PanelMetric] = [.cpu, .gpu]
    public private(set) var hidden: Set<PanelSensor> = []
    /// Every small reading, hidden ones too, so that one comes back where it was.
    public private(set) var order = PanelSensor.allCases
    public init() {}

    /// Saved choices from any version: unknown names are dropped, doubles count once, three at most.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let names = try c.decodeIfPresent([String].self, forKey: .pinned) {
            var out: [PanelMetric] = []
            for m in names.compactMap(PanelMetric.init) where !out.contains(m) { out.append(m) }
            pinned = Array(out.prefix(Self.mostPinned))
        }
        hidden = Set((try c.decodeIfPresent([String].self, forKey: .hidden) ?? []).compactMap(PanelSensor.init))
        var kept: [PanelSensor] = []
        for s in (try c.decodeIfPresent([String].self, forKey: .order) ?? []).compactMap(PanelSensor.init) where !kept.contains(s) { kept.append(s) }
        order = kept + PanelSensor.allCases.filter { !kept.contains($0) }        // one that is new in this version goes to the end
    }
    private enum Keys: String, CodingKey { case pinned, hidden, order }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(pinned.map(\.rawValue), forKey: .pinned)
        try c.encode(hidden.map(\.rawValue).sorted(), forKey: .hidden)
        try c.encode(order.map(\.rawValue), forKey: .order)
    }

    public func canPin(_ m: PanelMetric) -> Bool { pinned.contains(m) || pinned.count < Self.mostPinned }
    public mutating func pin(_ m: PanelMetric, _ on: Bool) {
        if !on { pinned.removeAll { $0 == m } } else if !pinned.contains(m), canPin(m) { pinned.append(m) }
    }
    /// One place earlier.
    public mutating func moveUp(_ m: PanelMetric) {
        if let i = pinned.firstIndex(of: m), i > 0 { pinned.swapAt(i, i - 1) }
    }
    /// One place later.
    public mutating func moveDown(_ m: PanelMetric) {
        if let i = pinned.firstIndex(of: m), i < pinned.count - 1 { pinned.swapAt(i, i + 1) }
    }
    /// Past the next reading that is shown: a hidden one in between would look as if nothing happened.
    public mutating func move(_ s: PanelSensor, by step: Int) {
        guard let to = neighbour(s, by: step), let i = order.firstIndex(of: s) else { return }
        order.remove(at: i); order.insert(s, at: to)
    }
    public func canMove(_ s: PanelSensor, by step: Int) -> Bool { neighbour(s, by: step) != nil }
    private func neighbour(_ s: PanelSensor, by step: Int) -> Int? {
        guard shows(s), step != 0, var i = order.firstIndex(of: s) else { return nil }
        repeat { i += step.signum() } while order.indices.contains(i) && !shows(order[i])
        return order.indices.contains(i) ? i : nil
    }
    /// The small readings in rows, of those this Mac has.
    public func rows(having: Set<PanelSensor>) -> [[PanelSensor]] {
        let shown = order.filter { shows($0) && having.contains($0) }
        return stride(from: 0, to: shown.count, by: Self.perRow).map { Array(shown[$0..<min($0 + Self.perRow, shown.count)]) }
    }
    public var gpuFirst: Bool {
        guard let g = pinned.firstIndex(of: .gpu) else { return false }
        return pinned.firstIndex(of: .cpu).map { g < $0 } ?? true
    }
    /// Which of CPU and GPU comes first, in the menu bar and in the panel.
    public mutating func putFirst(gpu: Bool) {
        guard gpu != gpuFirst else { return }
        if let c = pinned.firstIndex(of: .cpu), let g = pinned.firstIndex(of: .gpu) { pinned.swapAt(c, g) }
        else if gpu { pinned.removeAll { $0 == .gpu }; pinned = Array(([.gpu] + pinned).prefix(Self.mostPinned)) }
        else { pinned.removeAll { $0 == .cpu }; pinned = Array(([.cpu] + pinned).prefix(Self.mostPinned)) }
    }
    public mutating func hide(_ s: PanelSensor, _ on: Bool) { if on { hidden.insert(s) } else { hidden.remove(s) } }
    public func shows(_ s: PanelSensor) -> Bool { !hidden.contains(s) }
}
