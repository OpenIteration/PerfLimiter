// AssistantHands.swift: the only place where a proposal of the assistant meets PerfLimiter's controls. For each action it says what is set
// now and why it may not be used, writes the preview, and, after the approval, goes the same way as the control's own page: the same
// setters, the same questions, the same helper. Afterwards only what is read back counts.
import Foundation
import PerfLimiterCore
import PerfLimiterShared

@MainActor final class AssistantHands {
    unowned let app: AppModel
    /// How long the helper has to say that a change is there.
    var patience = (looks: 16, apart: 0.5)
    var thermal: () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState }
    /// Keep awake asks macOS itself; a test puts something else here.
    lazy var stayAwake: (Int) -> Void = { [unowned app] in app.startKeepAwake(minutes: $0) }
    init(app: AppModel) { self.app = app }

    struct No: Error, Equatable { var why: String; init(_ why: String) { self.why = why } }
    private var charge: ChargeLimitModel { app.chargeLimit }
    private var simulated: Bool { app.battery.simulated }

    // MARK: preview

    /// Everything that has to be read before a preview can be true.
    func prepare(for actions: [AssistantAction]) async {
        if actions.contains(where: { $0.control == "charge" }) { await charge.look() }
        if actions.contains(where: { $0.control.hasPrefix("app:") || $0.control.hasPrefix("alert:") }) { await app.apps.lookTwice() }
    }
    /// The card for what was proposed. What cannot be done is named beside it and never replaced by something else.
    func propose(_ actions: [AssistantAction], now: Date = Date()) async -> AssistantProposal {
        await prepare(for: actions)
        var steps: [AssistantStep] = [], refused: [String] = []
        let levels = actions.filter { ["cpu", "gpu"].contains($0.control) }
        for a in actions {
            if levels.contains(a) {
                guard a == levels.first else { continue }
                // Both levels go to the helper in one request, so they are one step.
                do { steps.append(try self.levels(levels)) } catch let n as No {
                    guard levels.count > 1 else { refused.append(n.why); continue }
                    for one in levels { do { steps.append(try self.levels([one])) } catch let n as No { refused.append(n.why) } catch {} }
                } catch {}
                continue
            }
            do { steps.append(try step(a)) } catch let n as No { refused.append(n.why) } catch {}
        }
        // What takes the levels over cannot stand on one card with a level.
        if steps.contains(where: { ["levels"].contains($0.actions[0].control) }), let i = steps.firstIndex(where: { ["cpu", "gpu"].contains($0.actions[0].control) }) {
            refused.append("\(steps[i].title): left out, because “\(steps.first { $0.actions[0].control == "levels" }!.title)” sets the levels itself."); steps.remove(at: i)
        }
        return AssistantProposal(steps: steps, refused: refused.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }, madeAt: now)
    }

    /// Why the levels of the whole Mac cannot be set by hand now. Whoever has them is named; nothing is taken away silently.
    private func levelsBlocked() -> String? {
        let b = app.limitBlock
        // With the limits off a level switches them on, and linked levels are set apart: both stand in the preview.
        guard let b, b.why != AppModel.LimitWords.off, b.why != AppModel.LimitWords.linked else { return nil }
        return b.why
    }
    private func levels(_ actions: [AssistantAction]) throws -> AssistantStep {
        let now = Levels(app.config), s = app.goalSituation(readings: false)
        var to = now
        for a in actions {
            switch a {
            case .cpuLevel(let p):
                to = to.trying(gpu: false, level: p)
                if p < 100, GoalPlanner.cpuLevelDoesNothing(p, s) { throw No("CPU level: with your settings it would change nothing, because the time budget is off and Low Power Mode is not asked for at this level (Limits page).") }
            case .gpuLevel(let p):
                if p < 100, let why = s.gpuUnavailable { throw No("GPU level: \(why).") }
                to = to.trying(gpu: true, level: p)
            default: break
            }
        }
        if let why = levelsBlocked() { throw No(why) }
        if to.effective == now.effective { throw No("\(actions[0].entry.title): it is at \(words(level: actions[0])) already.") }
        if !now.on, to.cpu >= 100, to.gpu >= 100 { to = now }
        let e = actions.map(\.entry)
        return AssistantStep(actions: actions, title: actions.count > 1 ? "CPU and GPU levels" : e[0].title, changes: GoalPlanner.levelChanges(from: now, to: to, s), before: .levels(now), after: .levels(to),
                             effect: Self.joined(e.map(\.effect)), tradeoff: actions.allSatisfy(\.handsBack) ? "With less held back, the Mac can use more power and get warmer and louder." : Self.joined(zip(actions, e).filter { !$0.0.handsBack }.map(\.1.tradeoff)),
                             lasts: e[0].lasts, recovery: e[0].recovery, asks: actions.compactMap(\.asks).first { !app.consent.allows($0) })
    }
    private static func joined(_ s: [String]) -> String { s.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " ") }
    private func words(level a: AssistantAction) -> String { switch a { case .cpuLevel(let p), .gpuLevel(let p): return p >= 100 ? "no limit" : "\(p) %"; default: return "" } }

    /// One action, looked at against this Mac as it is now.
    func step(_ a: AssistantAction) throws -> AssistantStep {
        let e = a.entry
        func made(_ changes: [GoalChange], _ before: AssistantSetting, _ after: AssistantSetting?, title: String? = nil, effect: String? = nil, tradeoff: String? = nil, lasts: String? = nil, warning: String? = nil) -> AssistantStep {
            AssistantStep(actions: [a], title: title ?? e.title, changes: changes, before: before, after: after, effect: effect ?? e.effect, tradeoff: tradeoff ?? e.tradeoff, lasts: lasts ?? e.lasts, recovery: e.recovery,
                          asks: a.asks.flatMap { app.consent.allows($0) ? nil : $0 }, warning: warning)
        }
        let hot = thermal().rawValue >= ProcessInfo.ThermalState.serious.rawValue
        guard let before = now(a) else { throw No("\(e.title): the present setting cannot be read now.") }
        switch a {
        case .cpuLevel, .gpuLevel: return try levels([a])
        case .limitsOff:
            let l = Levels(app.config)
            if app.optimizeOn { throw No("Optimize holds the limits now. Stop Optimize instead.") }
            if app.goals.setsLevels { throw No("The goal “\(app.goals.run?.goal.name ?? "")” holds the limits now. Stop the goal instead.") }
            if let p = app.profiles.current { throw No("The profile “\(p.name)” holds the limits now. Leave the profile instead.") }
            guard l.on else { throw No("CPU and GPU limits are off already.") }
            guard app.helperReachable else { throw No(helperMissing) }
            var off = l; off.on = false
            return made(GoalPlanner.levelChanges(from: l, to: off, app.goalSituation(readings: false)), before, .levels(off))
        case .gpuMemory(let gb):
            if let b = app.expert.block(.gpuMemory, handingBack: gb == nil) { throw No("GPU memory: " + b.why) }
            guard let r = app.gpuMemoryRange else { throw No("GPU memory: this macOS has no such setting.") }
            let old = app.config.gpuMemoryMB, words = { (v: Int?) in ExpertControl.gpuMemory.words(v) }
            guard let gb else {
                guard old != nil else { throw No("GPU memory: macOS decides already.") }
                return made([GoalChange(e.title, words(old), words(nil))], before, .gpuMemory(nil), warning: warning(modelWith: r.defaultMB))
            }
            let mb = gb * 1024
            guard mb >= r.minMB, mb <= r.maxMB else { throw No("GPU memory: this Mac takes \(Int((Double(r.minMB) / 1024).rounded(.up))) to \(r.maxMB / 1024) GB, not \(gb) GB.") }
            guard mb != old else { throw No("GPU memory: it is at \(gb) GB already.") }
            if hot { throw No("GPU memory: macOS reports that the Mac is too hot now. Try again when it has cooled down.") }
            let left = mb > r.recommendedMB ? "Only \(Int(r.leftGB(mb).rounded())) GB stay for macOS and your apps if a model fills it." : nil
            return made([GoalChange(e.title, words(old), words(mb))], before, .gpuMemory(mb), warning: [left, warning(modelWith: mb)].compactMap { $0 }.joined(separator: " ").nonEmpty)
        case .fans(let rpm):
            if let b = app.expert.block(.fans, handingBack: rpm == nil) { throw No("Fans: " + b.why) }
            let old: String = app.config.fanRPMs.map { $0.map { "\($0.formatted())" }.joined(separator: " and ") + " rpm" } ?? ExpertControl.fans.words(app.config.fanRPM)
            guard let rpm else {
                guard app.fanCustom else { throw No("Fans: macOS decides already.") }
                return made([GoalChange(e.title, old, ExpertControl.fans.words(nil))], before, .fans(one: nil, each: nil))
            }
            guard let r = app.fanCommonRange else { throw No("Fans: this Mac reports no fan range.") }
            guard r.contains(Double(rpm)) else { throw No("Fans: this Mac’s fans take \(Int(r.lowerBound).formatted()) to \(Int(r.upperBound).formatted()) rpm, not \(rpm.formatted()).") }
            let v = Int(min(r.upperBound, max(r.lowerBound, (Double(rpm) / 50).rounded() * 50)))
            guard v != app.config.fanRPM else { throw No("Fans: they are set to \(v.formatted()) rpm already.") }
            let turning = app.sample.fanRPM.max() ?? 0
            if hot, Double(v) < turning { throw No("Fans: the Mac is too hot now for slower fans. Try again when it has cooled down.") }
            return made([GoalChange(e.title, old, ExpertControl.fans.words(v))], before, .fans(one: v, each: nil), warning: v != rpm ? "Fans are set in steps of 50 rpm, so it is \(v.formatted()) and not \(rpm.formatted())." : nil)
        case .chargeLimit, .chargeStop, .chargeResume, .chargeFullOnce: return try chargeStep(a, before, made: { made($0, before, $1, lasts: $2, warning: $3) })
        case .chargeReminder(let p):
            let words = { (on: Bool, v: Double) in on ? "at \(Int(v)) %" : "off" }
            guard app.battery.facts.hasBattery else { throw No("This Mac has no battery.") }
            let to = AssistantSetting.reminder(on: p != nil, percent: p.map(Double.init) ?? app.chargeReminderTarget)
            guard to != before, p != nil || app.chargeReminderOn else { throw No("Charge reminder: it is \(words(app.chargeReminderOn, app.chargeReminderTarget)) already.") }
            return made([GoalChange(e.title, words(app.chargeReminderOn, app.chargeReminderTarget), words(p != nil, p.map(Double.init) ?? 0))], before, to)
        case .appCPU(let name, let cores, let minutes):
            let i = try running(name), n = app.apps.logicalCPUs
            if let l = i.lock { throw No("“\(i.name)” cannot have a CPU budget. \(l)") }
            guard app.apps.helperCanBudget else { throw No(app.apps.helperNote ?? helperMissing) }
            guard case .success = CPUBudget.make(cores, .cores, logicalCPUs: n) else { throw No("A CPU budget goes from 0.1 to \(n) cores on this Mac.") }
            let old = app.apps.managed[i.id]
            if old?.rule == nil, app.apps.budgetCount >= AppRuleBook.maxRules { throw No("At most \(AppRuleBook.maxRules) apps can have a budget at the same time. Release one first.") }
            let time = minutes.map { " for \(Self.time($0))" } ?? ""
            return made([GoalChange("CPU of \(i.name)", old?.rule.map { budgetWords($0.budget) } ?? "no budget", Self.cores(cores) + time)], before, nil, title: "CPU budget of \(i.name)",
                        lasts: minutes.map { "\(Self.time($0)), or until the app or PerfLimiter quits, or you release it." } ?? "Until the app or PerfLimiter quits, or you release it.")
        case .appCPUEnd(let name):
            let i = try running(name)
            guard let r = app.apps.managed[i.id]?.rule else { throw No("“\(i.name)” has no CPU budget.") }
            return made([GoalChange("CPU of \(i.name)", budgetWords(r.budget), "no budget")], before, .budget(app: i.id, rule: nil, cores: nil, endsAt: nil), title: "CPU budget of \(i.name)")
        case .appCPUEndAll:
            let all = app.apps.managed.values.filter(\.hasBudget).sorted { $0.name < $1.name }
            guard !all.isEmpty else { throw No("No app has a CPU budget.") }
            return made(all.map { GoalChange("CPU of \($0.name)", budgetWords($0.rule!.budget), "no budget") }, before, .budgets(0))
        case .appMemory(let name, let gb):
            let i = try running(name), installed = app.apps.installed, old = app.apps.managed[i.id]?.alert
            let words = { (t: MemoryThreshold?) in t.map { "above " + ByteWords.short($0.bytes(installed: installed)) } ?? "off" }
            guard let gb else {
                guard old != nil else { throw No("“\(i.name)” has no memory alert.") }
                return made([GoalChange("Memory alert for \(i.name)", words(old?.threshold), "off")], before, .alert(app: i.id, bytes: nil), title: "Memory alert for \(i.name)")
            }
            let t = MemoryThreshold.bytes(UInt64(gb * 1e9))
            guard t.isValid(installed: installed) else { throw No("A memory alert on this Mac goes up to \(Int(Double(installed) / 1e9)) GB.") }
            guard t != old?.threshold else { throw No("“\(i.name)” has this memory alert already.") }
            return made([GoalChange("Memory alert for \(i.name)", words(old?.threshold), words(t))], before, .alert(app: i.id, bytes: UInt64(gb * 1e9)), title: "Memory alert for \(i.name)")
        case .profile(let name):
            if let why = app.profiles.blocked { throw No(why) }
            guard let name else {
                guard let p = app.profiles.current else { throw No("No profile is in use.") }
                return made([GoalChange(e.title, "“\(p.name)”", "none: your own levels")], before, .profile(nil))
            }
            let p = try only(app.profiles.settings.profiles.filter { $0.name.lowercased() == name.lowercased() }, "profile", name, all: app.profiles.settings.profiles.map(\.name))
            guard p.id != app.profiles.current?.id else { throw No("The profile “\(p.name)” is in use already.") }
            var step = made([GoalChange(e.title, app.profiles.current.map { "“\($0.name)”" } ?? "none", "“\(p.name)”")] + app.profiles.changes(p).map { GoalChange("It", "", $0) }, before, .profile(p.id), warning: app.goals.setsLevels ? "It ends the goal “\(app.goals.run?.goal.name ?? "")”." : nil)
            if p.levels.gpu < 100, !app.consent.allows(.gpuPower) { step.asks = .gpuPower }
            return step
        case .optimize(let on):
            guard on != app.optimizeOn else { throw No("Optimize is \(on ? "on" : "off") already.") }
            guard app.helperReachable else { throw No(helperMissing) }
            guard on else { return made([GoalChange(e.title, "on", "off")], before, .optimize(false)) }
            if app.optimizeAllowed.isEmpty { throw No("Optimize may not use any control yet. Tick what it may use on the Optimize page first.") }
            if let why = busyElsewhere(ownLevels: true) { throw No(why) }
            var step = made([GoalChange(e.title, "off", "on, with: " + app.optimizeAllowed.map(AppModel.name).sorted().joined(separator: ", "))], before, .optimize(true))
            if app.optimizeAllowed.contains(.gpuCap), !app.consent.allows(.gpuPower) { step.asks = .gpuPower }
            return step
        case .sustained(let on):
            guard on != app.overclockOn else { throw No("Sustained performance is \(on ? "on" : "off") already.") }
            guard on else { return made([GoalChange(e.title, "on", "off")], before, .sustained(false)) }
            guard app.overclockAvailable else { throw No(app.helperReachable ? "Sustained performance is not available on this Mac or with the installed helper." : helperMissing) }
            if hot { throw No("Sustained performance: macOS reports that the Mac is too hot now. Try again when it has cooled down.") }
            if let why = busyElsewhere(ownLevels: false) { throw No(why) }
            var rows = [GoalChange(e.title, "off", app.overclockProfile.highPower ? "on: High Power Mode" : "on: Low Power Mode off")]
            if app.optimizeOn { rows.append(GoalChange("Optimize", "on", "off")) } else if app.config.enabled { rows.append(GoalChange("Limit performance", "on", "off")) }
            return made(rows, before, .sustained(true), warning: app.battery.onAC ? nil : "The Mac runs on its battery now, which will empty faster.")
        case .brightness(let p):
            let words = { (on: Bool, v: Double) in on ? "at most \(Int(v)) %" : "off" }
            guard p != nil || app.brightnessCeilingOn else { throw No("Brightness ceiling: it is off already.") }
            let to = AssistantSetting.brightness(on: p != nil, battery: p.map(Double.init) ?? app.brightnessCeiling, adapter: p.map(Double.init) ?? app.brightnessCeilingAdapter)
            guard to != before else { throw No("Brightness ceiling: it is \(words(app.brightnessCeilingOn, app.brightnessCeiling)) already.") }
            return made([GoalChange(e.title, words(app.brightnessCeilingOn, app.brightnessCeiling), words(p != nil, p.map(Double.init) ?? 0))], before, to, warning: p != nil && !app.config.enabled ? "Limits are off now, so the display is not dimmed until they are on." : nil)
        case .keepAwake(let m):
            let clock = { (d: Date?) in d.map { "until " + $0.formatted(date: .omitted, time: .shortened) } ?? "off" }
            guard let m else {
                guard app.keepAwakeEnds != nil else { throw No("Keep awake is off already.") }
                return made([GoalChange(e.title, clock(app.keepAwakeEnds), "off")], before, .awake(nil), warning: app.goals.run?.awakeUntil != nil ? "The running goal asked for it." : nil)
            }
            if hot { throw No("Keep awake: macOS reports that the Mac is too hot now.") }
            return made([GoalChange(e.title, clock(app.keepAwakeEnds), "for \(Self.time(m))")], before, nil, lasts: "For \(Self.time(m)).")
        case .goal, .savedGoal:
            let g = try goal(a), p = GoalPlanner.plan(g, app.goalSituation(readings: true))
            if let r = app.goals.run { throw No("The goal “\(r.goal.name)” is running. Stop it first.") }
            if let why = app.goals.blocked { throw No(why) }
            guard p.canStart else { throw No("Goal “\(g.title)”: " + (p.problems.first ?? p.conflicts.first ?? "everything it asks for is set already, so it would change nothing.")) }
            return made(p.changes, before, .goal(g.id), title: "Goal “\(g.title)”", effect: "These changes together, \(p.endWords)." + (p.evidence.last.map { " " + $0 } ?? ""), tradeoff: p.tradeoffs.joined(separator: " "),
                        lasts: "Stops " + p.stops.joined(separator: ", or ") + ".", warning: p.conflicts.joined(separator: " ").nonEmpty)
        case .goalEnd:
            guard let r = app.goals.run else { throw No("No goal is running.") }
            return made(r.changes.map { GoalChange($0.what, $0.to, $0.from) }, before, .goal(nil), title: "Goal “\(r.goal.name)”")
        }
    }
    private var helperMissing: String { app.helperInstalled ? "The helper is not answering, so nothing can be changed now. The Helper page shows more." : "This needs PerfLimiter’s helper. You install it on the Helper page." }
    /// Something that would be ended silently.
    private func busyElsewhere(ownLevels: Bool) -> String? {
        if app.checking || app.calibrating || app.trials.underWay { return "PerfLimiter is measuring this Mac." }
        if let r = app.goals.run { return "The goal “\(r.goal.name)” is running. Stop it first." }
        if ownLevels, app.overclockOn { return "Sustained performance is on. Switch it off first." }
        return nil
    }
    /// The model that answers here also lives in the memory of the GPU.
    var modelBytes: () -> Double? = { nil }
    private func warning(modelWith mb: Int) -> String? {
        guard let b = modelBytes(), b > Double(mb) * 1_048_576 * 0.9 else { return nil }
        return "The AI model that answers here takes \(ByteWords.short(UInt64(b))). With this limit it may no longer load. Choose a smaller model, or unload it before and load it again afterwards."
    }

    private func running(_ name: String) throws -> AppListItem {
        let all = app.apps.items.filter { !$0.background }, wanted = name.lowercased().replacingOccurrences(of: ".app", with: "")
        let same = all.filter { $0.name.lowercased() == wanted }
        if same.count == 1 { return same[0] }
        // “Chrome” for “Google Chrome”: a whole word of the name, and only when exactly one app fits.
        let near = same.isEmpty ? all.filter { $0.name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0 == wanted } } : same
        if near.count == 1 { return near[0] }
        throw No(near.isEmpty ? "No running app is called “\(name.shown)”." : "Several running apps fit “\(name.shown)”: " + near.prefix(5).map(\.name).joined(separator: ", ") + ". Say which one.")
    }
    private func only<T>(_ found: [T], _ what: String, _ name: String, all: [String]) throws -> T {
        if found.count == 1 { return found[0] }
        throw No(found.isEmpty ? "There is no \(what) called “\(name.shown)”." + (all.isEmpty ? "" : " There are: " + all.prefix(8).joined(separator: ", ") + ".") : "Several \(what)s are called “\(name.shown)”.")
    }
    /// The person's own goal for a task where there is one, with the time that was asked for.
    private func goal(_ a: AssistantAction) throws -> Goal {
        switch a {
        case .goal(let task, let minutes):
            var g = app.goals.goals.first { $0.task == task } ?? Goal.example(task, id: "assistant." + task.rawValue)
            if let minutes { g.end = .after(minutes: minutes); g.id = "assistant." + task.rawValue; g.consent = nil }
            return g.tidied
        case .savedGoal(let n): return try only(app.goals.goals.filter { $0.title.lowercased() == n.lowercased() }, "goal", n, all: app.goals.goals.map(\.title))
        default: throw No("")
        }
    }
    static func time(_ m: Int) -> String { m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min" }
    static func cores(_ c: Double) -> String { c == 1 ? "1 core" : "\(c.formatted(.number.precision(.fractionLength(0...2)))) cores" }
    private func budgetWords(_ b: CPUBudget) -> String { Self.cores(b.cores(logicalCPUs: app.apps.logicalCPUs)) }

    private func chargeStep(_ a: AssistantAction, _ before: AssistantSetting, made: ([GoalChange], AssistantSetting?, String?, String?) -> AssistantStep) throws -> AssistantStep {
        guard app.battery.facts.hasBattery else { throw No("This Mac has no battery.") }
        if simulated { throw No("TEST MODE: the battery is simulated, so nothing is set.") }
        let help = " Below 80 %, and to stop at once, the free tool batt is needed. Settings → Battery shows how you install it yourself."
        let route: ChargeLimitRoute
        switch charge.found {
        case .looking: throw No("PerfLimiter is still looking for a way to set the charge. Try again in a moment.")
        case .cannot(let why): throw No("Charge limit: \(why)\(help)")
        case .ready(let r): route = r
        }
        if charge.busy { throw No("A request about the charge is still under way.") }
        let batt = charge.isBatt ? charge.batt : nil
        if batt?.calibrating == true { throw No("batt is calibrating the battery now. The limit can be changed afterwards.") }
        let old = batt.map { ChargeLimitModel.words($0.limit) } ?? charge.lastAsked.map { "last asked for: \($0.percent) %" } ?? "not known to PerfLimiter", title = a.entry.title
        let unsure = batt == nil ? "macOS does not tell PerfLimiter which limit is set. Battery Settings shows it." : nil
        switch a {
        case .chargeLimit(let p):
            guard charge.choices.contains(p) else {
                let offered = charge.choices
                let list = offered.count > 8 ? "\(offered.first!) to \(offered.last!) %" : offered.map { "\($0) %" }.joined(separator: ", ")
                throw No("Charge limit: \(p) % is not available here. This Mac offers \(list)." + (batt == nil ? help : ""))
            }
            if case .shortcuts(let there) = route, !there.contains(p) { throw No("Charge limit: \(p) % needs your shortcut “\(ChargeLimitPlan.shortcutName(p))”, which is not there. Settings → Battery shows how to make it.") }
            if let batt, batt.limit == p { throw No("Charge limit: batt reports \(ChargeLimitModel.words(p)) already.") }
            let above = batt?.charge.map { $0 > p } ?? false
            return made([GoalChange(title, old, ChargeLimitModel.words(p))], .charge(limit: p, stopped: false, once: false), nil, [unsure, above ? ChargeLimitPlan.meaning(p, charge: batt?.charge.map(Double.init)) : nil].compactMap { $0 }.joined(separator: " ").nonEmpty)
        case .chargeStop:
            guard let batt else { throw No("Charging can be stopped at once only with batt." + help) }
            guard charge.canStop(simulated: false), let v = ChargeLimitPlan.stop(batt) else { throw No(charge.stopped != nil ? "Charging is stopped already." : "Charging cannot be stopped now: the limit of \(batt.limit) % holds it already, the charge is under \(ChargeLimitPlan.lowest) %, or a full charge is under way.") }
            return made([GoalChange(title, "up to \(ChargeLimitModel.words(batt.limit))", "stopped at \(v) %")], .charge(limit: v, stopped: true, once: false), nil, nil)
        case .chargeResume:
            guard charge.canGoOn(simulated: false), let s = charge.stopped else { throw No("Charging was not stopped with PerfLimiter, so there is nothing to resume.") }
            return made([GoalChange(title, "stopped at \(s.at) %", "up to \(ChargeLimitModel.words(s.before))")], .charge(limit: s.before, stopped: false, once: false), nil, nil)
        case .chargeFullOnce(let on):
            guard let batt else { throw No("One full charge is offered only with batt." + help) }
            guard on ? charge.canChargeOnce(simulated: false) : charge.canCancelOnce(simulated: false) else { throw No(on ? (batt.limit >= 100 ? "There is no limit, so the battery charges fully anyway." : "The battery is full, or a full charge is under way already.") : "No full charge is under way.") }
            return made([GoalChange(title, on ? "off" : "under way", on ? "on, then \(batt.limit) % again" : "off")], .charge(limit: batt.limit, stopped: charge.stopped != nil, once: on), nil, nil)
        default: throw No("")
        }
    }

    // MARK: now

    /// The control as it stands. The charge is as last read: `prepare` reads it.
    func now(_ a: AssistantAction) -> AssistantSetting? {
        switch a {
        case .cpuLevel, .gpuLevel, .limitsOff: return .levels(Levels(app.config))
        case .gpuMemory: return .gpuMemory(app.config.gpuMemoryMB)
        case .fans: return .fans(one: app.config.fanRPM, each: app.config.fanRPMs)
        case .chargeLimit, .chargeStop, .chargeResume, .chargeFullOnce: return chargeNow
        case .chargeReminder: return .reminder(on: app.chargeReminderOn, percent: app.chargeReminderTarget)
        case .appCPU(let n, _, _), .appCPUEnd(let n): return (try? running(n)).map { budget($0.id) } ?? .budgets(app.apps.budgetCount)
        case .appCPUEndAll: return .budgets(app.apps.budgetCount)
        case .appMemory(let n, _): return (try? running(n)).map { alert($0.id) } ?? .budgets(0)
        case .profile: return .profile(app.profiles.current?.id)
        case .optimize: return .optimize(app.optimizeOn)
        case .sustained: return .sustained(app.overclockOn)
        case .brightness: return .brightness(on: app.brightnessCeilingOn, battery: app.brightnessCeiling, adapter: app.brightnessCeilingAdapter)
        case .keepAwake: return .awake(app.keepAwakeEnds)
        case .goal, .savedGoal, .goalEnd: return .goal(app.goals.run?.goal.id)
        }
    }
    /// The control a kept value belongs to, as it stands now.
    func now(like s: AssistantSetting) -> AssistantSetting? {
        switch s {
        case .levels: return .levels(Levels(app.config))
        case .gpuMemory: return .gpuMemory(app.config.gpuMemoryMB)
        case .fans: return .fans(one: app.config.fanRPM, each: app.config.fanRPMs)
        case .charge: return chargeNow
        case .reminder: return now(.chargeReminder(nil))
        case .budget(let id, _, _, _): return app.apps.item(id) == nil && app.apps.managed[id] == nil ? nil : budget(id)
        case .budgets: return nil
        case .alert(let id, _): return app.apps.managed[id] == nil ? .alert(app: id, bytes: nil) : alert(id)
        case .profile: return now(.profile(nil))
        case .optimize: return .optimize(app.optimizeOn)
        case .sustained: return .sustained(app.overclockOn)
        case .brightness: return now(.brightness(nil))
        case .awake: return .awake(app.keepAwakeEnds)
        case .goal: return now(.goalEnd)
        }
    }
    private var chargeNow: AssistantSetting {
        guard charge.isBatt, let b = charge.batt else { return .charge(limit: charge.lastAsked?.percent, stopped: false, once: false) }
        return .charge(limit: b.limit, stopped: charge.stopped != nil, once: b.once)
    }
    private func budget(_ id: ProcessIdentity) -> AssistantSetting {
        let m = app.apps.managed[id]
        return .budget(app: id, rule: m?.rule?.id, cores: m?.rule?.budget.cores(logicalCPUs: app.apps.logicalCPUs), endsAt: m?.endsAt)
    }
    private func alert(_ id: ProcessIdentity) -> AssistantSetting { .alert(app: id, bytes: app.apps.managed[id]?.alert?.threshold.bytes(installed: app.apps.installed)) }

    // MARK: doing it

    /// Why an approved step may no longer be done. Everything is looked at again: who holds the control, its value, the app, the heat.
    func refusal(_ s: AssistantStep) async -> String? {
        guard ownsTheScreen() else { return "Somebody else is using the Mac now." }
        await prepare(for: s.actions)
        if let c = s.asks, !app.consent.allows(c) { _ = app.mayUse(c); return "\(c.title) has to be allowed first. Nothing was changed." }
        for a in s.actions where !same(now(a), s.before) { return "It was changed somewhere else since the preview. Nothing was changed from here." }
        do {
            let again = ["cpu", "gpu"].contains(s.actions[0].control) ? try levels(s.actions) : try step(s.actions[0])
            // The end of a goal is a time of day; the rest of its changes must be the ones that were shown.
            let isGoal: Bool = { if case .goal = s.before { return true }; return false }()
            let alike = isGoal ? again.changes.map(\.what) == s.changes.map(\.what) : again.changes == s.changes
            return alike && again.after == s.after ? nil : "The Mac or a setting changed since the preview. Ask again for a new one."
        } catch let n as No { return n.why } catch { return "It cannot be done now." }
    }
    private func same(_ a: AssistantSetting?, _ b: AssistantSetting) -> Bool { a.map { AssistantUndo.same($0, b) } ?? false }
    var ownsTheScreen: () -> Bool = { getuid() < 501 || ConsoleOwner.screen(of: getuid(), console: consoleUser()) == .mine }

    /// Does one approved step and waits until it is read back. The second value is what the control stands at then, for Undo.
    func perform(_ s: AssistantStep) async -> (AssistantOutcome, AssistantSetting?) {
        if let why = await refusal(s) { return (.failed(why), nil) }
        let a = s.actions[0], done = s.changes.map(\.words).joined(separator: "; ")
        switch a {
        case .appCPU(let name, let cores, let minutes):
            guard let i = try? running(name), app.apps.quick.runs(i.id) || app.apps.isPretended, case .success(let b) = CPUBudget.make(cores, .cores, logicalCPUs: app.apps.logicalCPUs) else { return (.failed("The app has quit. Nothing was changed."), nil) }
            let seconds = minutes.map { Double($0) * 60 }
            guard let r = app.apps.setQuick(i, budget: b, endsAt: seconds.map { AppsModel.clock() + $0 }, chosen: seconds) else { return (.failed("The budget was not taken: " + (app.apps.managed[i.id]?.note ?? "no reason was given.")), nil) }
            let there = await wait { self.app.apps.managed[i.id]?.rule?.id == r.id && self.app.apps.managed[i.id]?.status?.state.isLive == true } orEnd: { self.app.apps.managed[i.id]?.rule?.id != r.id || self.app.apps.managed[i.id]?.status?.state == .failed }
            let set = budget(i.id)
            guard there else { return (.failed("The helper did not confirm the budget of \(i.name)." + (app.apps.managed[i.id]?.note.map { " " + $0 } ?? "")), app.apps.managed[i.id]?.rule?.id == r.id ? set : nil) }
            return (.confirmed("\(done). The helper confirmed it."), set)
        case .goal, .savedGoal:
            guard let g = try? goal(a) else { return (.failed("The goal is gone. Nothing was changed."), nil) }
            app.goals.preview(g, once: a != .savedGoal(g.title))
            guard let p = app.goals.plan, p.changes.map(\.what) == s.changes.map(\.what) else { app.goals.dropPreview(); return (.failed("The Mac or a setting changed since the preview. Ask again for a new one."), nil) }
            app.goals.start()
            guard let r = app.goals.run else { app.goals.dropPreview(); return (.failed(app.goals.problem ?? app.goals.outOfDate ?? "The goal did not start. Nothing was changed."), nil) }
            let there = !r.changedLevels ? true : await wait { self.isThere(r.left) }
            guard app.goals.run?.goal.id == r.goal.id else { return (.failed("The goal ended again. " + (app.goals.lastEnd ?? "")), nil) }
            return (there ? .confirmed("\(s.title) is on, \(app.goals.endWords)." + (r.changedLevels ? " The helper confirmed the levels." : "")) : .failed("\(s.title) was started, but the helper did not confirm its levels. They may not be in force. Stop it on the Goals page if in doubt."), .goal(r.goal.id))
        case .appCPUEndAll:
            app.apps.releaseAllBudgets()
            let there = await wait { self.app.apps.budgetCount == 0 && !self.app.apps.managed.values.contains { $0.sending } }
            return (there ? .confirmed("All CPU budgets are released.") : .failed("The helper did not confirm that all budgets ended. The Apps page shows them."), nil)
        case .keepAwake(let m?):
            stayAwake(m)
            guard let end = app.keepAwakeEnds else { return (.failed("macOS did not accept Keep awake."), nil) }
            return (.confirmed("The Mac stays awake until \(end.formatted(date: .omitted, time: .shortened))."), .awake(end))
        default:
            guard let after = s.after else { return (.failed("Nothing was changed."), nil) }
            let o = await put(after, from: s.before)
            switch o {
            case .failed(let why): return (.failed(why), same(now(like: after), s.before) ? nil : now(like: after))
            case .confirmed(let w): return (.confirmed("\(done). \(w)"), now(like: after))
            case .requested(let w): return (.requested("\(done). \(w)"), now(like: after))
            }
        }
    }

    /// Sets a control to an exact value, forwards or back, and reads it back.
    func put(_ v: AssistantSetting, from old: AssistantSetting? = nil) async -> AssistantOutcome {
        let sure = "The helper confirmed it."
        func helper(_ there: @escaping () -> Bool, _ recovery: String) async -> AssistantOutcome {
            await wait(there) ? .confirmed(sure) : .failed("The helper did not confirm it. It may not be in force. \(recovery)")
        }
        switch v {
        case .levels(let l):
            app.profiles.put(goal: l, byItself: false, own: true)
            guard Levels(app.config).on == l.on, !l.on || Levels(app.config) == l else { return .failed("PerfLimiter did not take the values. Nothing was sent.") }
            return await helper({ self.isThere(l) }, ExpertControl.cpuLevel.recovery)
        case .gpuMemory(let mb):
            app.setGPUMemory(mb)
            guard app.config.gpuMemoryMB == mb else { return .failed("PerfLimiter did not take the value. Nothing was sent.") }
            let r = await helper({ self.app.expert.isThere(ExpertChange(control: .gpuMemory, before: nil, after: mb)) }, ExpertControl.gpuMemory.recovery)
            if case .confirmed = r, mb != nil { return .confirmed(sure + " Only programs started from now on see it.") }
            return r
        case .fans(let one, let each):
            if let each { app.setFanSpeeds(each) } else { app.setFanRPM(one) }
            guard app.config.fanRPM == one, app.config.fanRPMs == each else { return .failed("PerfLimiter did not take the speed. Nothing was sent.") }
            let there = { each == nil ? self.app.expert.isThere(ExpertChange(control: .fans, before: nil, after: one)) : self.settled && self.app.helperStatus?.config.fanRPMs == each && self.held("fan.speed") }
            return await helper(there, ExpertControl.fans.recovery)
        case .charge(let limit, let stopped, let once): return await putCharge(limit, stopped: stopped, once: once, from: old)
        case .reminder(let on, let p): app.chargeReminderTarget = p; app.chargeReminderOn = on; return .confirmed("It is saved.")
        case .budget(let id, let rule, let cores, let endsAt):
            guard rule != nil, let cores, let i = app.apps.item(id), endsAt.map({ $0 > AppsModel.clock() + 1 }) ?? true, case .success(let b) = CPUBudget.make(cores, .cores, logicalCPUs: app.apps.logicalCPUs) else {
                app.apps.release(id)
                return await wait { self.app.apps.managed[id]?.rule == nil && self.app.apps.managed[id]?.sending != true } ? .confirmed("The helper confirmed that the budget ended.") : .failed("The helper did not confirm that the budget ended. The Apps page shows it.")
            }
            guard let r = app.apps.setQuick(i, budget: b, endsAt: endsAt, chosen: nil) else { return .failed("The budget from before was not taken.") }
            return await helper({ self.app.apps.managed[id]?.rule?.id == r.id && self.app.apps.managed[id]?.status?.state.isLive == true }, "The Apps page shows it.")
        case .alert(let id, let bytes):
            guard let i = app.apps.item(id) else { return .failed("The app has quit.") }
            app.apps.setAlert(i, bytes.map { MemoryAlertRule(threshold: .bytes($0)) })
            return same(now(like: v), v) ? .confirmed("PerfLimiter watches it itself.") : .failed("The alert was not taken.")
        case .profile(let id):
            if let id { guard let p = app.profiles.settings.profiles.first(where: { $0.id == id }) else { return .failed("The profile is gone.") }; app.profiles.choose(p) } else { app.profiles.leave() }
            guard app.profiles.current?.id == id else { return .failed(app.profiles.blocked ?? "The profile was not taken.") }
            let l = Levels(app.config)
            return await helper({ self.isThere(l) }, ExpertControl.cpuLevel.recovery)
        case .optimize(let on):
            if on { app.startOptimize() } else { app.setEnabled(false) }
            guard app.optimizeOn == on else { return .failed(app.optimizeProblem ?? "Optimize did not \(on ? "start" : "stop").") }
            return await helper({ self.settled && self.app.helperStatus?.config.enabled == on }, "The Optimize page shows it.")
        case .sustained(let on):
            if on { app.startOverclock(fullFans: false, moreGPUMemory: false) } else { app.stopOverclock() }
            guard app.overclockOn == on else { return .failed("Sustained performance did not \(on ? "start" : "stop").") }
            return await helper({ self.settled && self.app.helperStatus?.config.wantsOverclock == on }, "Settings → Limits shows it.")
        case .brightness(let on, let battery, let adapter): app.brightnessCeiling = battery; if let adapter { app.brightnessCeilingAdapter = adapter }; app.brightnessCeilingOn = on; return .confirmed("It is saved.")
        case .awake(let end):
            guard let end, end.timeIntervalSinceNow > 30 else { app.endKeepAwake(.cancelled); return app.keepAwakeEnds == nil ? .confirmed("The Mac may sleep again.") : .failed("Keep awake did not end.") }
            stayAwake(Int((end.timeIntervalSinceNow / 60).rounded(.up)))
            return app.keepAwakeEnds != nil ? .confirmed("Keep awake is on again.") : .failed("macOS did not accept Keep awake.")
        case .goal(let id):
            guard id == nil else { return .failed("A goal is not started again by itself. Start it on the Goals page.") }
            app.goals.stop()
            return await wait { self.app.goals.run == nil && self.settled } ? .confirmed(app.goals.lastEnd ?? "The goal ended.") : .failed("The goal is ending, but the helper has not confirmed that everything went back. The Goals page shows it.")
        case .budgets: return .failed("The budgets of several apps are not set again by themselves. The Apps page has them.")
        }
    }
    private func putCharge(_ limit: Int?, stopped: Bool, once: Bool, from old: AssistantSetting?) async -> AssistantOutcome {
        guard case .charge(let was, let wasStopped, let wasOnce) = old ?? chargeNow else { return .failed("The charge could not be read.") }
        // Another limit during a full charge: batt ends the full charge with it, and it is begun again where it was under way before.
        if once != wasOnce, limit == was { await charge.chargeOnce(once, simulated: simulated) }
        else if stopped, !wasStopped { await charge.stop(simulated: simulated) }
        else if wasStopped, !stopped, charge.stopped?.before == limit { await charge.goOn(simulated: simulated) }
        else if let limit, limit != was { charge.chosen = limit; guard charge.canSet(simulated: simulated) else { return .failed("\(limit) % cannot be set now. The Battery page shows why.") }; await charge.set(simulated: simulated) }
        else if limit != nil, limit == was, once == wasOnce, stopped == wasStopped { return .confirmed("It is set already.") }
        else { return .failed("The limit from before is not known, so it cannot be set again. The Battery page shows what is set.") }
        if once, limit != was, charge.batt?.limit == limit, charge.batt?.once == false { await charge.chargeOnce(true, simulated: simulated) }
        switch charge.step {
        case .failed(let why): return .failed(why)
        case .asked(let p): return .requested("Your shortcut for \(p) % ran without an error. macOS does not tell PerfLimiter what is set, so look in Battery Settings.")
        case .asking: return .failed("There is no answer yet. The Battery page shows it.")
        case .set, .idle:
            guard let b = charge.batt, b.once == once, once || limit == nil || b.limit == limit else { return .failed("batt took the request but reports something else. The Battery page shows it.") }
            return .confirmed((once ? "batt reports one full charge under way." : "batt reports \(ChargeLimitModel.words(b.limit)).") + (b.pending ? " macOS is still changing to it." : ""))
        }
    }

    // MARK: reading back

    private var settled: Bool { app.helperReachable && !app.applying && app.applyWork == nil && app.helperStatus != nil }
    private func held(_ field: String) -> Bool { let f = (app.helperStatus?.fields ?? []).filter { $0.key.field == field }; return !f.isEmpty && f.allSatisfy { $0.state == .applied } }
    private func free(_ field: String) -> Bool { !(app.helperStatus?.fields ?? []).contains { $0.key.field == field && ($0.state == .applied || $0.state == .restorePending) } }
    func isThere(_ l: Levels) -> Bool {
        guard settled, let s = app.helperStatus else { return false }
        guard l.on else { return !s.config.enabled && s.gpuCapW == nil && free("gpu.cap") }
        guard s.config.enabled, s.applied, s.config.cpuLevel == l.cpu else { return false }
        return l.effective.gpu < 100 ? s.config.effectiveGPU == l.effective.gpu && s.gpuCapW != nil && held("gpu.cap") : s.gpuCapW == nil && free("gpu.cap")
    }
    /// Asks the helper again and again for a short while. `orEnd`: it can no longer come true.
    private func wait(_ there: @escaping () -> Bool, orEnd over: () -> Bool = { false }) async -> Bool {
        for _ in 0..<patience.looks {
            try? await Task.sleep(nanoseconds: UInt64(patience.apart * 1e9))
            if there() { return true }
            if over() { return false }
            app.refreshStatus()
        }
        return there()
    }

    // MARK: back

    /// What would go back, for the card. Newer choices of the person are named and stay.
    func undoing(_ records: [AssistantRecord], now at: Date = Date()) async -> AssistantProposal {
        if records.contains(where: { if case .charge = $0.after { return true }; return false }) { await charge.look() }
        if records.contains(where: { if case .budget = $0.after { return true }; if case .alert = $0.after { return true }; return false }) { await app.apps.lookTwice() }
        var steps: [AssistantStep] = [], left: [String] = [], ids: [UUID] = []
        for r in records {
            let is_ = now(like: r.after)
            switch AssistantUndo.verdict(r, now: is_) {
            case .already: left.append("\(r.title): it is as before already.")
            case .newer: left.append("\(r.title): it was changed since or has ended, so it stays as it is.")
            case .back(let to):
                ids.append(r.id)
                steps.append(AssistantStep(actions: [], title: r.title, changes: [GoalChange(r.title, words(is_!), words(to))], before: is_!, after: to, effect: "The value from before the assistant’s change.", tradeoff: "", lasts: "", recovery: ""))
            }
        }
        return AssistantProposal(steps: steps, refused: left, undoes: ids, madeAt: at)
    }
    func undo(_ s: AssistantStep) async -> AssistantOutcome {
        guard let to = s.after, same(now(like: s.before), s.before) else { return .failed("\(s.title) was changed somewhere else meanwhile, so it stays as it is.") }
        let o = await put(to, from: s.before)
        if case .confirmed(let w) = o { return .confirmed("\(s.changes.map(\.words).joined(separator: "; ")). \(w)") }
        return o
    }
    func words(_ s: AssistantSetting) -> String {
        switch s {
        case .levels(let l): return l.on ? "CPU \(l.effective.cpu >= 100 ? "no limit" : "\(l.effective.cpu) %"), GPU \(l.effective.gpu >= 100 ? "no limit" : "\(l.effective.gpu) %")" : "limits off"
        case .gpuMemory(let v): return ExpertControl.gpuMemory.words(v)
        case .fans(let one, let each): return each.map { $0.map { $0.formatted() }.joined(separator: " and ") + " rpm" } ?? ExpertControl.fans.words(one)
        case .charge(let l, let stopped, let once): return once ? "one full charge" : (stopped ? "stopped at " : "") + (l.map(ChargeLimitModel.words) ?? "not known")
        case .reminder(let on, let p): return on ? "at \(Int(p)) %" : "off"
        case .budget(_, _, let c, _): return c.map(Self.cores) ?? "no budget"
        case .budgets(let n): return n == 1 ? "1 budget" : "\(n) budgets"
        case .alert(_, let b): return b.map { "above " + ByteWords.short($0) } ?? "off"
        case .profile(let id): return id.flatMap { i in app.profiles.settings.profiles.first { $0.id == i }?.name } ?? "none"
        case .optimize(let on), .sustained(let on): return on ? "on" : "off"
        case .brightness(let on, let v, _): return on ? "at most \(Int(v)) %" : "off"
        case .awake(let d): return d.map { "until " + $0.formatted(date: .omitted, time: .shortened) } ?? "off"
        case .goal(let id): return id == nil ? "none" : "on"
        }
    }
}

enum ByteWords {
    static func short(_ b: UInt64) -> String { String.localizedStringWithFormat(b >= 10_000_000_000 ? "%.0f GB" : "%.1f GB", Double(b) / 1e9) }
}
extension String { var nonEmpty: String? { isEmpty ? nil : self } }
