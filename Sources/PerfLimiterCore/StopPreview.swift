// StopPreview.swift: what each way to stop gives back and what stays, before it is pressed.
// Pure, from the same facts as Recovery.plan. It never holds an action up: the switch, Restore
// everything and `plctl off` work with or without anyone having looked here.
//
// The rules are those of the app (setEnabled, ProfilesModel.leave, restoreEverything) and of the
// helper (releaseAll). WholeAppStopTests presses each one and compares.
import Foundation

public enum StopAction: String, CaseIterable, Sendable {
    /// The goal, the profile or Optimize.
    case goal
    /// "Limit performance" off.
    case limits
    /// "Restore everything".
    case everything
    /// `plctl off`. It reaches what the helper holds and nothing the app holds by itself.
    case commandLine

    public var title: String {
        switch self {
        case .goal: return "Stop this goal"
        case .limits: return "Stop system limits"
        case .everything: return "Restore everything"
        case .commandLine: return "plctl off"
        }
    }
}

public struct StopPreview: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var detail: String
        /// The same thing in the middle of a sentence.
        public var short: String
    }
    public var action: StopAction
    public var title: String
    public var givesBack: [Row] = []
    public var stays: [Row] = []
    public var notes: [String] = []

    /// False while the helper has not said what it holds, or cannot say all of it: an empty list then means nothing.
    public var known = true

    /// Pressing it would change nothing.
    public var nothingToDo: Bool { givesBack.isEmpty }
    /// What PerfLimiter itself still has a hand in afterwards: "custom fans", "Keep awake". A value the person
    /// or another app set is not among them.
    public var stillHeld: [String] { stays.filter { !$0.id.hasPrefix("yours.") }.map(\.short) }

    /// The same without what waits to be given back.
    var stillOn: [String] { stays.filter { !$0.id.hasPrefix("yours.") && !$0.id.hasPrefix("pending.") }.map(\.short) }

    public static func of(_ action: StopAction, _ f: RecoveryFacts) -> StopPreview {
        var p = StopPreview(action: action, title: action == .goal ? f.goal.map { "Stop \($0.title)" } ?? action.title : action.title)
        p.known = f.allListed
        let optimize = f.optimizeOn
        let all = action == .everything || action == .commandLine
        let byApp = action == .everything
        let goal = action == .goal ? f.goal : nil
        let endsLimits = all || (action == .limits || goal?.endsLimits == true) && f.limitsOn
        // While the helper does not answer, the switch asks it to give back all it holds.
        let alone = !f.silent
        let sustained = f.sustainedPerformance
        // Stopping a goal can go back to levels the person had on before: then only what those do not hold ends.
        let own = f.limitsOn && !endsLimits && goal?.setsLevels == true && goal?.returnsTo?.on == true ? goal?.hold : nil
        let whose = goal?.over == nil ? "your own level" : "the profile’s level"
        func ends(_ keeps: (LevelsHold) -> Bool) -> Bool { endsLimits || own.map { !keeps($0) } ?? false }
        func put(_ goes: Bool, _ row: Row) { if goes { p.givesBack.append(row) } else { p.stays.append(row) } }

        // The goal itself, and the profile under it. A goal that sets no limits does not end with them.
        let goalEnds = f.goal.map { goal != nil || ($0.setsLevels ? endsLimits : byApp) } ?? false
        if let g = f.goal, !optimize {
            if goalEnds { p.givesBack.append(Row(id: "goal", title: g.title, detail: goal != nil ? g.setsLevels ? "It no longer sets the levels." : "It ends. It has changed no limits." : g.setsLevels ? "It ends with the limits." : "It ends.", short: g.title)) }
            else { p.stays.append(Row(id: "goal", title: g.title, detail: g.setsLevels ? "It keeps setting the levels." : "It sets no limits, so it goes on.", short: g.title)) }
            if goalEnds, !g.neverPause.isEmpty { p.givesBack.append(Row(id: "never.pause", title: "Never pause: " + g.neverPause.joined(separator: ", "), detail: "Off that list again.", short: "the goal’s Never pause apps")) }
            if let o = g.over, own == nil, f.limitsOn { put(endsLimits, Row(id: "beneath", title: o, detail: endsLimits ? "It ends with the limits." : "It keeps setting the levels.", short: o)) }
        }
        if optimize { put(endsLimits, Row(id: "optimize", title: "Optimize", detail: endsLimits ? "It stops, and your own slider positions come back." : "It keeps running.", short: "Optimize")) }

        // What the limits hold. Sustained performance holds the energy mode instead of them.
        let fields = (f.helperInstalled ? f.helperFields : []) + f.userFields
        func held(_ name: String) -> [FieldStatus] { fields.filter { $0.key.field == name && $0.state == .applied } }
        func waiting(_ name: String) -> Bool { fields.contains { $0.key.field == name && $0.state == .restorePending } }
        var limits: [(goes: Bool, row: Row)] = []
        func limit(_ goes: Bool, _ row: Row) { limits.append((goes, row)) }
        /// A control the person's own levels set again, also where something else had changed it.
        var again: Set<String> = []
        let gpu = held("gpu.cap").first, gpuEnds = ends { $0.gpuWatts != nil }
        if let w = own?.gpuWatts, !waiting("gpu.cap") {
            let to = String(format: "%.1f W", w), now = gpu?.applied.map { Recovery.value($0, gpu!) }
            again.insert("gpu.cap")
            limit(false, Row(id: "gpu.cap", title: "GPU power cap", detail: now == nil ? "Set again at \(to), \(whose)." : now == to ? "Stays at \(to), \(whose)." : "\(now!) → \(to), \(whose).", short: "the GPU power cap"))
        } else if let gpu { limit(gpuEnds, Row(id: "gpu.cap", title: "GPU power cap", detail: change(gpu, goes: gpuEnds), short: "the GPU power cap")) }
        let modes = held("power.mode")
        let modeEnds = sustained ? all : ends { $0.lowPower }
        let modeRow = modes.isEmpty ? nil : Row(id: "power.mode", title: "Energy mode", detail: modes.map { source($0.key) + change($0, goes: modeEnds) }.joined(separator: " · "), short: "the energy mode")
        if own?.lowPower == true, !waiting("power.mode") { again.insert("power.mode") }
        if let modeRow, !sustained { limit(modeEnds, modeRow) }
        else if again.contains("power.mode") { limit(false, Row(id: "power.mode", title: "Energy mode", detail: "Low Power, as \(goal?.over == nil ? "your own CPU level" : "the profile’s CPU level") asks for.", short: "the energy mode")) }
        if f.pausesApps || own?.pausesApps == true {
            let goes = ends(\.pausesApps)
            limit(goes, Row(id: "cpu.budget", title: "CPU time budget", detail: goes ? "Paused apps run freely again." : f.pausesApps ? "Busy apps stay slowed down\(own == nil ? "" : ", at \(whose)")." : "Busy apps are slowed down, at \(whose).", short: "the CPU time budget"))
        }
        if !f.fieldsListed {
            for t in f.unlisted {
                let goes = ends { t == "GPU power cap" ? $0.gpuWatts != nil : $0.lowPower }
                if !again.contains(t == "GPU power cap" ? "gpu.cap" : "") { limit(goes, Row(id: "unlisted." + t, title: t, detail: goes ? "Back to macOS." : "Stays as it is.", short: t)) }
            }
        }
        if let light = held("display.brightness").first { limit(endsLimits, Row(id: "display.brightness", title: light.key.scope == "builtin" ? "Brightness ceiling, built-in display" : "Brightness ceiling", detail: change(light, goes: endsLimits), short: "the brightness ceiling")) }
        if own != nil, let l = goal?.returnsTo {
            p.stays.append(Row(id: "own", title: "Limit performance, at \(goal?.over.map { "the levels of " + $0 } ?? "your own levels")", detail: l.words + ", as before.", short: goal?.over ?? "your own limits"))
        } else if f.limitsOn, limits.isEmpty {
            put(endsLimits, Row(id: "limits", title: "Limit performance", detail: endsLimits ? "Switched off. No change of it is in force." : "Stays on.", short: "Limit performance"))
        }
        limits.forEach { put($0.goes, $0.row) }

        // Controls of their own.
        if sustained { put(all, Row(id: "sustained", title: "Sustained performance", detail: modeRow.map { "Energy mode: " + $0.detail } ?? (all ? "Switched off." : "Stays on."), short: "Sustained performance")) }
        let fans = held("fan.speed")
        if !fans.isEmpty || f.fixedFans && !waiting("fan.speed") {
            let goes = all || endsLimits && !(f.fansAlone && alone)
            let speeds = fans.compactMap { s in s.applied.map { Recovery.value($0, s) } }
            let now = speeds.isEmpty ? "" : (speeds.count == 1 ? "The fan is" : "\(speeds.count) fans are") + " held at " + (Set(speeds).count == 1 ? speeds[0] : speeds.joined(separator: " and ")) + ". "
            put(goes, Row(id: "fans", title: "Custom fans", detail: now + (goes ? "macOS runs \(speeds.count == 1 ? "it" : "them") again; that can take about 10 seconds." : "Fans → Auto gives \(speeds.count == 1 ? "it" : "them") back."), short: "custom fans"))
        }
        let memory = held("gpu.memory").first
        if memory != nil || f.customGPUMemory && !waiting("gpu.memory") {
            let goes = all || endsLimits && !alone
            put(goes, Row(id: "gpu.memory", title: "Custom GPU memory", detail: memory.map { change($0, goes: goes) } ?? (goes ? "macOS decides again." : "GPU memory → Auto gives it back."), short: "custom GPU memory"))
        }
        if f.appBudgets > 0 {
            let n = "\(f.appBudgets) app budget" + (f.appBudgets == 1 ? "" : "s")
            put(all, Row(id: "apps", title: n, detail: all ? "Those apps run freely again." : "Release each one in Apps.", short: n))
        }
        if f.extraBrightness { put(byApp, Row(id: "brightness.extra", title: "Extra brightness", detail: byApp ? "Switched off." : "It has its own switch.", short: "Extra brightness")) }
        let awakeEnds = byApp || goalEnds && f.goal?.keepsAwake == true
        if f.keepAwake { put(awakeEnds, Row(id: "keep.awake", title: "Keep awake", detail: awakeEnds ? "The Mac may sleep again." : "It ends at its time, or with End in the panel.", short: "Keep awake")) }

        // What no button can promise.
        for s in fields where s.state == .restorePending {
            p.stays.append(Row(id: "pending." + s.key.description, title: s.title, detail: "Still waiting to be given back. It is listed until a reading confirms it.", short: "\(s.title) (waiting to be given back)"))
        }
        for s in fields where s.state == .userOverride && !again.contains(s.key.field) {
            p.stays.append(Row(id: "yours." + s.key.description, title: s.title, detail: "Changed outside PerfLimiter. It stays as it is now.", short: "\(s.title) (changed outside PerfLimiter)"))
        }

        if action == .goal, f.goal == nil { p.notes.append("No goal, profile or Optimize is running.") }
        if action == .limits, !f.limitsOn, !f.helperInstalled || f.helperAnswering { p.notes.append("Limit performance is off already.") }
        if f.helperInstalled, !f.helperAnswering {
            p.notes.append(f.asking ? "Asking the helper. What it holds is not known until it answers."
                           : "The helper is not answering, so this is what it last reported. Nothing can be confirmed until it answers.")
        }
        if f.helperInstalled, f.recordUnreadable { p.notes.append("The helper’s record of earlier changes cannot be read, so a setting may stay changed without being listed.") }
        if f.helperInstalled, f.helperAnswering, !f.fieldsListed { p.notes.append("This helper is too old to list each change. Update it in Settings → Helper.") }
        if f.profilesChooseThemselves, action != .commandLine {
            p.notes.append(byApp ? "Profiles stop choosing themselves." : "Profiles that choose themselves stay on. The next one that fits can switch limits on again.")
        }
        if f.measuring, byApp { p.notes.append("The measurement that is running stops first.") }
        switch action {
        case .everything: p.notes.append("PerfLimiter keeps running. Slider positions, settings, alerts and history stay.")
        case .commandLine: p.notes.append("Extra brightness and Keep awake belong to the app: this command does not see or end them. A brightness ceiling follows once the app notices."
                                         + (goalEnds && f.goal?.kind == "Goal" ? " The goal ends then too, with a Keep awake of its own." : ""))
        default: break
        }
        return p
    }

    /// The line under the "Limit performance" switch. It never claims more than is true.
    public static func switchLine(_ f: RecoveryFacts) -> String {
        if f.limitsOn {
            let stays = of(.limits, f).stillOn
            return stays.isEmpty ? "Turn off to hand control back to macOS" : "Turn off to give the limits back. Stays: \(stays.joined(separator: ", "))"
        }
        if f.helperInstalled, !f.helperAnswering { return f.asking ? "Asking the helper…" : "Not known now: the helper is not answering" }
        let p = of(.limits, f), stays = p.stillOn
        // What waits to be given back stands in the card above, by name.
        let doubt = p.stays.contains { $0.id.hasPrefix("pending.") } ? "Something is not given back yet" : p.known ? nil : "A setting may still be changed"
        if stays.isEmpty, doubt == nil { return "Off — macOS manages CPU, GPU and power" }
        return "Limits are off. " + [stays.isEmpty ? nil : "Still on: \(stays.joined(separator: ", "))", doubt].compactMap { $0 }.joined(separator: ". ")
    }

    private static func source(_ key: FieldKey) -> String { key.scope == "battery" ? "On battery: " : key.scope == "ac" ? "On the adapter: " : "" }
    private static func change(_ s: FieldStatus, goes: Bool) -> String {
        let now = s.applied.map { Recovery.value($0, s) } ?? "changed"
        guard goes else { return "Stays at \(now)." }
        return s.original.map { "\(now) → \(Recovery.value($0, s))." } ?? "\(now) → as it was before."
    }
}

extension RecoveryFacts {
    /// All that the helper changed is known by name.
    var allListed: Bool { !helperInstalled || helperAnswering && !recordUnreadable && fieldsListed }
}

public extension StopPreview {
    /// What stands in place of an empty list.
    var emptyBack: String { known ? "Nothing. It would change nothing now." : "Not known now." }
    var emptyStays: String { known ? "Nothing that is known here." : "Not known now." }
    /// For a terminal.
    var text: String {
        func list(_ head: String, _ rows: [Row], none: String) -> [String] {
            [head] + (rows.isEmpty ? ["  " + none] : rows.map { "  \($0.title): \($0.detail)" })
        }
        return (["Preview of \(title). Nothing was changed."]
            + list("Goes back:", givesBack, none: emptyBack)
            + list("Stays:", stays, none: emptyStays)
            + notes.map { "Note: \($0)" }).joined(separator: "\n")
    }
}
