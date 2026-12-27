// DeviceCapability.swift: what is really known about one device in this Mac, as five separate questions. "It is there"
// does not mean "it can be changed", and "a setting was accepted" does not mean "it did something" or "it went back".
//
// Every answer names its evidence. An answer that comes from a simulation is never a yes, whoever asks and whatever the
// simulation said, so nothing that is offered because of these answers can be offered because of a rehearsal.
import Foundation

public struct DeviceCapability: Equatable, Sendable {
    public enum Question: String, CaseIterable, Sendable {
        case found, readable, changeable, effect, restored
        public var title: String {
            switch self {
            case .found: return "Found in this Mac"
            case .readable: return "Can be read"
            case .changeable: return "This version may change it"
            case .effect: return "Effect measured here"
            case .restored: return "Giving it back verified here"
            }
        }
        /// For the head of a table column.
        public var short: String {
            switch self {
            case .found: return "Found"
            case .readable: return "Read"
            case .changeable: return "Change"
            case .effect: return "Effect"
            case .restored: return "Back"
            }
        }
    }
    public enum Answer: String, Sendable {
        case yes, no
        /// It could be answered, but nobody has looked yet or something is in the way.
        case open
        /// The question makes no sense for this device: what cannot be changed has no effect to measure.
        case none
        public var word: String {
            switch self {
            case .yes: return "yes"
            case .no: return "no"
            case .open: return "not yet"
            case .none: return "does not apply"
            }
        }
    }
    public enum Basis: String, Sendable {
        /// Seen on this Mac: the device registry, a sensor, the helper's own read-back.
        case observed
        /// "Check this Mac" measured it here, on this macOS and driver.
        case measured
        /// What this version is built to do, from the list of its controls.
        case design
        /// Pretend hardware. Never enough for a yes.
        case simulated
    }
    public struct Finding: Equatable, Sendable {
        public let answer: Answer
        public let why: String
        public let basis: Basis
        public init(_ answer: Answer, _ why: String, basis: Basis) {
            let rehearsed = basis == .simulated && answer == .yes
            self.answer = rehearsed ? .open : answer
            self.why = rehearsed ? "Only simulated, never tried on this Mac. " + why : why
            self.basis = basis
        }
    }

    public let found, readable, changeable, effect, restored: Finding
    public init(found: Finding, readable: Finding, changeable: Finding, effect: Finding, restored: Finding) {
        self.found = found; self.readable = readable; self.changeable = changeable; self.effect = effect; self.restored = restored
    }
    public subscript(q: Question) -> Finding {
        switch q {
        case .found: return found
        case .readable: return readable
        case .changeable: return changeable
        case .effect: return effect
        case .restored: return restored
        }
    }
    /// The way to its control may be shown. A missing or simulated answer keeps it shut.
    public var opensControl: Bool { [found, readable, changeable].allSatisfy { $0.answer == .yes && $0.basis != .simulated } }
    /// Changing it did something here, and it went back.
    public var proven: Bool { opensControl && [effect, restored].allSatisfy { $0.answer == .yes && $0.basis == .measured } }
    public var summary: String {
        if proven { return "Can be changed. Its effect and its way back were measured on this Mac." }
        if opensControl { return effect.answer == .no || restored.answer == .no ? "Can be changed, but the last check here found a problem." : "Can be changed. Not measured on this Mac yet." }
        if found.answer != .yes { return "Not found in this Mac." }
        if changeable.answer == .open { return "Its control is locked for now." }
        return readable.answer == .yes ? "Shown only. There is nothing to set." : "Listed only. It gives no reading and nothing to set."
    }
}

/// Which Mac a result belongs to. No serial number and no name: a model, a macOS build and the graphics driver.
public struct CheckedMac: Codable, Equatable, Sendable {
    public var model, build, driver: String
    public init(model: String, build: String, driver: String) { self.model = model; self.build = build; self.driver = driver }
}

/// What "Check this Mac" found, kept so that the Hardware page still knows it after a restart. It vouches only for the
/// same model, macOS build and driver.
public struct CheckRecord: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable { case works, fails, unclear, missing }
    public var version = 1
    public var mac: CheckedMac
    public var date: Date
    public var simulated: Bool
    public var outcomes: [String: Outcome]
    public init(mac: CheckedMac, date: Date, simulated: Bool, outcomes: [String: Outcome]) {
        self.mac = mac; self.date = date; self.simulated = simulated; self.outcomes = outcomes
    }
    /// Why it says nothing about `here`, or nil when it does.
    public func staleReason(for here: CheckedMac) -> String? {
        if mac.model != here.model { return "The last check was made on another Mac model." }
        if mac.build != here.build { return "The last check was made on another macOS build. Run it again." }
        if mac.driver != here.driver { return "The last check was made with another GPU driver. Run it again." }
        return nil
    }
}

/// Everything the five answers are worked out from. The app fills it with what it sees; nothing is read here.
public struct DeviceEvidence: Sendable {
    public enum Helper: Sendable { case ready, missing, outdated }
    public var found: Bool
    public var foundBy: String
    /// Where its readings come from; nil = it gives none.
    public var readFrom: String?
    public var noReading = "macOS gives no reading for it."
    /// Ids of `ControlCatalog`. Empty = PerfLimiter has no control for this device.
    public var controls: [String] = []
    /// Why there is no control, in the words of the hardware list.
    public var noControl = "PerfLimiter has no control for it."
    /// This Mac's hardware takes the control.
    public var accepted = true
    public var notAccepted = "This Mac does not accept the control."
    public var needsHelper = true
    public var helper = Helper.ready
    /// The helper holds the control back after a macOS update.
    public var heldBack = false
    public var restorePending = false
    public var recordUnreadable = false
    /// The lines of "Check this Mac" that measure these controls, all of them; empty = the check does not cover them.
    public var checkItems: [String] = []
    /// Said before the controls where they reach only a share of the device.
    public var onlyPart: String?
    public var here: CheckedMac
    public var record: CheckRecord?
    public init(found: Bool, foundBy: String, here: CheckedMac) { self.found = found; self.foundBy = foundBy; self.here = here }
}

public enum CapabilityRules {
    public static func answer(_ e: DeviceEvidence) -> DeviceCapability {
        typealias F = DeviceCapability.Finding
        let found = F(e.found ? .yes : .no, e.foundBy, basis: .observed)
        guard e.found else {
            let none = F(.none, "It was not found.", basis: .observed)
            return DeviceCapability(found: found, readable: none, changeable: none, effect: none, restored: none)
        }
        let readable = e.readFrom.map { F(.yes, $0, basis: .observed) } ?? F(.no, e.noReading, basis: .observed)
        // The list of controls decides what this version can do; READ-ONLY and N/A are in it too.
        let known = e.controls.compactMap { id in ControlCatalog.entries.first { $0.id == id } }, writable = known.filter { !["READ-ONLY", "N/A"].contains($0.badge) }
        let changeable: F
        if writable.isEmpty { changeable = F(.no, known.first?.how ?? e.noControl, basis: .design) }
        else if !e.accepted { changeable = F(.no, e.notAccepted, basis: .observed) }
        else if e.needsHelper, e.helper != .ready { changeable = F(.open, e.helper == .missing ? "The helper is not installed or does not answer (Settings → Helper)." : "The helper has to be updated first (Settings → Helper).", basis: .observed) }
        else if e.heldBack { changeable = F(.open, OSGate.reason, basis: .observed) }
        else { changeable = F(.yes, (e.onlyPart.map { $0 + ": " } ?? "") + writable.map { "\($0.name) (\($0.badge.lowercased()))" }.joined(separator: ", ") + ". Reset: " + writable[0].reset + ".", basis: .design) }
        guard changeable.answer != .no else {
            let none = F(.none, "There is nothing to change.", basis: .design)
            return DeviceCapability(found: found, readable: readable, changeable: changeable, effect: none, restored: none)
        }
        return DeviceCapability(found: found, readable: readable, changeable: changeable,
                                effect: measured(e),
                                restored: restored(e))
    }

    private static let checkNames = ["cpu": "the CPU budget", "low": "Low Power Mode", "gpu": "the GPU limit", "fans": "the fan speed", "memory": "GPU memory"]
    private static func names(_ items: [String]) -> String { items.map { checkNames[$0] ?? $0 }.joined(separator: " and ") }
    /// The check that may speak for this Mac, or the reason why there is none.
    private enum Heard { case record(CheckRecord, DeviceCapability.Basis, day: String), nothing(DeviceCapability.Finding) }
    private static func heard(_ e: DeviceEvidence) -> Heard {
        if e.checkItems.isEmpty { return .nothing(.init(.open, "This control is not part of “Check this Mac”.", basis: .design)) }
        guard let r = e.record else { return .nothing(.init(.open, "Settings → Check has not measured it yet.", basis: .observed)) }
        if let why = r.staleReason(for: e.here) { return .nothing(.init(.open, why, basis: .observed)) }
        return .record(r, r.simulated ? .simulated : .measured, day: r.date.formatted(date: .abbreviated, time: .omitted))
    }

    /// A yes needs every control of the device to have worked. With more than one, the answer names the one it is about.
    private static func measured(_ e: DeviceEvidence) -> DeviceCapability.Finding {
        switch heard(e) {
        case .nothing(let f): return f
        case .record(let r, let basis, let day):
            let several = e.checkItems.count > 1
            func with(_ o: CheckRecord.Outcome) -> [String] { e.checkItems.filter { r.outcomes[$0] == o } }
            let failed = with(.fails), unclear = with(.unclear), worked = with(.works)
            if !failed.isEmpty { return .init(.no, "The check on \(day) saw no effect" + (several ? " of \(names(failed))" : "") + ".", basis: basis) }
            if worked == e.checkItems { return .init(.yes, "Settings → Check, \(day)" + (several ? ": \(names(worked))" : "") + ".", basis: basis) }
            if !unclear.isEmpty { return .init(.open, "The check on \(day) had no clear result" + (several ? " for \(names(unclear))" : "") + ".", basis: basis) }
            return .init(.open, "The check on \(day) did not measure " + (several ? names(e.checkItems.filter { !worked.contains($0) }) : "it") + ".", basis: basis)
        }
    }

    private static func restored(_ e: DeviceEvidence) -> DeviceCapability.Finding {
        // What is true now comes before what a check once found.
        if e.restorePending { return .init(.no, "A restore is still pending. Quit & restore tries again.", basis: .observed) }
        if e.recordUnreadable { return .init(.open, "The helper cannot read its record of changes.", basis: .observed) }
        switch heard(e) {
        case .nothing(let f): return f
        case .record(let r, let basis, let day):
            if r.outcomes["back"] == .fails { return .init(.no, "After the last check something was not back as before.", basis: basis) }
            // What was never seen at work cannot have been seen going back, however well everything else did.
            let dark = e.checkItems.filter { r.outcomes[$0] != .works }
            if !dark.isEmpty { return .init(.open, "The check on \(day) did not see " + (e.checkItems.count > 1 ? names(dark) : "it") + " at work, so nothing shows that it goes back.", basis: basis) }
            return r.outcomes["back"] == .works ? .init(.yes, "Settings → Check, \(day).", basis: basis) : .init(.open, "The check on \(day) did not measure it.", basis: basis)
        }
    }
}

/// Said where fans are listed, because the list can be shorter than what is inside or beside the Mac.
public enum FanFinding {
    public static let limits = "Only fans the Mac’s own controller drives can be found. A fan with its own power, a cooling stand, a dock or an external case is not listed. Two fans on one splitter show up as one. macOS reports no pumps and no fan hubs, so none are listed."
    /// What was asked for. Never mixed with what the fan does.
    public static func asked(_ f: FanInfo) -> String { f.isManual ? "\(Int(f.targetRPM.rounded()).formatted()) rpm" : "macOS decides" }
    public static func measured(_ f: FanInfo) -> String { f.actualRPM < 1 ? "Standing still (0 rpm)" : "\(Int(f.actualRPM.rounded()).formatted()) rpm" }
}
