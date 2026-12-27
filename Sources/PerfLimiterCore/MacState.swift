// MacState.swift: how far each request has really come, in plain words. Asked for is not applied,
// applied is not confirmed, and what nobody can see now is said to be not known.
// Pure: Recovery.plan uses it for the list, StopPreview for what each way to stop gives back.
import Foundation

public enum ControlStage: String, CaseIterable, Sendable {
    /// Asked for, and nothing shows that the Mac has it.
    case requested
    /// It was read back once, but not lately.
    case applied
    /// The latest reading still shows it.
    case verified
    /// Something other than PerfLimiter changed it, so PerfLimiter let go.
    case changedOutside
    /// It ended without anyone pressing Off.
    case expired
    /// It should be back and is not confirmed to be.
    case restorePending
    /// Whoever holds it does not answer.
    case unknown

    /// How long a reading counts as the present. The helper looks every 5 s and the panel asks every
    /// 3 s, 12 s while nothing is shown; one missed look is not yet a doubt.
    public static let freshSeconds: TimeInterval = 30

    public var word: String {
        switch self {
        case .requested: return "Asked for, not set"
        case .applied: return "Set, not checked lately"
        case .verified: return "Active, checked"
        case .changedOutside: return "Changed outside PerfLimiter"
        case .expired: return "Ended by itself"
        case .restorePending: return "Restore pending"
        case .unknown: return "Not known now"
        }
    }
    /// The word alone could be missed: these also get the warning colour.
    public var needsAttention: Bool { self == .restorePending || self == .unknown }

    /// The stage of one journaled control; nil when macOS manages it.
    public static func of(_ s: FieldStatus, now: Date, answering: Bool) -> ControlStage? {
        switch s.state {
        case .managedByMacOS: return nil
        case .userOverride: return .changedOutside
        case .restorePending: return answering ? .restorePending : .unknown
        case .applied:
            guard answering else { return .unknown }
            guard let seen = s.lastCheck else { return .applied }
            return now.timeIntervalSince(seen) <= freshSeconds ? .verified : .applied
        }
    }
}

/// Why the helper stopped managing without anyone pressing Off. The words name the end only: what is not
/// back yet, or still held, has its own row.
public enum EndReason: String, Codable, Sendable, CaseIterable {
    case expired, appStopped, anotherPerson, heat, notResumed

    public var words: String {
        switch self {
        case .expired: return "The authorization ran out: neither the app nor a command had checked in, so the limits were ended."
        case .appStopped: return "PerfLimiter stopped unexpectedly, so the helper ended the limits."
        case .anotherPerson: return "Another person came to the screen, so the limits were ended."
        case .heat: return "macOS reported that the Mac was critically hot, so Sustained performance was ended."
        case .notResumed: return "The helper started again and did not switch the limits back on. Switch them on again when you want them."
        }
    }
}

/// One thing that is asked for now, whoever has to set it.
public struct AskedControl: Equatable, Sendable {
    /// The journal field that would show it, for example "gpu.cap".
    public var field: String
    public var title: String
    public var value: String
    public init(field: String, title: String, value: String) { self.field = field; self.title = title; self.value = value }
}

/// What a pair of levels makes the helper hold, by the same rules it applies them with.
public struct LevelsHold: Equatable, Sendable {
    public var gpuWatts: Double?
    public var lowPower: Bool
    public var pausesApps: Bool
    public init(gpuWatts: Double? = nil, lowPower: Bool = false, pausesApps: Bool = false) { self.gpuWatts = gpuWatts; self.lowPower = lowPower; self.pausesApps = pausesApps }
}

/// A goal or a profile that has set the levels, and what stopping it goes back to.
public struct GoalInForce: Equatable, Sendable {
    /// "Profile", "Goal"; nil when the name says it all ("Optimize").
    public var kind: String?
    public var name: String
    /// The person's own levels from before it. nil = the limits are switched off with it.
    public var returnsTo: Levels?
    /// What those own levels hold, while they are on.
    public var hold = LevelsHold()
    /// False for a goal that leaves the limits alone. It does not end with them either.
    public var setsLevels = true
    /// Keep awake is the goal's own and ends with it.
    public var keepsAwake = false
    /// The names it put on "Never pause", which go off again with it.
    public var neverPause: [String] = []
    /// The profile that waits under it: "Profile “Battery saver”".
    public var over: String?
    public init(kind: String? = nil, name: String, returnsTo: Levels? = nil, hold: LevelsHold = LevelsHold()) { self.kind = kind; self.name = name; self.returnsTo = returnsTo; self.hold = hold }

    public var title: String { kind.map { "\($0) “\(name)”" } ?? name }
    /// Stopping it switches the limits off as well.
    public var endsLimits: Bool { setsLevels && returnsTo?.on != true }
}

/// What stands above everything else in the panel while something is not back yet.
public struct PendingNotice: Equatable, Sendable {
    public struct Item: Equatable, Sendable, Identifiable {
        public var key: FieldKey
        public var title: String
        public var reason: String
        public var byHand: String
        /// Retry and "Leave it as it is" can be carried out now.
        public var reachable: Bool
        public var id: String { key.description }
    }
    public var title: String
    public var items: [Item]
    public var note: String?
    public var canRetry: Bool { items.contains(where: \.reachable) }

    /// nil when nothing waits to be given back and the record can be read.
    public static func of(_ f: RecoveryFacts) -> PendingNotice? {
        func list(_ fields: [FieldStatus], _ reachable: Bool) -> [Item] {
            fields.filter { $0.state == .restorePending }.map {
                Item(key: $0.key, title: $0.title, reason: $0.note.isEmpty ? "No reading shows yet that it is back." : $0.note,
                     byHand: RestoreHelp.manualStep($0.key), reachable: reachable)
            }
        }
        let items = (f.helperInstalled ? list(f.helperFields, f.helperAnswering) : []) + list(f.userFields, true)
        let unreadable = f.helperInstalled && f.recordUnreadable
        var note: String?
        if items.contains(where: { !$0.reachable }) { note = "The helper is not answering. This is what it last reported; Retry works again when it answers." }
        else if unreadable { note = "The helper’s record of earlier changes cannot be read, so a setting may still be changed. Check the energy mode in System Settings → Battery (on a desktop Mac: Energy)." }
        if items.isEmpty { return unreadable ? PendingNotice(title: "Something may still be changed", items: [], note: note) : nil }
        return PendingNotice(title: items.count == 1 ? "Not given back yet: \(items[0].title)" : "\(items.count) settings are not given back yet", items: items, note: note)
    }
}
