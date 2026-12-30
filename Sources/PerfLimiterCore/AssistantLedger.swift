// AssistantLedger.swift: what was proposed, what was approved, and what the assistant changed. A proposal is good for one approval and
// five minutes. What was changed is kept with the value from before, so that it can go back, and a value somebody chose since is never
// written over. Pure; the clock is handed in.
import Foundation

/// The value of one control, exact enough to be compared and put back.
public enum AssistantSetting: Codable, Equatable, Sendable {
    case levels(Levels)
    /// MB; nil = macOS decides.
    case gpuMemory(Int?)
    /// nil and nil = macOS decides.
    case fans(one: Int?, each: [Int]?)
    /// nil = not known, as with Apple's shortcuts. `stopped`: charging was stopped with one press.
    case charge(limit: Int?, stopped: Bool, once: Bool)
    case reminder(on: Bool, percent: Double)
    /// `rule` tells a budget of ours from one that was set later with the same size.
    case budget(app: ProcessIdentity, rule: UUID?, cores: Double?, endsAt: Double?)
    case budgets(Int)
    case alert(app: ProcessIdentity, bytes: UInt64?)
    case profile(String?)
    case optimize(Bool), sustained(Bool)
    case brightness(on: Bool, battery: Double, adapter: Double?)
    case awake(Date?)
    case goal(String?)

    /// macOS, or the setting itself, keeps it when PerfLimiter quits.
    public var outlivesTheApp: Bool { switch self { case .charge, .reminder, .brightness: return true; default: return false } }
}

/// One control in a proposal: what is there, what is proposed, and what that means.
public struct AssistantStep: Equatable, Sendable, Identifiable {
    public var id: String { actions.map(\.control).joined(separator: "+") }
    public var actions: [AssistantAction]
    public var title: String
    /// Every line that would be different, exactly.
    public var changes: [GoalChange]
    public var before: AssistantSetting, after: AssistantSetting?
    public var effect: String, tradeoff: String, lasts: String, recovery: String
    public var asks: ExperimentalControl?
    /// Something the person should know before pressing Apply.
    public var warning: String?
    public init(actions: [AssistantAction], title: String, changes: [GoalChange], before: AssistantSetting, after: AssistantSetting?, effect: String, tradeoff: String, lasts: String, recovery: String, asks: ExperimentalControl? = nil, warning: String? = nil) {
        self.actions = actions; self.title = title; self.changes = changes; self.before = before; self.after = after; self.effect = effect; self.tradeoff = tradeoff; self.lasts = lasts; self.recovery = recovery; self.asks = asks; self.warning = warning
    }
}

/// How one step ended, by what was read back and not by what was asked for.
public enum AssistantOutcome: Equatable, Sendable {
    case confirmed(String)
    /// Taken without an error, but nothing here can read back what is set now.
    case requested(String)
    case failed(String)
    public var words: String { switch self { case .confirmed(let w), .requested(let w), .failed(let w): return w } }
    public var isFailure: Bool { if case .failed = self { return true }; return false }
}

public struct AssistantProposal: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable { case open, applying, ended, cancelled, expired }
    public let id: UUID, madeAt: Date
    public var steps: [AssistantStep]
    /// Wishes that cannot be met, and why. They are shown beside what can.
    public var refused: [String]
    public internal(set) var state = State.open
    public internal(set) var outcomes: [AssistantOutcome] = []
    /// It takes something back instead of making something new.
    public var undoes: [UUID]
    public static let goodFor: TimeInterval = 300
    public init(steps: [AssistantStep], refused: [String] = [], undoes: [UUID] = [], id: UUID = UUID(), madeAt: Date) { self.steps = steps; self.refused = refused; self.undoes = undoes; self.id = id; self.madeAt = madeAt }
    public func isOver(now: Date) -> Bool { now.timeIntervalSince(madeAt) >= Self.goodFor || now < madeAt }
}

/// A change the assistant made after an approval.
public struct AssistantRecord: Codable, Equatable, Sendable, Identifiable {
    public enum State: String, Codable, Sendable { case inForce, replaced, undone, undoFailed }
    public var id: UUID, at: Date, title: String, words: String
    public var before: AssistantSetting, after: AssistantSetting
    public var state = State.inForce
    public init(id: UUID = UUID(), at: Date, title: String, words: String, before: AssistantSetting, after: AssistantSetting) { self.id = id; self.at = at; self.title = title; self.words = words; self.before = before; self.after = after }
}

public struct AssistantLedger: Equatable, Sendable {
    public private(set) var proposals: [AssistantProposal] = []
    public private(set) var records: [AssistantRecord] = []
    static let mostProposals = 30, mostRecords = 40
    public init(records: [AssistantRecord] = []) { self.records = records.filter { $0.after.outlivesTheApp } }

    public func proposal(_ id: UUID) -> AssistantProposal? { proposals.first { $0.id == id } }
    public var open: [AssistantProposal] { proposals.filter { $0.state == .open } }
    public var isApplying: Bool { proposals.contains { $0.state == .applying } }
    /// A new proposal takes the place of the ones still open: two cards for one control could be approved in either order.
    public mutating func add(_ p: AssistantProposal) {
        for i in proposals.indices where proposals[i].state == .open { proposals[i].state = .cancelled }
        proposals.append(p)
        if proposals.count > Self.mostProposals { proposals.removeFirst(proposals.count - Self.mostProposals) }
    }
    public mutating func cancel(_ id: UUID) { if let i = proposals.firstIndex(where: { $0.id == id }), proposals[i].state == .open { proposals[i].state = .cancelled } }
    public mutating func cancelAll() { for p in open { cancel(p.id) } }
    /// Cards that nobody answered in time.
    @discardableResult public mutating func expire(now: Date) -> Bool {
        var any = false
        for i in proposals.indices where proposals[i].state == .open && proposals[i].isOver(now: now) { proposals[i].state = .expired; any = true }
        return any
    }
    /// The one way from a card to its execution. It gives each proposal out once, and only one at a time.
    public mutating func take(_ id: UUID, now: Date) -> AssistantProposal? {
        expire(now: now)
        guard !isApplying, let i = proposals.firstIndex(where: { $0.id == id }), proposals[i].state == .open, !proposals[i].steps.isEmpty else { return nil }
        proposals[i].state = .applying
        return proposals[i]
    }
    public mutating func finish(_ id: UUID, _ outcomes: [AssistantOutcome]) {
        guard let i = proposals.firstIndex(where: { $0.id == id }), proposals[i].state == .applying else { return }
        proposals[i].state = .ended; proposals[i].outcomes = outcomes
    }

    public mutating func note(_ r: AssistantRecord) { records.append(r); if records.count > Self.mostRecords { records.removeFirst(records.count - Self.mostRecords) } }
    public mutating func mark(_ id: UUID, _ s: AssistantRecord.State) { if let i = records.firstIndex(where: { $0.id == id }) { records[i].state = s } }
    /// In force, the newest first.
    public var active: [AssistantRecord] { records.filter { $0.state == .inForce || $0.state == .undoFailed }.reversed() }
    public var kept: [AssistantRecord] { records.filter { ($0.state == .inForce || $0.state == .undoFailed) && $0.after.outlivesTheApp } }
    public mutating func forgetAll() { records = [] }
}

public enum AssistantUndo {
    public enum Verdict: Equatable, Sendable {
        /// Nobody touched it since: this is what it goes back to.
        case back(AssistantSetting)
        /// Somebody chose something else since. That stays.
        case newer
        /// It is as before already.
        case already
    }
    /// What taking `r` back means when the control now stands at `now`.
    public static func verdict(_ r: AssistantRecord, now: AssistantSetting?) -> Verdict {
        guard let now else { return .newer }
        if case .levels(let was) = r.before, case .levels(let set) = r.after, case .levels(let is_) = now { return levels(was, set, is_) }
        if same(now, r.after) { return same(r.before, r.after) ? .already : .back(r.before) }
        return same(now, r.before) ? .already : .newer
    }
    public static func same(_ a: AssistantSetting, _ b: AssistantSetting) -> Bool {
        // The end of Keep awake is set from the clock, a moment after it was worked out.
        if case .awake(let x?) = a, case .awake(let y?) = b { return abs(x.timeIntervalSince(y)) < 5 }
        // A budget is known by its rule; the time left changes by itself.
        if case .budget(let i, let r?, _, _) = a, case .budget(let j, let s?, _, _) = b { return i == j && r == s }
        return a == b
    }
    /// CPU and GPU go back each for itself, so that one the person moved since keeps its new value.
    static func levels(_ was: Levels, _ set: Levels, _ now: Levels) -> Verdict {
        if now == set { return was == set ? .already : .back(.levels(was)) }
        // Switched off, or on, by somebody since: that is the newer choice for all of it.
        guard now.on == set.on, now.on else { return .newer }
        var back = now
        if was.effective.cpu != set.effective.cpu, now.cpu == set.cpu { back.cpu = was.effective.cpu }
        if was.effective.gpu != set.effective.gpu, now.gpu == set.gpu { back.gpu = was.effective.gpu }
        guard back != now else { return .newer }
        back.linked = now.linked && back.cpu == back.gpu
        return .back(.levels(back))
    }
}

/// “Undo your last changes”: understood without a model, so that it also works when none is loaded.
public enum AssistantCommand: Equatable, Sendable {
    case undoLast, undoAll
    public static func read(_ text: String) -> AssistantCommand? {
        let t = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard t.count <= 80, t.range(of: #"^(please |can you |could you )?(undo|revert|take back|roll back)\b"#, options: .regularExpression) != nil else { return nil }
        // Something particular was named: that is for the model.
        guard t.range(of: #"\b(cpu|gpu|fans?|memory|batter\w*|charg\w*|goal|profile|optimi[sz]e|bright\w*|awake)\b"#, options: .regularExpression) == nil else { return nil }
        return t.range(of: #"\b(all|everything|every)\b"#, options: .regularExpression) != nil ? .undoAll : .undoLast
    }
}
