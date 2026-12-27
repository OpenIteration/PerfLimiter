// PolicyRecord.swift — the last decisions of Optimize, with everything they were decided from, so
// that they can be replayed and checked, and what each one replaced. Kept in memory only.
import Foundation

/// The circumstances of a reading beyond the battery. All optional: what was not read stays unknown.
public struct PolicyContext: Codable, Equatable, Sendable {
    /// 0...1.
    public var cpuLoad: Double?
    /// 1 normal, 2 warning, 4 critical.
    public var memoryPressure: Int?
    /// Seconds since the person last typed, clicked or moved the pointer.
    public var idleSeconds: Double?
    public var displayAsleep: Bool?
    /// How many apps the person has excluded (a count; no names are recorded).
    public var excludedApps: Int?
    /// Battery percentage points per hour over the last readings; negative while it drains.
    public var batteryTrend: Double?
    public init(cpuLoad: Double? = nil, memoryPressure: Int? = nil, idleSeconds: Double? = nil, displayAsleep: Bool? = nil, excludedApps: Int? = nil, batteryTrend: Double? = nil) {
        self.cpuLoad = cpuLoad; self.memoryPressure = memoryPressure; self.idleSeconds = idleSeconds
        self.displayAsleep = displayAsleep; self.excludedApps = excludedApps; self.batteryTrend = batteryTrend
    }
}

public struct PolicyEvent: Codable, Equatable, Sendable {
    public var input: PolicyInput
    /// The engine's memory before this reading, so a replay can start at any kept event.
    public var before: PolicyState
    public var band: Band
    /// What it asked for: control to value; a released control is absent.
    public var asked: [String: Double]
    /// What the decision before had asked for, when this one changed it: the way back.
    public var replaced: [String: Double]?
}

public struct PolicyRecord: Codable, Equatable, Sendable {
    public static let most = 500
    public private(set) var events: [PolicyEvent] = []
    public init() {}

    static func asked(_ d: Decision) -> [String: Double] {
        Dictionary(d.actions.compactMap { a in a.value.map { (a.control.rawValue, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    /// Evaluates one reading and remembers it.
    public mutating func evaluate(_ input: PolicyInput, state: inout PolicyState, config: PolicyConfig = PolicyConfig()) -> Decision {
        var i = input
        i.context.batteryTrend = trend(with: input)
        let before = state
        let d = Policy.evaluate(i, state: &state, config: config)
        let now = Self.asked(d), was = events.last?.asked ?? [:]
        events.append(PolicyEvent(input: i, before: before, band: d.band, asked: now, replaced: now == was ? nil : was))
        if events.count > Self.most { events.removeFirst(events.count - Self.most) }
        return d
    }

    /// The same readings through the engine again. Equal results show the record explains them.
    public func replay(config: PolicyConfig = PolicyConfig()) -> [(band: Band, asked: [String: Double])] {
        guard var state = events.first?.before else { return [] }
        return events.map { e in
            state.undone = e.before.undone    // taking changes back happens between readings
            let d = Policy.evaluate(e.input, state: &state, config: config); return (d.band, Self.asked(d))
        }
    }

    /// Points per hour over up to ten minutes on the same power source; nil with less than one.
    private func trend(with i: PolicyInput) -> Double? {
        guard let p = i.batteryPercent else { return nil }
        var oldest: (t: Double, p: Double)?
        for e in events.reversed() {
            guard e.input.onAC == i.onAC, i.time - e.input.time <= 600, i.time >= e.input.time else { break }
            if let q = e.input.batteryPercent { oldest = (e.input.time, q) }
        }
        guard let o = oldest, i.time - o.t >= 60 else { return nil }
        return (p - o.p) / (i.time - o.t) * 3600
    }
}
