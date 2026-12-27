// Coordinator.swift — the ONE writer. Every change to the Mac (menu, window, CLI, schedules,
// helper restart) goes through here, so that "Off" can be a tested invariant:
//
//   after turnOff(), nothing this app wrote is still in force, except items that are
//   explicitly reported as "restore pending" — and a value the person changed themselves
//   is never overwritten.
//
// Rules implemented here:
//   • Sessions carry a generation number. Off bumps it. A write that carries an old
//     generation is refused, and a write that was already in flight is undone the moment it lands.
//   • The original value is captured once, before the first write, and kept until release.
//   • A journal record is saved BEFORE the hardware is touched (write-ahead).
//   • A write only counts after an independent read shows it.
//   • On restore, ownership is checked first: if the value no longer equals what we wrote,
//     someone else changed it and it is left alone.
import Foundation

public struct SessionToken: Equatable, Sendable {
    public let generation: UInt64
    public let id: UUID
}

public enum ApplyOutcome: Equatable, Sendable {
    case applied(ControlValue)
    case skipped(String)
    case refused(String)
    /// The session this request belongs to has ended (Off was pressed). Nothing is left applied.
    case stale
    case failed(String)
}

public enum RestoreOutcome: Equatable, Sendable {
    case restored(ControlValue)
    /// The person changed the value after we wrote it. Their value stays.
    case keptUserChange(ControlValue)
    case nothingOwned
    case pending(String)
}

public struct RestoreItem: Equatable, Sendable {
    public var key: FieldKey
    public var outcome: RestoreOutcome
}

public struct RestoreReport: Equatable, Sendable {
    public var items: [RestoreItem] = []
    public var pending: [RestoreItem] { items.filter { if case .pending = $0.outcome { return true }; return false } }
    /// The record of earlier changes cannot be read, so what may still need restoring is not known.
    public var journalUnreadable = false
    /// True only when reconciliation finished and nothing is left to repair.
    public var clean: Bool { pending.isEmpty && !journalUnreadable }
    /// What is left, for a sentence. Only meaningful when not `clean`.
    public var remaining: String {
        journalUnreadable ? "the record of earlier changes cannot be read, so check the energy mode in System Settings"
                          : "\(pending.count) setting(s) still need restoring"
    }
}

/// What happened to controls that belong together (`applyGroup`).
public struct GroupOutcome: Equatable, Sendable {
    public var outcomes: [FieldKey: ApplyOutcome] = [:]
    /// The member whose write did not take. nil = no write failed.
    public var failed: FieldKey?
    /// The other members that were given back because of it.
    public var rolledBack: [RestoreItem] = []
}

public enum FieldState: String, Codable, Sendable {
    case managedByMacOS, applied, userOverride, restorePending
}

public struct FieldStatus: Codable, Equatable, Sendable {
    public var key: FieldKey
    public var title: String
    public var unit: String
    public var capability: Capability
    public var method: String
    public var original: ControlValue?
    public var requested: ControlValue?
    public var applied: ControlValue?
    public var state: FieldState
    public var note: String
    public var lastCheck: Date?
    /// The person switched this one control off; nil from a helper that has no such switch.
    public var switchedOff: Bool? = nil
}

public struct CoreEvent: Codable, Equatable, Sendable {
    public var time: Date
    public var key: FieldKey?
    public var text: String
    public init(time: Date, key: FieldKey?, text: String) { self.time = time; self.key = key; self.text = text }
}

/// The controls PerfLimiter was told to leave alone, one by one. Normally only in memory; saved with the
/// limits when those come back after a restart, so that they do not bring these controls back too.
public struct ControlChoices: Codable, Equatable, Sendable {
    public struct TakenBack: Codable, Equatable, Sendable {
        public var key: FieldKey, why: String
        public init(key: FieldKey, why: String) { self.key = key; self.why = why }
    }
    public var switchedOff: [FieldKey] = []
    public var takenBack: [TakenBack] = []
    public init(switchedOff: [FieldKey] = [], takenBack: [TakenBack] = []) { self.switchedOff = switchedOff; self.takenBack = takenBack }
}

public final class ControlCoordinator {
    public enum Mode: String, Codable, Sendable { case disabled, monitoring, managing, restoring, recoveryPending }

    /// How often one unfinished restore is tried without anyone asking. After that it stays
    /// recorded and waits for a person (Retry, Off, keep the current setting) or the next launch.
    public static let automaticRetryLimit = 12
    /// A control marked `restoreLast` (a held fan) is never left alone for good: past the limit it
    /// is still asked, this far apart.
    public static let slowRetrySeconds: TimeInterval = 60

    private let stateLock = NSLock()      // generation, mode, journal file (short critical sections)
    private let writer = NSLock()         // serializes every hardware operation
    private let eventLock = NSLock()
    private var adapters: [FieldKey: ControlAdapter] = [:]
    private var order: [FieldKey] = []
    private let store: JournalStore
    private let clock: CoreClock
    private let log: (String) -> Void
    private var file = JournalFile()
    private var _mode: Mode = .monitoring
    /// Fields the person took back. Not managed again until they resume them (or after Off).
    private var suspended: [FieldKey: String] = [:]
    /// Switched off one by one by the person. Unlike `suspended`, a new request does not clear it.
    private var switchedOff: Set<FieldKey> = []
    private var _events: [CoreEvent] = []
    private var journalHealthy = true

    public init(adapters: [ControlAdapter], store: JournalStore, clock: CoreClock = SystemClock(),
                log: @escaping (String) -> Void = { _ in }) {
        self.store = store; self.clock = clock; self.log = log
        for a in adapters { self.adapters[a.descriptor.key] = a; order.append(a.descriptor.key) }
    }

    // MARK: read-only state

    public var mode: Mode { stateLock.lock(); defer { stateLock.unlock() }; return _mode }
    public var generation: UInt64 { stateLock.lock(); defer { stateLock.unlock() }; return file.generation }
    public var intent: Intent { stateLock.lock(); defer { stateLock.unlock() }; return file.intent }
    public var records: [JournalRecord] { stateLock.lock(); defer { stateLock.unlock() }; return file.records }
    /// Changes this app made that are still in force or still need repair.
    public var ownedCount: Int { records.count }
    public var journalIsHealthy: Bool { stateLock.lock(); defer { stateLock.unlock() }; return journalHealthy }
    public var events: [CoreEvent] { eventLock.lock(); defer { eventLock.unlock() }; return _events }
    public func isCurrent(_ t: SessionToken) -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return _mode == .managing && t.generation == file.generation && t.id == file.session
    }

    public func addAdapter(_ a: ControlAdapter) {
        writer.lock(); defer { writer.unlock() }
        stateLock.lock(); defer { stateLock.unlock() }
        if adapters[a.descriptor.key] == nil { order.append(a.descriptor.key) }
        adapters[a.descriptor.key] = a
    }

    // MARK: lifecycle

    /// Call once at launch, before anything else. Old changes are reconciled BEFORE any new
    /// baseline can be taken. With `adopt: true` (an explicit "resume after restart" choice and a
    /// previous session that was never switched off) changes that are provably still ours are
    /// kept, with their ORIGINAL baseline; everything else is restored or reported.
    @discardableResult
    public func start(adopt: Bool = false) -> RestoreReport {
        writer.lock(); defer { writer.unlock() }
        var report = RestoreReport()
        stateLock.lock()
        do { if let f = try store.load() { file = f } }
        catch { journalHealthy = false; note(nil, "The change journal could not be read (\(error)). Nothing will be written until it is repaired.") }
        // A new generation at every launch: a callback from a previous process can never match.
        file.generation += 1
        let previousIntent = file.intent
        for i in file.records.indices { file.records[i].attempts = 0 }        // a new launch is a new chance
        let leftovers = file.records
        stateLock.unlock()

        let keep = adopt && previousIntent == .managing
        for rec in leftovers.reversed() {
            if keep, rec.phase == .applied, let ad = adapters[rec.key], let cur = try? ad.readBack(),
               let applied = rec.applied, ad.classifyDrift(applied: applied, current: cur) == .none {
                continue                                    // still ours, original baseline kept
            }
            report.items.append(restoreLocked(rec))
        }
        stateLock.lock()
        let pending = file.records.contains { $0.phase != .applied } || !journalHealthy
        if file.records.isEmpty || !keep { file.intent = previousIntent == .disabled ? .disabled : .monitoring; file.session = nil }
        _mode = pending ? .recoveryPending : (file.intent == .disabled ? .disabled : .monitoring)
        report.journalUnreadable = !journalHealthy
        persistLocked()
        stateLock.unlock()
        return report
    }

    /// Starts a management session. Returns nil when the journal is unusable, or when
    /// `automatic` is true and a restore is still pending (an incomplete restore blocks
    /// automatic resumption; a person may still decide to manage again).
    public func beginSession(automatic: Bool = false) -> SessionToken? {
        stateLock.lock(); defer { stateLock.unlock() }
        guard journalHealthy else { return nil }
        if automatic && (_mode == .recoveryPending || file.intent == .disabled) { return nil }
        file.generation += 1
        let id = UUID()
        file.session = id
        file.intent = .managing
        _mode = .managing
        guard persistLocked() else { _mode = .monitoring; file.intent = .monitoring; file.session = nil; return nil }
        return SessionToken(generation: file.generation, id: id)
    }

    // MARK: writing

    public func apply(_ key: FieldKey, _ requested: ControlValue, token: SessionToken) -> ApplyOutcome {
        guard isCurrent(token) else { return .stale }
        writer.lock(); defer { writer.unlock() }
        // Off may have arrived while we waited for the writer.
        guard isCurrent(token) else { return .stale }
        guard let ad = adapters[key] else { return .refused("This control is not available on this Mac.") }
        if isSwitchedOff(key) { return .skipped(Self.switchedOffNote) }
        if let why = suspendedReason(key) { return .skipped(why) }
        if let why = holdBack?(key) {
            if let earlier = record(key) { _ = restoreLocked(earlier) }       // an earlier write is given back
            return .refused(why)
        }
        let cap = ad.probe()
        guard cap.isWritable else { return .refused("\(ad.descriptor.title) is \(cap.rawValue) here.") }

        let existing = record(key)
        let baseline: Reading
        if let existing { baseline = existing.baseline }          // the original stays the original
        else {
            do { baseline = try ad.read() }
            catch { return .refused("The current value could not be read, so it could not be restored later (\(error)).") }
        }

        let expected: ControlValue
        switch ad.plan(requested, baseline: baseline) {
        case .refuse(let why): return .refused(why)
        case .skip(let why):
            if let existing { _ = restoreLocked(existing) }      // an older, stricter write is released
            return .skipped(why)
        case .write(let e): expected = e
        }
        if let existing, existing.phase == .applied, let was = existing.applied, ad.matches(was, expected) {
            return .applied(was)                                  // already there; nothing to write
        }

        // Write-ahead: the record is on disk before the hardware is touched.
        var rec = existing ?? JournalRecord(txn: UUID(), session: token.id, generation: token.generation, key: key,
                                            baseline: baseline, requested: requested, expected: expected, applied: nil,
                                            phase: .intent, timestamp: clock.now)
        rec.txn = UUID(); rec.session = token.id; rec.generation = token.generation
        rec.requested = requested; rec.expected = expected; rec.phase = .intent; rec.timestamp = clock.now
        rec.attempts = 0; rec.reason = nil
        let previousApplied = existing?.applied
        guard put(rec) else { return .failed("The change journal could not be saved; nothing was changed.") }

        do { try ad.apply(expected) }
        catch {
            // The write may or may not have reached the hardware: reconcile instead of guessing.
            rec.applied = previousApplied
            let item = restoreLocked(rec, mayHaveWritten: expected)
            return .failed("\(error)" + (item.outcome.isPending ? " — restore pending." : ""))
        }

        // Off pressed while the write was in flight: the write is ours, so undo it now.
        guard isCurrent(token) else {
            rec.applied = expected; rec.phase = .applied
            _ = put(rec)
            _ = restoreLocked(rec)
            note(key, "A change that was still in flight when you turned PerfLimiter off was undone.")
            return .stale
        }

        // A successful call is not proof. Read it back.
        if let seen = verify(ad, wants: { ad.matches($0.value, expected) }) {
            rec.applied = seen.value; rec.phase = .applied; rec.lastCheck = clock.now; rec.possiblyWritten = nil
            _ = put(rec)
            return .applied(seen.value)
        }
        rec.applied = previousApplied; rec.phase = .intent
        let item = restoreLocked(rec, mayHaveWritten: expected)
        return .failed("The change did not show up in a fresh read and was rolled back" + (item.outcome.isPending ? " — restore pending." : "."))
    }

    /// Controls that only make sense together, such as Low Power Mode on the power adapter and on
    /// battery. If the write to one does not take, the others are given back too, newest first.
    /// A member this Mac does not offer (refused: nothing was attempted) or the person took back
    /// (skipped) is not a failure.
    public func applyGroup(_ keys: [FieldKey], _ requested: ControlValue, token: SessionToken) -> GroupOutcome {
        var out = GroupOutcome()
        for key in keys {
            let o = apply(key, requested, token: token)
            out.outcomes[key] = o
            switch o {
            case .applied, .skipped, .refused: continue
            case .stale: return out                     // Off is giving everything back
            case .failed:
                out.failed = key
                writer.lock(); defer { writer.unlock() }
                // Not `releaseField`: that would also forget which members the person took back.
                out.rolledBack = keys.reversed().filter { $0 != key }.compactMap { record($0).map { restoreLocked($0) } }
                return out
            }
        }
        return out
    }

    /// What is held now, by control. Taken before a set of writes that belong together.
    public func heldValues() -> [FieldKey: ControlValue] {
        Dictionary(records.filter { $0.phase == .applied }.compactMap { r in r.applied.map { (r.key, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    /// One of those writes did not take: give back, newest first, whatever this set newly wrote or
    /// changed since `before`. What was already held with the same value stays.
    @discardableResult
    public func undo(_ keys: [FieldKey], changedSince before: [FieldKey: ControlValue]) -> [RestoreItem] {
        writer.lock(); defer { writer.unlock() }
        return keys.reversed().compactMap { key in
            guard let rec = record(key), rec.phase == .applied, rec.applied != before[key] else { return nil }
            return restoreLocked(rec)
        }
    }

    /// One control's own switch turned off, or its Reset button.
    /// `keepingChoice` is for a release nobody asked for just now (an automatic request that does not
    /// need this control): a control the person took back stays theirs.
    @discardableResult
    public func releaseField(_ key: FieldKey, keepingChoice: Bool = false) -> RestoreItem {
        writer.lock(); defer { writer.unlock() }
        if !keepingChoice { stateLock.lock(); suspended[key] = nil; stateLock.unlock() }
        guard let rec = record(key) else { return RestoreItem(key: key, outcome: .nothingOwned) }
        return restoreLocked(rec)
    }

    public static let switchedOffNote = "You switched this control off. PerfLimiter leaves it alone until you switch it on or turn everything off."

    /// One control's own switch. Off gives the original value back and keeps PerfLimiter away from
    /// it; on lets the next request manage it again.
    @discardableResult
    public func setSwitch(_ key: FieldKey, on: Bool) -> RestoreItem? {
        stateLock.lock(); if on { switchedOff.remove(key); suspended[key] = nil } else { switchedOff.insert(key) }; stateLock.unlock()
        return on ? nil : releaseField(key)
    }
    public func isSwitchedOff(_ key: FieldKey) -> Bool { stateLock.lock(); defer { stateLock.unlock() }; return switchedOff.contains(key) }

    /// What the person switched off or took back, for limits that come back after a restart.
    public var choices: ControlChoices {
        stateLock.lock(); defer { stateLock.unlock() }
        return ControlChoices(switchedOff: switchedOff.sorted { $0.description < $1.description },
                              takenBack: suspended.map { .init(key: $0.key, why: $0.value) }.sorted { $0.key.description < $1.key.description })
    }
    /// Call before anything is written in the resumed session.
    public func adopt(_ c: ControlChoices) {
        stateLock.lock(); defer { stateLock.unlock() }
        switchedOff.formUnion(c.switchedOff)
        for t in c.takenBack { suspended[t.key] = t.why }
    }

    /// The person wants PerfLimiter to manage a field again after taking it back.
    public func resume(_ key: FieldKey) { stateLock.lock(); suspended[key] = nil; stateLock.unlock() }
    /// A reason not to write a control at all right now (OSGate). Restores never ask.
    public var holdBack: ((FieldKey) -> String?)?

    /// Periodic check while managing. Detects a manual change (the person wins, immediately)
    /// and re-asserts only where macOS itself is known to move the value.
    @discardableResult
    public func observe(reassert: Bool = true) -> [CoreEvent] {
        writer.lock(); defer { writer.unlock() }
        var out: [CoreEvent] = []
        guard mode == .managing else { return out }
        for var rec in records where rec.phase == .applied {
            guard let ad = adapters[rec.key], let applied = rec.applied, let cur = try? ad.readBack() else { continue }
            switch ad.classifyDrift(applied: applied, current: cur) {
            case .none:
                rec.lastCheck = clock.now; _ = put(rec, persist: false)
            case .systemAdaptation:
                guard reassert else { rec.lastCheck = clock.now; _ = put(rec, persist: false); break }
                do {
                    try ad.apply(rec.expected)
                    rec.lastCheck = clock.now; _ = put(rec, persist: false)
                } catch {
                    // It could not be put back, so it must not go on looking applied: give it
                    // back properly and say why.
                    let item = restoreLocked(rec, mayHaveWritten: rec.expected)
                    let why = "\(ad.descriptor.title) could not be set again (\(error)). PerfLimiter stopped managing it"
                        + (item.outcome.isPending ? "; giving it back is still pending." : ".")
                    stateLock.lock(); suspended[rec.key] = why; stateLock.unlock()
                    out.append(note(rec.key, why))
                }
            case .userOverride, .ambiguous:
                drop(rec.key)
                let why = cur.value == .systemManaged
                    ? "\(ad.descriptor.title) was handed back to macOS from outside PerfLimiter. PerfLimiter stopped managing it and will not put it back."
                    : "You changed \(ad.descriptor.title) to \(cur.value)\(ad.descriptor.unit). PerfLimiter stopped managing it and will leave it as it is."
                stateLock.lock(); suspended[rec.key] = why; stateLock.unlock()
                out.append(note(rec.key, why))
            }
        }
        return out
    }

    // MARK: off

    /// The instant part of Off: no new write can start, every outstanding token is dead, and the
    /// decision is on disk before any restoration is attempted.
    public func invalidate(to intent: Intent = .monitoring) {
        stateLock.lock(); defer { stateLock.unlock() }
        file.generation += 1
        file.session = nil
        file.intent = intent
        _mode = .restoring
        persistLocked()
    }

    /// Stop managing, give back every owned change, verify each one. Idempotent.
    @discardableResult
    /// `keepingChoices` is for a release nobody asked for (an automatic profile going back to "off"):
    /// what the person switched off or took back stays that way.
    public func turnOff(reason: String, to intent: Intent = .monitoring, keepingChoices: Bool = false) -> RestoreReport {
        invalidate(to: intent)
        writer.lock(); defer { writer.unlock() }
        var report = RestoreReport()
        for rec in restoreOrder() { report.items.append(restoreLocked(rec)) }
        stateLock.lock()
        if !keepingChoices { suspended.removeAll(); switchedOff.removeAll() }
        _mode = file.records.isEmpty && journalHealthy ? (intent == .disabled ? .disabled : .monitoring) : .recoveryPending
        report.journalUnreadable = !journalHealthy
        persistLocked()
        stateLock.unlock()
        note(nil, report.clean ? "Off (\(reason)): macOS manages everything again."
                               : "Off (\(reason)): \(report.remaining).")
        return report
    }

    /// Try the unfinished restores again (Retry button, a display that came back, next launch).
    /// With `automatic` (the helper's timer) a restore that has had its tries is not attempted
    /// again, but it is still reported as pending.
    @discardableResult
    ///
    /// While a session is running only the unfinished restores are tried again: a control that
    /// could not be given back must not have to wait for Off while the other controls stay on.
    public func retryPending(automatic: Bool = false) -> RestoreReport {
        writer.lock(); defer { writer.unlock() }
        var report = RestoreReport()
        func retry(_ rec: JournalRecord) {
            var rec = rec
            if !automatic { rec.attempts = 0 }          // the person asked: a fresh set of tries
            else if rec.phase == .restorePending, !dueForRetry(rec) {
                report.items.append(RestoreItem(key: rec.key, outcome: .pending(rec.reason ?? "Waiting for Retry.")))
                return
            }
            report.items.append(restoreLocked(rec))
        }
        guard mode != .managing else {
            for rec in records.reversed() where rec.phase == .restorePending { retry(rec) }
            return report
        }
        for rec in restoreOrder() { retry(rec) }
        stateLock.lock()
        if file.records.isEmpty, journalHealthy, _mode == .recoveryPending { _mode = file.intent == .disabled ? .disabled : .monitoring }
        report.journalUnreadable = !journalHealthy
        persistLocked()
        stateLock.unlock()
        return report
    }

    /// The person decides to stop waiting for an ambiguous restore. Their current setting is
    /// kept exactly as it is; nothing is written. A control that was set again meanwhile is not waiting
    /// any more: its record stays, or Off would no longer know about it.
    public func giveUp(_ key: FieldKey) {
        writer.lock(); defer { writer.unlock() }
        guard record(key)?.phase != .applied else { return }
        drop(key)
        stateLock.lock()
        if file.records.isEmpty, journalHealthy, _mode == .recoveryPending { _mode = file.intent == .disabled ? .disabled : .monitoring }
        persistLocked()
        stateLock.unlock()
        note(key, "Restore abandoned at your request; the current setting was left untouched.")
    }

    // MARK: status

    public func status() -> [FieldStatus] {
        stateLock.lock(); let recs = file.records; let sus = suspended; let off = switchedOff; let keys = order; stateLock.unlock()
        return keys.compactMap { k in
            guard let ad = adapters[k] else { return nil }
            let d = ad.descriptor, r = recs.first { $0.key == k }
            var st = FieldStatus(key: k, title: d.title, unit: d.unit, capability: ad.probe(), method: d.method,
                                 original: r?.baseline.value, requested: r?.requested, applied: r?.applied,
                                 state: .managedByMacOS, note: "", lastCheck: r?.lastCheck)
            if let r {
                st.state = r.phase == .applied ? .applied : .restorePending
                st.note = r.reason ?? ""
            } else if let why = sus[k] { st.state = .userOverride; st.note = why }
            st.switchedOff = off.contains(k)
            if off.contains(k), r == nil { st.note = Self.switchedOffNote }
            return st
        }
    }

    // MARK: internals (writer lock held)

    private func restoreLocked(_ rec: JournalRecord, mayHaveWritten: ControlValue? = nil) -> RestoreItem {
        var rec = rec
        // Second possible values of ours: a re-write that failed, or that we died during. Kept on the
        // record while nothing can be read, so that a later try still knows them.
        var maybe = rec.possiblyWritten ?? []
        for v in [mayHaveWritten, rec.phase == .intent ? rec.expected : nil].compactMap({ $0 }) where !maybe.contains(v) { maybe.append(v) }
        func pending(_ why: String) -> RestoreItem {
            rec.possiblyWritten = maybe.isEmpty ? nil : maybe
            rec.phase = .restorePending; rec.attempts += 1; rec.lastCheck = clock.now
            var why = why
            if rec.attempts >= Self.automaticRetryLimit, !(adapters[rec.key]?.descriptor.restoreLast ?? false) {
                why += " PerfLimiter has stopped trying by itself: press Retry, or choose to keep the current setting."
            }
            rec.reason = why
            _ = put(rec)
            note(rec.key, "Restore pending for \(rec.key): \(why)")
            return RestoreItem(key: rec.key, outcome: .pending(why))
        }
        guard let ad = adapters[rec.key] else { return pending("The device this setting belongs to is not connected.") }
        let cur: Reading
        do { cur = try ad.readBack() } catch { return pending("The current value could not be read (\(error)).") }

        // What would our write look like? (verified value, or the intended one if we died mid-write)
        let ours = rec.applied ?? maybe.last
        if rec.applied == nil, ad.isReleased(current: cur, baseline: rec.baseline.value, applied: nil),
           !maybe.contains(where: { ad.matches(cur.value, $0) }) {
            drop(rec.key)                                         // the write never landed
            return RestoreItem(key: rec.key, outcome: .nothingOwned)
        }
        if let ours {
            var drift = ad.classifyDrift(applied: ours, current: cur)
            if drift != .none, let alt = maybe.first(where: { ad.matches(cur.value, $0) }) {
                drift = .none
                rec.applied = alt                                 // it is what is there: a later try must know it
            }
            if drift == .userOverride || drift == .ambiguous {
                drop(rec.key)                                     // not ours any more: their value stays
                note(rec.key, "\(ad.descriptor.title) was changed after PerfLimiter set it; it was left at \(cur.value)\(ad.descriptor.unit).")
                return RestoreItem(key: rec.key, outcome: .keptUserChange(cur.value))
            }
            // Half a write of ours (a fan forced, but at another speed) is remembered as it is.
            if drift == .none, cur.value != .systemManaged, !maybe.contains(where: { ad.matches(cur.value, $0) }) {
                if rec.applied == nil { maybe.insert(cur.value, at: 0) } else if !maybe.isEmpty { rec.applied = cur.value }
            }
        }
        if rec.applied != nil { maybe = [] }                      // it was read: nothing else can be ours
        do { try ad.release(to: rec.baseline.value) }
        catch { return pending("Restoring failed (\(error)).") }
        let base = rec.baseline.value, applied = rec.applied
        guard let seen = verify(ad, wants: { ad.isReleased(current: $0, baseline: base, applied: applied ?? ours) }) else {
            return pending("The original value was written but a fresh read does not show it yet.")
        }
        drop(rec.key)
        return RestoreItem(key: rec.key, outcome: .restored(seen.value))
    }

    private func dueForRetry(_ rec: JournalRecord) -> Bool {
        if rec.attempts < Self.automaticRetryLimit { return true }
        guard adapters[rec.key]?.descriptor.restoreLast == true else { return false }
        return clock.now.timeIntervalSince(rec.lastCheck ?? .distantPast) >= Self.slowRetrySeconds
    }

    /// Newest first, but controls that are slow to give back come after the quick ones.
    private func restoreOrder() -> [JournalRecord] {
        let recs = Array(records.reversed())
        func slow(_ r: JournalRecord) -> Bool { adapters[r.key]?.descriptor.restoreLast ?? false }
        return recs.filter { !slow($0) } + recs.filter(slow)
    }

    private func verify(_ ad: ControlAdapter, wants: (Reading) -> Bool) -> Reading? {
        let n = max(ad.descriptor.verifyAttempts, 1)
        for i in 0..<n {
            if let r = try? ad.readBack(), wants(r) { return r }
            if i < n - 1 { clock.sleep(ad.descriptor.verifyDeadline / Double(n)) }
        }
        return nil
    }

    private func record(_ key: FieldKey) -> JournalRecord? {
        stateLock.lock(); defer { stateLock.unlock() }
        return file.records.first { $0.key == key }
    }
    private func suspendedReason(_ key: FieldKey) -> String? {
        stateLock.lock(); defer { stateLock.unlock() }
        return suspended[key]
    }
    @discardableResult
    private func put(_ rec: JournalRecord, persist: Bool = true) -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        let old = file.records
        if let i = file.records.firstIndex(where: { $0.key == rec.key }) { file.records[i] = rec } else { file.records.append(rec) }
        guard persist else { return true }
        if persistLocked() { return true }
        if rec.phase == .intent { file.records = old }             // nothing was written yet: forget the intent
        return false
    }
    private func drop(_ key: FieldKey) {
        stateLock.lock(); defer { stateLock.unlock() }
        file.records.removeAll { $0.key == key }
        persistLocked()
    }
    @discardableResult
    private func persistLocked() -> Bool {
        // An unreadable journal is never overwritten: it may describe changes that still need undoing.
        guard journalHealthy else { return false }
        file.updated = clock.now
        do { try store.save(file); return true }
        catch { log("journal save failed: \(error)"); return false }
    }
    @discardableResult
    private func note(_ key: FieldKey?, _ text: String) -> CoreEvent {
        let e = CoreEvent(time: clock.now, key: key, text: text)
        eventLock.lock()
        _events.append(e); if _events.count > 200 { _events.removeFirst(_events.count - 200) }
        eventLock.unlock()
        log(text)
        return e
    }
}

public extension RestoreOutcome {
    var isPending: Bool { if case .pending = self { return true }; return false }
}
