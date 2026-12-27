// Policy.swift — Optimize's decision function. Pure and deterministic: same inputs and same
// state in, same decision out. No clock reads, no network, no hardware.
//
// It only PROPOSES. Writing happens in the coordinator, and only for controls the person
// approved. Thresholds are editable product defaults, not Apple recommendations.
import Foundation

public enum Band: String, Codable, Sendable, Comparable {
    case desk, normal, balanced, saver, reserve
    var depth: Int { [.desk: 0, .normal: 0, .balanced: 1, .saver: 2, .reserve: 3][self]! }
    public static func < (a: Band, b: Band) -> Bool { a.depth < b.depth }
}
public enum Thermal: String, Codable, Sendable { case nominal, fair, serious, critical }
public enum OptimizeControl: String, Codable, Sendable, CaseIterable {
    case gpuCap, brightness, lowPowerMode
    /// The control a journal field belongs to; nil for one Optimize never touches.
    public static func governing(field: String) -> OptimizeControl? {
        switch field {
        case "gpu.cap": return .gpuCap
        case "power.mode": return .lowPowerMode
        case "display.brightness": return .brightness
        default: return nil
        }
    }
}

public struct PolicyConfig: Codable, Equatable, Sendable {
    public var balancedAt = 40.0, saverAt = 20.0, reserveAt = 10.0
    public var balancedExit = 45.0, saverExit = 25.0, reserveExit = 15.0
    public var gpuBalanced = 80, gpuSaver = 50, gpuReserve = 30
    public var brightnessBalanced = 70.0, brightnessSaver = 55.0, brightnessReserve = 40.0
    /// Two consistent readings, or this many seconds, before a normal change of band.
    public var confirmSeconds = 15.0
    /// Minimum time between two automatic adjustments.
    public var dwellSeconds = 30.0
    /// The charger must be steady this long before on-battery rules are released (and vice versa).
    public var sourceDebounceSeconds = 10.0
    /// The Desk profile: what applies on the power adapter. 100 = released, which is the default.
    public var gpuDesk = 100
    public var brightnessDesk = 100.0
    /// On-battery changes end this long after the level was reached; 0 = they stay until it changes.
    public var expiresAfterMinutes = 240.0
    public init() {}
}

public struct PolicyInput: Codable, Equatable, Sendable {
    /// Monotonic seconds.
    public var time: Double
    public var batteryPercent: Double?
    public var onAC: Bool
    public var thermal: Thermal
    /// The GPU has been busy for a while (caps are only useful under sustained load).
    public var gpuSustained: Bool
    /// What the person approved in the preview. Nothing else is ever proposed.
    public var allowed: Set<OptimizeControl>
    /// Recorded with the reading. Only a sleeping display changes what is proposed.
    public var context = PolicyContext()
    public init(time: Double, batteryPercent: Double?, onAC: Bool, thermal: Thermal = .nominal, gpuSustained: Bool = false,
                allowed: Set<OptimizeControl> = Set(OptimizeControl.allCases)) {
        self.time = time; self.batteryPercent = batteryPercent; self.onAC = onAC; self.thermal = thermal
        self.gpuSustained = gpuSustained; self.allowed = allowed
    }
}

public struct PolicyState: Codable, Equatable, Sendable {
    public var band: Band = .normal
    public var lastChange: Double = -Double.greatestFiniteMagnitude   // long ago, and can be saved
    var candidate: Band?
    var candidateSince: Double = 0
    var candidateReadings = 0
    var sourceIsAC: Bool?
    var sourceSince: Double = 0
    var thermalAlerted = false
    var started = false
    /// When the last evaluation ran. Optional, so that an older saved state still loads.
    var lastSeen: Double?
    var undone: Band?
    public init() {}
    /// Take back what this level changed, until the level changes.
    public mutating func undo() { undone = band }
}

public struct ProposedAction: Equatable, Sendable {
    public var control: OptimizeControl
    /// nil = release this control.
    public var value: Double?
    public var reason: String
    public var tradeoff: String
}

public struct Decision: Equatable, Sendable {
    public var band: Band
    public var changed: Bool
    /// Show one notification / log entry (never repeated while nothing changes).
    public var announce: String?
    public var actions: [ProposedAction]
    public var skipped: [String]
    /// Stop the app's own stress tests and expensive sampling (thermal pressure).
    public var reduceOwnWork: Bool
    public var why: String
    /// Monotonic seconds at which the changes end by themselves; nil when there is nothing to end.
    public var expiresAt: Double? = nil
    /// The changes were taken back or have run out; every approved control is released.
    public var released: Bool = false
    /// The reading's time plus `Policy.decisionSeconds`: later than this it describes the past.
    public var staleAt: Double = .infinity

    public func isCurrent(at time: Double) -> Bool { time <= staleAt }
}

public extension Decision {
    /// Why nothing is being limited, in words for the person; nil while something is.
    var idleExplanation: String? {
        guard actions.allSatisfy({ $0.value == nil }) else { return nil }
        if released { return "Idle: the changes were taken back or have run out. They return when the level changes." }
        if actions.isEmpty, !skipped.isEmpty { return "Idle: what would help at this level is not switched on, so nothing is changed." }
        switch band {
        case .desk: return "Idle: on the power adapter nothing is limited."
        case .normal: return "Idle: no battery rule applies now, so nothing is limited."
        case .balanced, .saver, .reserve:
            return "Idle: none of the controls switched on below has anything to do right now. A GPU limit waits until the GPU stays busy, and Low Power Mode until Saver."
        }
    }
}

public enum Policy {
    /// Readings further apart than this are not "two consistent readings": the Mac slept, or
    /// nothing was asked for a while. A change waiting to be confirmed starts again.
    static let maxCandidateGap = 120.0

    /// The band a battery level belongs to, with exit hysteresis relative to the current band.
    static func band(for p: Double, current: Band, _ c: PolicyConfig) -> Band {
        let natural: Band = p <= c.reserveAt ? .reserve : p <= c.saverAt ? .saver : p <= c.balancedAt ? .balanced : .normal
        if natural >= current { return natural }                     // deeper (or same): enter directly, even across bands
        let exit = current == .reserve ? c.reserveExit : current == .saver ? c.saverExit : c.balancedExit
        return p > exit ? natural : current                          // shallower: only past the exit threshold
    }

    /// How long a decision describes the present: past this it is taken again, never applied late.
    public static let decisionSeconds: Double = 60
    public static func evaluate(_ i: PolicyInput, state s: inout PolicyState, config c: PolicyConfig = PolicyConfig()) -> Decision {
        // Charger chatter: the power source must be steady before it counts.
        if s.sourceIsAC != i.onAC { s.sourceIsAC = i.onAC; s.sourceSince = i.time; s.candidate = nil; s.candidateReadings = 0 }
        let first = !s.started
        s.started = true
        if let last = s.lastSeen, i.time - last > maxCandidateGap { s.candidate = nil; s.candidateReadings = 0 }
        s.lastSeen = i.time
        let sourceSteady = i.time - s.sourceSince >= c.sourceDebounceSeconds || first

        var target = s.band
        if i.onAC { if sourceSteady { target = .desk } }
        else if let p = i.batteryPercent {
            let from: Band = s.band == .desk ? .normal : s.band
            if sourceSteady || from != .normal { target = band(for: p, current: from, c) }
        } else if s.band == .desk, sourceSteady { target = .normal }     // unplugged and unreadable: no longer on the adapter

        var changed = false, announce: String?
        if target == s.band { s.candidate = nil; s.candidateReadings = 0 }
        else {
            if s.candidate != target { s.candidate = target; s.candidateSince = i.time; s.candidateReadings = 1 }
            else { s.candidateReadings += 1 }
            let confirmed = first || s.candidateReadings >= 2 || i.time - s.candidateSince >= c.confirmSeconds
            // Leaving on-battery rules (AC attached) and entering Reserve are never held back by the dwell timer.
            let dwellOK = first || target == .desk || target == .reserve || i.time - s.lastChange >= c.dwellSeconds
            if confirmed && dwellOK {
                let was = s.band
                s.band = target; s.lastChange = i.time; s.candidate = nil; s.candidateReadings = 0
                changed = true
                s.undone = nil
                // Moving between "no limits" states is silent; so is a first reading that needs no limits.
                if !(was.depth == 0 && target.depth == 0) { announce = describe(target, i) }
            }
        }

        // Thermal pressure: announce once, reduce our own work, add no new restriction of our own.
        let hot = i.thermal == .serious || i.thermal == .critical
        if hot && !s.thermalAlerted { s.thermalAlerted = true; announce = "The Mac is under thermal pressure. PerfLimiter paused its own heavy sampling; macOS's thermal protection is in charge." }
        if !hot { s.thermalAlerted = false }

        var actions: [ProposedAction] = [], skipped: [String] = []
        func propose(_ ctl: OptimizeControl, _ v: Double?, _ reason: String, _ tradeoff: String) {
            // Nobody sees a sleeping display: its brightness is left alone.
            let v = ctl == .brightness && i.context.displayAsleep == true ? nil : v
            if i.allowed.contains(ctl) { actions.append(.init(control: ctl, value: v, reason: reason, tradeoff: tradeoff)) }
            else if v != nil { skipped.append("\(ctl.rawValue): not approved, left alone") }
        }
        let at = i.batteryPercent.map { "Battery at \(Int($0)) %" } ?? "Battery charge not readable"
        var why = describe(s.band, i)
        let expiresAt = s.band.depth > 0 && c.expiresAfterMinutes > 0 ? s.lastChange + c.expiresAfterMinutes * 60 : nil
        let ranOut = expiresAt.map { i.time >= $0 } ?? false
        let takenBack = s.undone == s.band
        func release(_ reason: String) {
            for ctl in OptimizeControl.allCases where i.allowed.contains(ctl) { actions.append(.init(control: ctl, value: nil, reason: reason, tradeoff: "none")) }
        }
        // The reason for leaving a control alone when no battery rule applies.
        let unlimited = i.onAC ? "On power adapter" : i.batteryPercent == nil ? at : "Battery above \(Int(c.balancedAt)) %"
        if takenBack || ranOut {
            release(takenBack ? "You took it back" : "It ran out")
            why += takenBack ? " You took the changes back; they return when the level changes." : " The changes have run out; they return when the level changes."
        } else { switch s.band {
        case .normal:
            release(unlimited)
        case .desk:
            let gpu = c.gpuDesk < 100 ? Double(c.gpuDesk) : nil
            propose(.gpuCap, gpu, gpu == nil ? unlimited : "Desk profile", gpu == nil ? "none" : "Graphics-heavy work runs somewhat slower.")
            let dim = c.brightnessDesk < 100 ? c.brightnessDesk : nil
            propose(.brightness, dim, dim == nil ? unlimited : "Desk profile", dim == nil ? "none" : "The screen may get dimmer; it is never made brighter.")
            propose(.lowPowerMode, nil, unlimited, "none")
            if gpu != nil || dim != nil { why = "On the power adapter: your Desk profile applies." }
        case .balanced:
            if i.gpuSustained { propose(.gpuCap, Double(c.gpuBalanced), "\(at), GPU busy", "Graphics-heavy work runs somewhat slower.") }
            else { propose(.gpuCap, nil, "GPU not under sustained load", "none") }
            propose(.brightness, c.brightnessBalanced, at, "The screen may get dimmer; it is never made brighter.")
            propose(.lowPowerMode, nil, "Not needed above \(Int(c.saverAt)) %", "none")
        case .saver:
            propose(.gpuCap, Double(c.gpuSaver), at, "Graphics and local AI run noticeably slower.")
            propose(.brightness, c.brightnessSaver, at, "The screen may get dimmer; it is never made brighter.")
            propose(.lowPowerMode, 1, at, "macOS slows the whole Mac and may lower the display refresh rate.")
        case .reserve:
            propose(.gpuCap, Double(c.gpuReserve), "\(at) — reserve", "Graphics and local AI run much slower.")
            propose(.brightness, c.brightnessReserve, "\(at) — reserve", "The screen may get dimmer, never below the reading floor.")
            propose(.lowPowerMode, 1, "\(at) — reserve", "macOS slows the whole Mac.")
        } }
        return Decision(band: s.band, changed: changed, announce: announce, actions: actions, skipped: skipped,
                        reduceOwnWork: hot, why: why, expiresAt: takenBack || ranOut ? nil : expiresAt, released: takenBack || ranOut,
                        staleAt: i.time + decisionSeconds)
    }

    static func describe(_ b: Band, _ i: PolicyInput) -> String {
        if !i.onAC, i.batteryPercent == nil {
            return b.depth == 0 ? "The battery charge cannot be read just now, so no battery rule is started."
                : "The battery charge cannot be read just now, so \(b.rawValue.capitalized) stays as it was until a reading comes back."
        }
        let pct = i.batteryPercent.map { "\(Int($0)) %" } ?? "a level that cannot be read"
        switch b {
        case .desk: return "On the power adapter: temporary battery rules are released."
        case .normal: return "Battery at \(pct): no extra limits."
        case .balanced: return "Battery at \(pct): Balanced."
        case .saver: return "Battery at \(pct): Saver."
        case .reserve: return "Battery at \(pct): Reserve. Connect power when you can."
        }
    }
}

public extension Policy {
    /// The controls the person has just taken back from Optimize. `resumed` are those they gave back
    /// to it and that no answer has covered yet: what was read before says nothing about them.
    static func newlyTakenBack(_ fields: [FieldStatus], allowed: Set<OptimizeControl>, dropped: Set<OptimizeControl>,
                          resumed: Set<OptimizeControl>) -> [OptimizeControl] {
        var out: [OptimizeControl] = []
        for f in fields where f.state == .userOverride {
            guard let c = OptimizeControl.governing(field: f.key.field), allowed.contains(c), !dropped.contains(c), !resumed.contains(c),
                  !out.contains(c) else { continue }
            out.append(c)
        }
        return out
    }
}
