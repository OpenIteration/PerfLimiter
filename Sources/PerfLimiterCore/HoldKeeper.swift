// HoldKeeper.swift: the only code that pauses a process or lets it go on.
//
// Rules, each with a test:
//   • Written down first. A process may be paused only after a checked record of it is on disk
//     and the watchdog has answered. If either fails, everything held is released and nothing
//     new is paused.
//   • Only its own pauses. A process found stopped before PerfLimiter paused it was stopped by
//     something else (a debugger, a person): it is left alone, and never resumed by us.
//   • Same life. Identity is checked right before every action. What remains is the gap between
//     that check and the signal, a few microseconds in which macOS would have to end the process
//     and give its number to a new one.
//   • Release is final. After `releaseAll` a late pause finds nothing admitted and does nothing.
//   • Passed on, taken back. macOS hands background priority to whatever a process starts, so
//     what was started by a confined process is found, written down and given normal priority
//     again with it. One whose parent exits between two looks and leaves its group is missed.
//   • Never a shell's job. A shell takes a pause of what it is waiting on for Ctrl-Z and moves on,
//     so such a process is left running (`JobControl`). Asked again right before every pause.
import Foundation

public enum ProcessLook: Sendable, Equatable { case gone, running, stopped }

public protocol ProcessActuator: AnyObject {
    func look(_ id: ProcessIdentity) -> ProcessLook
    func pause(_ pid: Int32) -> Bool
    func resume(_ pid: Int32) -> Bool
    /// Background priority (efficiency cores). Returns false when it was not changed.
    func setBackground(_ pid: Int32, _ on: Bool) -> Bool
    func isBackground(_ pid: Int32) -> Bool
    /// A shell watches this process with job control (see `JobControl`).
    func watchedByShell(_ pid: Int32) -> Bool
    /// What `roots` started, and what those started, as far as macOS still shows it.
    func offspring(of roots: Set<ProcessIdentity>) -> [Offspring]
}

public struct Offspring: Sendable, Equatable {
    public var id: ProcessIdentity
    /// Has background priority that another process can take back.
    public var background: Bool
    public init(id: ProcessIdentity, background: Bool) { self.id = id; self.background = background }
}

/// Who would notice a pause. A shell hears when a process it started is stopped: it prints
/// "suspended", runs the next command and keeps the terminal, so Ctrl-C no longer reaches it.
public enum JobControl {
    public static let noTerminal = UInt32.max
    /// `terminal`, `group` and `foreground` are the process's controlling terminal, process group
    /// and that terminal's foreground group; `parent` is nil when the parent cannot be read.
    public static func watched(terminal: UInt32, group: UInt32, foreground: UInt32, parent: (terminal: UInt32, group: UInt32)?) -> Bool {
        if terminal == noTerminal { return false }
        if group == foreground { return true }              // in front: the shell, or a script, waits for it
        guard let parent else { return true }               // not known: leave it running
        return parent.terminal == terminal && parent.group != group         // a shell's own background job
    }
}

public struct HoldEntry: Hashable, Codable, Sendable {
    public var id: ProcessIdentity
    /// PerfLimiter gave it background priority (and has to take that back).
    public var background: Bool
    /// Only inherited that priority: PerfLimiter never paused it.
    public var heir: Bool
    public init(id: ProcessIdentity, background: Bool = false, heir: Bool = false) { self.id = id; self.background = background; self.heir = heir }
}

public protocol HoldLedger: AnyObject {
    /// True only when the record is safely on disk.
    func write(_ entries: [HoldEntry]) -> Bool
    /// nil = there is a record but it cannot be read.
    func read() -> [HoldEntry]?
}

public final class HoldKeeper {
    private let lock = NSLock()
    private let actuator: ProcessActuator
    private let ledger: HoldLedger
    /// The watchdog lives and answers.
    private let guarded: () -> Bool
    private var admitted: [ProcessIdentity: HoldEntry] = [:]
    private var held: Set<ProcessIdentity> = []
    private var foreign: Set<ProcessIdentity> = []
    /// Started by a confined process, and in the background because of it.
    private var heirs: Set<ProcessIdentity> = []
    /// Started by it before it was confined, and in the background already: not ours to change.
    private var others: Set<ProcessIdentity> = []
    private var suspended = false
    private var _failure: String?

    public init(actuator: ProcessActuator, ledger: HoldLedger, guarded: @escaping () -> Bool) {
        self.actuator = actuator; self.ledger = ledger; self.guarded = guarded
    }

    /// Why nothing is being paused, or nil.
    public var failure: String? { lock.lock(); defer { lock.unlock() }; return _failure }
    public var heldNow: Set<ProcessIdentity> { lock.lock(); defer { lock.unlock() }; return held }
    public var admittedNow: Set<ProcessIdentity> { lock.lock(); defer { lock.unlock() }; return Set(admitted.keys) }
    /// Found stopped by something else.
    public var foreignNow: Set<ProcessIdentity> { lock.lock(); defer { lock.unlock() }; return foreign }

    /// Sets which processes may be paused from now on; everyone else is let go at once.
    /// Returns the ones that may be paused: empty when the safety record could not be made.
    @discardableResult
    public func admit(_ wanted: Set<ProcessIdentity>, background: Set<ProcessIdentity> = []) -> Set<ProcessIdentity> {
        lock.lock(); defer { lock.unlock() }
        let confined = confinedLocked()
        findHeirs(of: confined)                                                     // before any parent is let go
        for (id, e) in admitted where !wanted.contains(id) { letGo(id, e); admitted[id] = nil }
        foreign.formIntersection(wanted)
        for id in Array(foreign) where actuator.look(id) != .stopped { foreign.remove(id) }       // whoever stopped it let it go on
        if wanted.isEmpty { _failure = nil; freeHeirs(of: confined); if admitted.isEmpty { clearRecord() }; return [] }
        guard guarded() else { return fail("The safety watchdog is not running, so no app is slowed down.") }
        var next = admitted
        for id in wanted where next[id] == nil && !foreign.contains(id) {
            switch actuator.look(id) {
            case .gone: continue
            case .stopped: foreign.insert(id)
            case .running: next[id] = HoldEntry(id: id)
            }
        }
        // Intent first: background priority is noted before it is given.
        var toBackground: [ProcessIdentity] = []
        for id in next.keys where background.contains(id) && (next[id]!.background || heirs.contains(id) || !actuator.isBackground(id.pid)) {
            // Also when it was given before: the watchdog takes it back when the helper was silent, for example around sleep.
            next[id]!.background = true; toBackground.append(id)
        }
        // One look for all the newcomers: each look reads the whole process table, with paused apps waiting.
        let newcomers = Set(toBackground).subtracting(confined).subtracting(heirs)
        if !newcomers.isEmpty { others.formUnion(actuator.offspring(of: newcomers).filter { $0.background && !heirs.contains($0.id) }.map(\.id)) }
        heirs.subtract(toBackground)                                                // from here on it has its own entry
        var record = next
        for id in heirs {
            if record[id] == nil { record[id] = HoldEntry(id: id, background: true, heir: true) } else { record[id]!.background = true }
        }
        if record != recorded {
            guard ledger.write(record.values.sorted { $0.id.pid < $1.id.pid }) else { return fail("The safety record could not be written, so no app is slowed down.") }
            recorded = record
        }
        admitted = next; _failure = nil
        for id in toBackground where actuator.look(id) != .gone { _ = actuator.setBackground(id.pid, true) }
        for (id, e) in admitted where e.background && !background.contains(id) {
            if actuator.look(id) != .gone { _ = actuator.setBackground(id.pid, false) }
            admitted[id]!.background = false
        }
        if background.isEmpty { freeHeirs(of: confined) }                           // confinement is over
        else {
            let still = confinedLocked()
            if !confined.isSubset(of: still) { freeHeirs(of: confined.union(still), except: still) }
        }
        return Set(admitted.keys)
    }
    private var recorded: [ProcessIdentity: HoldEntry] = [:]

    /// Pauses a process that was admitted. False = left running.
    @discardableResult
    public func pause(_ id: ProcessIdentity) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !suspended, _failure == nil, let entry = admitted[id] else { return false }
        if held.contains(id) { return true }
        if actuator.watchedByShell(id.pid) { return false }         // `fg` can have happened since the plan
        switch actuator.look(id) {
        case .gone:                                                     // a confined one stays until the next plan, which
            if !entry.background { admitted[id] = nil }                 // still has to look for what it started
            return false
        case .stopped:                                                  // somebody else stopped it since
            foreign.insert(id); if entry.background { _ = actuator.setBackground(id.pid, false) }
            admitted[id] = nil; return false
        case .running:
            guard actuator.pause(id.pid) else { return false }
            held.insert(id); return true
        }
    }

    /// Lets everything PerfLimiter paused run on; it may be paused again.
    public func resumeAll() { lock.lock(); defer { lock.unlock() }; held = held.filter { !goOn($0) } }
    public func resume(_ id: ProcessIdentity) { lock.lock(); defer { lock.unlock() }; if held.contains(id), goOn(id) { held.remove(id) } }

    /// Ends all management. Returns the processes that could not be brought back.
    @discardableResult
    public func releaseAll() -> [ProcessIdentity] {
        lock.lock(); defer { lock.unlock() }
        return releaseLocked()
    }
    /// Sleep: let everything run and pause nothing until `false`.
    public func suspend(_ on: Bool) { lock.lock(); defer { lock.unlock() }; suspended = on; if on { held = held.filter { !goOn($0) } } }

    // MARK: inside the lock

    private func fail(_ why: String) -> Set<ProcessIdentity> { releaseLocked(); _failure = why; return [] }

    private func confinedLocked() -> Set<ProcessIdentity> { Set(admitted.values.filter(\.background).map(\.id)) }
    private func findHeirs(of confined: Set<ProcessIdentity>) {
        heirs = heirs.filter { actuator.look($0) != .gone }
        others = others.filter { actuator.look($0) != .gone }
        let from = confined.union(heirs)
        if from.isEmpty { return }
        for c in actuator.offspring(of: from) where c.background && !others.contains(c.id) && !confined.contains(c.id) { heirs.insert(c.id) }
    }
    /// Call after the parents have their normal priority again.
    private func freeHeirs(of confined: Set<ProcessIdentity>) {
        for _ in 0..<2 {                                        // the second look finds what started during the first
            findHeirs(of: confined)
            for id in heirs where actuator.look(id) != .gone { _ = actuator.setBackground(id.pid, false) }
        }
        heirs = []; others = []
    }

    /// Some are let go while others stay confined: only what the confined ones started keeps the priority.
    /// The record on disk still names the freed ones until the next plan, which is harmless.
    private func freeHeirs(of all: Set<ProcessIdentity>, except still: Set<ProcessIdentity>) {
        for _ in 0..<2 {
            findHeirs(of: all)
            if heirs.isEmpty { return }
            let stay = started(by: still, notThrough: all.subtracting(still))
            for id in heirs where !stay.contains(id) {
                if actuator.look(id) != .gone { _ = actuator.setBackground(id.pid, false) }
                heirs.remove(id)
            }
        }
    }

    /// What `confined` started, leaving out what came from a process in `freed`, unless another
    /// confined one lies between the two: the nearest of them above a process decides.
    private func started(by confined: Set<ProcessIdentity>, notThrough freed: Set<ProcessIdentity>) -> Set<ProcessIdentity> {
        func below(_ roots: Set<ProcessIdentity>) -> Set<ProcessIdentity> { Set(actuator.offspring(of: roots).map(\.id)) }
        var out: Set<ProcessIdentity> = [], roots = confined, cut = freed
        var reached = below(roots)
        while !roots.isEmpty {
            let underFreed = below(cut)
            out.formUnion(reached.subtracting(underFreed))
            let inner = roots.intersection(underFreed)              // confined, below a freed one: looked at again from there
            let innerReached = below(inner)
            let innerCut = cut.intersection(innerReached)
            if inner == roots, innerCut == cut { break }            // process groups can point in a circle
            roots = inner; cut = innerCut; reached = innerReached
        }
        return out
    }

    @discardableResult
    private func releaseLocked() -> [ProcessIdentity] {
        let mine = held                                                 // only what PerfLimiter itself paused is brought back
        let confined = confinedLocked()
        findHeirs(of: confined)
        for (id, e) in admitted { letGo(id, e) }
        for id in held { goOn(id) }                                     // never expected; never left behind
        freeHeirs(of: confined)
        admitted = [:]; held = []; foreign = []
        let stuck = mine.filter { actuator.look($0) == .stopped && !confirmRunning($0) }
        if stuck.isEmpty { clearRecord() } else { _ = ledger.write(stuck.map { HoldEntry(id: $0) }); recorded = Dictionary(uniqueKeysWithValues: stuck.map { ($0, HoldEntry(id: $0)) }) }
        return Array(stuck)
    }
    private func confirmRunning(_ id: ProcessIdentity) -> Bool {
        for _ in 0..<3 { _ = actuator.resume(id.pid); if actuator.look(id) != .stopped { return true } }
        return false
    }
    private func letGo(_ id: ProcessIdentity, _ e: HoldEntry) {
        if held.remove(id) != nil { goOn(id) }
        if e.background, actuator.look(id) != .gone { _ = actuator.setBackground(id.pid, false) }
    }
    /// False when macOS refused the signal; the process then stays on the list and is tried again.
    @discardableResult private func goOn(_ id: ProcessIdentity) -> Bool { actuator.look(id) == .gone || actuator.resume(id.pid) }
    private func clearRecord() { if !recorded.isEmpty, ledger.write([]) { recorded = [:] } }

    /// After a crash: resumes what the record names and is still stopped. The record is cleared
    /// only when nothing on it is still stopped. Anything not on the record is not touched.
    /// (A process that something else stopped while PerfLimiter was managing it cannot be told
    /// apart here; it is resumed rather than left frozen.)
    @discardableResult
    public static func recover(actuator: ProcessActuator, ledger: HoldLedger, clear: Bool = true) -> (resumed: Int, stuck: Int, readable: Bool) {
        guard let entries = ledger.read() else { return (0, 0, false) }
        var resumed = 0, stuck: [HoldEntry] = []
        for e in entries {
            let l = actuator.look(e.id)
            if l == .gone { continue }
            if e.background { _ = actuator.setBackground(e.id.pid, false) }
            guard l == .stopped, !e.heir else { continue }
            var ok = false
            for _ in 0..<3 where !ok { _ = actuator.resume(e.id.pid); ok = actuator.look(e.id) != .stopped }
            if ok { resumed += 1 } else { stuck.append(e) }
        }
        // What they started since the record was written has the same priority.
        for c in actuator.offspring(of: Set(entries.filter(\.background).map(\.id))) where c.background { _ = actuator.setBackground(c.id.pid, false) }
        if clear, !entries.isEmpty { _ = ledger.write(stuck) }
        return (resumed, stuck.count, true)
    }
}
