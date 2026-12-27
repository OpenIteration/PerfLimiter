// Recovery.swift: every change that is active now, and how to undo each one.
// Pure: it is told what the helper read back and what the app's own journal holds. It never says
// that nothing is changed while that is not known.
import Foundation

public struct RecoveryFacts: Sendable {
    public var helperInstalled = false
    public var helperAnswering = false
    /// The helper said that its journal cannot be read.
    public var recordUnreadable = false
    /// The helper's journal as it last reported it.
    public var helperFields: [FieldStatus] = []
    /// The app's own journal (the display).
    public var userFields: [FieldStatus] = []
    /// The CPU time budget is at work. It changes no stored setting, so it is in no journal.
    public var pausesApps = false
    public var appBudgets = 0
    public var optimizeOn = false
    public var sustainedPerformance = false
    public var extraBrightness = false
    public var resumeAfterRestart = false
    /// From the newest reading; empty or nil when there is none.
    public var fanRPM: [Double] = []
    public var gpuPowerW: Double? = nil
    /// Keep awake is holding the Mac out of idle sleep.
    public var keepAwake = false
    /// When this is looked at. Decides which readings are old.
    public var now = Date()
    /// When the helper last said what it does. What no journal shows is only as fresh as that.
    public var statusAt: Date?
    /// The helper was asked and its first answer is still on the way.
    public var asking = false
    /// False for a helper too old to list what it changed. What it does say is in `unlisted`.
    public var fieldsListed = true
    public var unlisted: [String] = []
    /// What is asked for now, applied or not. `applying`: it is being set at this moment.
    public var asked: [AskedControl] = []
    public var applying = false
    /// Why the limits ended without anyone pressing Off, and when.
    public var ended: EndReason?
    public var endedAt: Date?
    // What StopPreview needs to know about who asked for what.
    public var limitsOn = false
    public var fixedFans = false
    public var customGPUMemory = false
    /// The helper holds fans without limits (HelperStatus.fansAlone).
    public var fansAlone = true
    public var goal: GoalInForce?
    /// Profiles may switch themselves on.
    public var profilesChooseThemselves = false
    /// A calibration, a check of this Mac or a comparison is running.
    public var measuring = false
    public init() {}

    /// The helper is there and does not answer, which is more than being slow at launch.
    public var silent: Bool { helperInstalled && !helperAnswering && !asking }
}

public struct RecoveryItem: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        /// PerfLimiter holds it now.
        case held
        /// It could not be given back yet.
        case restorePending
        /// The person changed it, so PerfLimiter let go. There is nothing for PerfLimiter to undo.
        case leftToYou
        /// The helper reported it and has stopped answering since.
        case unknown
        /// It is asked for and not in force.
        case asked
        /// It ended by itself.
        case ended
    }
    public var id: String
    public var title: String
    public var state: State
    /// What it was and what it is.
    public var detail: String
    /// The way to undo it in PerfLimiter.
    public var undo: String
    /// The way without PerfLimiter's window, nil when there is nothing further to say.
    public var byHand: String?
    /// Set when "Retry" and "Leave it as it is" apply to this entry.
    public var field: FieldKey?
    public var lastCheck: Date?
    /// How far the request has come (MacState.swift).
    public var stage = ControlStage.verified
}

public struct Recovery: Equatable, Sendable {
    public var headline: String
    public var items: [RecoveryItem]
    public var notes: [String]

    public static func plan(_ f: RecoveryFacts) -> Recovery {
        let silent = f.helperInstalled && !f.helperAnswering
        var items: [RecoveryItem] = []
        if f.helperInstalled {
            for s in f.helperFields where s.state != .managedByMacOS { items.append(item(s, facts: f, unknown: silent)) }
        }
        for s in f.userFields where s.state != .managedByMacOS { items.append(item(s, facts: f, unknown: false)) }

        // The app knows its own controls at any time. What the helper does without a journal is only as
        // fresh as its last answer.
        let said: ControlStage = f.statusAt.map { f.now.timeIntervalSince($0) <= ControlStage.freshSeconds } == true ? .verified : .applied
        func other(_ id: String, _ title: String, _ detail: String, undo: String, byHand: String? = nil, fromHelper: Bool = false) {
            let unknown = fromHelper && silent
            items.append(RecoveryItem(id: id, title: title, state: unknown ? .unknown : .held, detail: detail, undo: undo, byHand: byHand, stage: unknown ? .unknown : fromHelper ? said : .verified))
        }
        if f.sustainedPerformance {
            // It is the energy mode, so it has come as far as that has.
            let missing = f.asked.first { $0.field == "power.mode" }
            let modes = f.helperFields.filter { $0.key.field == "power.mode" && $0.state == .applied }.compactMap { ControlStage.of($0, now: f.now, answering: true) }
            other("sustained", "Sustained performance", missing.map { "Switched on, but no reading shows \($0.title) \($0.value)." + (f.applying ? " It is being set now." : "") }
                  ?? "Switched on. The settings it holds are listed by themselves.",
                  undo: "Switch Sustained performance off, or press Restore everything.", fromHelper: true)
            if !silent {
                if missing != nil { items[items.count - 1].stage = .requested; items[items.count - 1].state = .asked }
                else if !modes.isEmpty { items[items.count - 1].stage = modes.contains(.applied) ? .applied : .verified }
            }
        }
        if f.optimizeOn {
            other("optimize", "Optimize", "Running: it changes the controls you allowed as conditions change.",
                  undo: "Press “Turn off & restore” on the Optimize page, or press Restore everything.")
        }
        if f.pausesApps {
            other("cpu.budget", "CPU time budget", "Busy apps are paused and resumed many times a second, and may have background priority.",
                  undo: "Set the CPU slider to 100 %, switch Limit performance off, or press Restore everything.",
                  byHand: "Run “plctl off” in Terminal. If the helper stops, a separate watchdog resumes paused apps.", fromHelper: true)
        }
        if f.appBudgets > 0 {
            other("apps", f.appBudgets == 1 ? "1 app budget" : "\(f.appBudgets) app budgets", "Those apps are paused and resumed to stay inside their budget.",
                  undo: "Release each budget in Apps, or press Restore everything. A budget also ends when PerfLimiter quits.",
                  byHand: "Run “plctl off” in Terminal.", fromHelper: true)
        }
        if f.extraBrightness {
            other("brightness.extra", "Extra brightness", "The built-in display is brighter than the usual maximum.",
                  undo: "Switch Extra brightness off, or press Restore everything. It also ends when PerfLimiter quits.")
        }

        if f.keepAwake {
            other("keep.awake", "Keep awake", "The Mac does not sleep because it is idle.",
                  undo: "End it in the panel or under Settings → General, or press Restore everything. It also ends when PerfLimiter quits.")
        }

        if f.helperInstalled, !f.fieldsListed {
            for t in f.unlisted {
                other("unlisted." + t, t, "This helper does not say what it was before.", undo: "Press Restore everything.", byHand: "Run “plctl off” in Terminal.", fromHelper: true)
                items[items.count - 1].stage = silent ? .unknown : .applied
            }
        }
        if !silent {
            for a in f.asked where !(f.sustainedPerformance && a.field == "power.mode") && !items.contains(where: { $0.id == a.field || $0.id.hasPrefix(a.field + "[") }) { items.append(asked(a, f)) }
        }
        if let why = f.ended, !f.limitsOn, !silent {
            let at = f.endedAt.map { "At \($0.formatted(date: .omitted, time: .shortened)). " } ?? ""
            let left = items.contains { [.restorePending, .held].contains($0.state) }
            let undo = left ? "What is still waiting or held is listed above."
                : f.recordUnreadable ? "Whether everything is back is not known: the helper’s record cannot be read."
                : "Nothing to undo. Switch Limit performance on again when you want it."
            items.append(RecoveryItem(id: "ended", title: "Limits", state: .ended, detail: at + why.words, undo: undo,
                                      lastCheck: f.endedAt, stage: .expired))
        }

        var notes: [String] = []
        if silent, f.asking {
            notes.append("Asking the helper. What it holds is not known until it answers.")
        } else if silent {
            notes.append("The helper is not answering, so what it holds now is not known. Open Settings → Helper.")
        }
        let tooOld = f.helperInstalled && !silent && !f.fieldsListed
        if tooOld { notes.append("This helper is too old to list each change. Update it in Settings → Helper.") }
        let unknownChanges = f.helperInstalled && f.recordUnreadable
        if unknownChanges {
            notes.append("The helper’s record of earlier changes cannot be read, so a setting may still be changed. Check the energy mode in System Settings → Battery (on a desktop Mac: Energy). Uninstalling the helper says which file is damaged.")
        }
        if f.resumeAfterRestart {
            notes.append("“Resume limits after a normal restart” is on: limits that are on can come back after a restart. Restore everything ends them.")
        }

        let pending = items.filter { $0.state == .restorePending }.count
        let active = items.filter { $0.state == .held }.count
        let headline: String
        if silent, f.asking { headline = "Asking the helper…" }
        else if silent || unknownChanges || tooOld { headline = "What is changed now is not fully known" }
        else if pending > 0 { headline = pending == 1 ? "1 setting is waiting to be given back" : "\(pending) settings are waiting to be given back" }
        else if active > 0 { headline = active == 1 ? "1 change is active" : "\(active) changes are active" }
        else { headline = "PerfLimiter holds nothing" }
        // What could not be given back comes first.
        let order: [RecoveryItem.State] = [.restorePending, .unknown, .held, .asked, .leftToYou, .ended]
        items = order.flatMap { s in items.filter { $0.state == s } }
        return Recovery(headline: headline, items: items, notes: notes)
    }

    private static func asked(_ a: AskedControl, _ f: RecoveryFacts) -> RecoveryItem {
        let own = f.helperFields.first { $0.key.field == a.field }
        let why = f.applying ? "It is being set now."
            : own?.switchedOff == true ? "You switched this control off under “What PerfLimiter has changed”."
            : "No reading shows it, so it does not count as set."
        return RecoveryItem(id: "asked." + a.field, title: a.title, state: .asked, detail: "Asked for: \(a.value). \(why)",
                            undo: "Nothing is changed by it. \(how(FieldKey(a.field)).undo)", stage: .requested)
    }

    private static func item(_ s: FieldStatus, facts f: RecoveryFacts, unknown: Bool) -> RecoveryItem {
        let was = s.original.map { value($0, s) }, now = s.applied.map { value($0, s) }
        var parts: [String] = []
        if let was { parts.append("Before: \(was)") }
        if let now { parts.append("set by PerfLimiter: \(now)") }
        if s.key.field == "gpu.cap", let w = f.gpuPowerW { parts.append(String(format: "the GPU draws %.0f W now", w)) }
        if s.key.field == "fan.speed", let i = Int(s.key.scope), f.fanRPM.indices.contains(i) { parts.append(String(format: "this fan turns at %.0f rpm now", f.fanRPM[i])) }
        var detail = parts.joined(separator: " · ")
        var steps = how(s.key)
        let state: RecoveryItem.State
        switch s.state {
        case .userOverride:
            state = .leftToYou
            detail = "You or another app changed it, so PerfLimiter left it alone."
            steps = ("Nothing to undo in PerfLimiter. Set it where you changed it.", nil)
        case .restorePending:
            state = unknown ? .unknown : .restorePending
            if !s.note.isEmpty { detail = detail.isEmpty ? s.note : detail + " · " + s.note }
            steps.undo = unknown ? "When the helper answers again, press Retry."
                : "Press Retry. “Leave it as it is” stops trying and keeps the setting as it is now."
        case .applied, .managedByMacOS:
            state = unknown ? .unknown : .held
        }
        let retryable = s.state == .restorePending && !unknown
        return RecoveryItem(id: s.key.description, title: s.title, state: state, detail: detail, undo: steps.undo, byHand: steps.byHand,
                            field: retryable ? s.key : nil, lastCheck: s.lastCheck, stage: ControlStage.of(s, now: f.now, answering: !unknown) ?? .verified)
    }

    private static func how(_ key: FieldKey) -> (undo: String, byHand: String?) {
        switch key.field {
        case "gpu.cap":
            return ("Set the GPU slider to 100 %, or press Restore everything.",
                    "Run “plctl off” in Terminal. A restart of the Mac has not been tested as a way to clear this cap.")
        case "power.mode":
            let source = key.scope == "battery" ? "on battery" : "on the power adapter"
            return ("Switch off what asked for it (Limit performance or Sustained performance), or press Restore everything.",
                    "System Settings → Battery (on a desktop Mac: Energy): choose the energy mode you want \(source).")
        case "display.brightness":
            return ("Turn the brightness ceiling off, or press Restore everything.",
                    "Use the brightness keys or System Settings → Displays.")
        case "fan.speed":
            return ("Set Fans to Auto, or press Restore everything.",
                    "macOS has no fan setting of its own. Run “plctl off”. If the helper cannot start, restart the Mac (whether a restart alone frees the fans has not been tested).")
        case "gpu.memory":
            return ("Set GPU memory to Auto, or press Restore everything.", "Run “plctl off” in Terminal.")
        default:
            return ("Press Restore everything.", nil)
        }
    }

    static func value(_ v: ControlValue, _ s: FieldStatus) -> String { value(v, field: s.key.field, unit: s.unit) }
    static func value(_ v: ControlValue, field: String, unit: String = "") -> String {
        if v == .systemManaged { return "managed by macOS" }
        guard let n = v.number else { return v.description }
        switch field {
        case "gpu.cap": return String(format: "%.1f W", n / 1000)
        case "power.mode": return ["Automatic", "Low Power", "High Power"][min(max(Int(n), 0), 2)]
        case "gpu.memory": return n == 0 ? "managed by macOS" : String(format: "%.0f GB", n / 1024)
        case "fan.speed": return String(format: "%.0f rpm", n)
        case "display.brightness": return String(format: "%.0f %%", n)
        default: return v.description + unit
        }
    }
}
