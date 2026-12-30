// GoalPlan.swift: from a goal and the Mac as it is now to the exact changes, before anything is
// changed. The same goal and the same situation always give the same plan, and a plan never changes
// once it is made: when the Mac, the power source, the person or a setting is no longer the one it
// was made for, it is out of date and a new one is needed. Pure.
import Foundation

/// An app with a CPU budget of its own, and what a "Never pause" entry can know it by.
public struct BudgetedApp: Equatable, Sendable {
    public var name: String, path: String
    /// What the app folders it lies in call themselves, by their path.
    public var shownNames: [String: [String]]
    public init(_ name: String, path: String = "", shownNames: [String: [String]] = [:]) { self.name = name; self.path = path; self.shownNames = shownNames }
    /// The helper's own rule: an entry also covers what lies inside the app of that name, and ends its budget.
    func isCovered(by entry: String) -> Bool {
        NeverSlow.lists(name: name, path: path, entries: NeverSlow.entries([entry]), shownNames: { shownNames[$0] ?? [] })
    }
}

/// The Mac as it is when a plan is made.
public struct GoalSituation: Equatable, Sendable {
    /// This Mac and its macOS, and whose settings these are. Compared only, never shown or saved.
    public var device = "", owner = ""
    public var helperReady = true
    public var levels: Levels
    public var timeBudgetOn = true
    public var lowPowerAtOrBelow: Int?
    public var backgroundAtOrBelow = -1
    /// The person's own "Never pause" list.
    public var neverPause: [String] = []
    /// Apps with a CPU budget of their own.
    public var budgeted: [BudgetedApp] = []
    /// Controls that are held and that no goal touches, in words.
    public var held: [String] = []
    public var profile: String?
    /// Why this Mac cannot take a GPU limit now; nil when it can.
    public var gpuUnavailable: String?
    /// The experimental GPU limit was allowed once.
    public var gpuAllowed = true
    /// The brightness ceiling is part of "Limit performance", so switching that on applies it.
    public var brightnessCeiling = false
    public var extraBrightness = false
    /// Keep awake as the person has set it.
    public var awakeUntil: Date?
    public var battery: BatteryPower
    public var now: Date
    public var calendar: Calendar
    /// Says how the person writes a time: "17:00" or "5:00 PM".
    public var locale: Locale
    public init(levels: Levels, battery: BatteryPower, now: Date, calendar: Calendar = .current, locale: Locale = .current) {
        self.levels = levels; self.battery = battery; self.now = now; self.calendar = calendar; self.locale = locale
    }

    func rule(_ l: Levels) -> CPULevelRule {
        CPULevelRule(level: l.effective.cpu, timeBudgetOn: timeBudgetOn, lowPowerAtOrBelow: lowPowerAtOrBelow, backgroundAtOrBelow: backgroundAtOrBelow)
    }
    func asksForLowPower(_ l: Levels) -> Bool { l.on && rule(l).asksForLowPowerMode }
    /// "17:03", or "tomorrow 07:00", seen from `now`.
    public func clock(_ d: Date) -> String {
        let time = GoalEnd.time(d, locale: locale, zone: calendar.timeZone)
        if calendar.isDate(d, inSameDayAs: now) { return time }
        if let next = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(d, inSameDayAs: next) { return "tomorrow " + time }
        return d.formatted(Date.FormatStyle(locale: locale, timeZone: calendar.timeZone).weekday(.abbreviated)) + " " + time
    }
    public func endWords(_ end: Date?) -> String { end.map { "until " + clock($0) } ?? "until you stop it" }
    /// What a plan depends on. The readings that change all the time are left out: a plan's own expiry covers them.
    var basis: GoalSituation {
        var s = self
        s.now = .distantPast
        s.battery = BatteryPower(hasBattery: battery.hasBattery, onAC: battery.onAC)
        return s
    }
}

public struct GoalChange: Codable, Equatable, Hashable, Sendable {
    public let what: String, from: String, to: String
    static let awake = "Sleep when idle", neverPause = "Never pause "
    /// `end` = "until 17:00".
    public static func keptAwake(_ end: String) -> GoalChange { GoalChange(awake, "as macOS decides", "kept awake " + end) }
    public init(_ what: String, _ from: String, _ to: String) { self.what = what; self.from = from; self.to = to }
    public var words: String { "\(what): \(from) → \(to)" }
}

public struct GoalPlan: Equatable, Sendable {
    public let goal: Goal
    /// Everything that would be different, exactly.
    public let changes: [GoalChange]
    /// The controls those changes need. Pressing Start approves these and no others.
    public let controls: [GoalControl]
    /// What is asked for. The same as now when the goal leaves the limits alone.
    public let levels: Levels
    /// Names that are added to "Never pause".
    public let addsNeverPause: [String]
    public let keepsAwake: Bool
    /// Wishes that lost to something more important, and what could not be done.
    public let conflicts: [String]
    /// Why it cannot start.
    public let problems: [String]
    /// What it costs, in words. No figure is given because none was measured.
    public let tradeoffs: [String]
    /// What stays as it is.
    public let stays: [String]
    /// What this rests on.
    public let evidence: [String]
    public let stops: [String]
    public let deadline: BatteryDeadline?
    /// The GPU limit is left out until it is allowed.
    public let wantsGPUConsent: Bool
    public let madeAt: Date
    public let endsAt: Date?
    public let endWords: String
    fileprivate let basis: GoalSituation

    /// A preview is good for five minutes, and never longer than the goal itself.
    public static let goodFor: TimeInterval = 300
    public var expiresAt: Date { min(madeAt.addingTimeInterval(Self.goodFor), endsAt ?? .distantFuture) }

    public var canStart: Bool { problems.isEmpty && !changes.isEmpty }
    public var changesLevels: Bool { levels != basis.levels }
    /// Needs the helper to be carried out.
    public var usesHelper: Bool { changesLevels || !addsNeverPause.isEmpty }

    /// Why this plan may no longer be started; nil while it may.
    public func outOfDate(goal now: Goal?, in s: GoalSituation) -> String? {
        let b = s.basis
        guard let now else { return "This goal was deleted." }
        if !now.asksTheSame(as: goal) { return "The goal was changed." }
        if b.device != basis.device { return "This is not the Mac or the macOS version the preview was made on." }
        if b.owner != basis.owner { return "Somebody else is using the Mac now." }
        if b.battery.onAC != basis.battery.onAC || b.battery.hasBattery != basis.battery.hasBattery { return "The power source changed." }
        if b != basis { return "A setting changed." }
        if !s.calendar.isDate(s.now, inSameDayAs: madeAt) { return "It is a new day." }       // "tomorrow" is wrong now
        if let e = endsAt, s.now >= e { return "The end time of this goal has passed." }
        if s.now >= expiresAt || s.now < madeAt { return "The preview is more than five minutes old." }
        return nil
    }
}

extension Goal {
    /// The same apart from its name and what was agreed to.
    public func asksTheSame(as o: Goal) -> Bool {
        var a = self, b = o
        a.name = ""; b.name = ""; a.consent = nil; b.consent = nil
        return a == b
    }
}

extension GoalPlanner {
    /// What the rules come to for one limit, starting from `now`. The least change that fits is made.
    struct Settled: Equatable { var level: Int; var ruled = false; var contradiction: String?; var leftOut: [String] = [] }
    static func settle(_ part: GoalRule.Part, must: [GoalRule], prefers: [GoalRule], now: Int) -> Settled {
        var out = Settled(level: now), low: GoalRule?, high: GoalRule?
        /// The accepted rule that `r` cannot be met together with.
        func against(_ r: GoalRule) -> GoalRule? {
            switch r.bound {
            case .atLeast: if let h = high, r.level > h.level { return h }
            case .atMost: if let l = low, r.level < l.level { return l }
            }
            return nil
        }
        func take(_ r: GoalRule) {
            out.ruled = true
            switch r.bound {
            case .atLeast: if r.level > (low?.level ?? -1) { low = r }
            case .atMost: if r.level < (high?.level ?? 101) { high = r }
            }
        }
        for r in must where r.part == part {
            if let o = against(r) { out.contradiction = "“\(o.words)” and “\(r.words)” must both hold, and they cannot."; return out }
            take(r)
        }
        for r in prefers where r.part == part {
            if let o = against(r) { out.leftOut.append("“\(r.words)” is left out: “\(o.words)” comes first.") } else { take(r) }
        }
        out.level = min(max(now, low?.level ?? 0), high?.level ?? 100)
        return out
    }

    /// What setting the limits from `before` to `after` changes, in the order it is shown.
    public static func levelChanges(from before: Levels, to after: Levels, _ s: GoalSituation) -> [GoalChange] {
        var out: [GoalChange] = []
        let now = before.effective, then = after.effective
        func words(_ v: Int) -> String { v >= 100 ? "no limit" : "\(v) %" }
        if after.on != before.on { out.append(GoalChange("Limit performance", before.on ? "on" : "off", after.on ? "on" : "off")) }
        if then.cpu != now.cpu { out.append(GoalChange("CPU limit", words(now.cpu), words(then.cpu))) }
        if then.gpu != now.gpu { out.append(GoalChange("GPU limit", words(now.gpu), words(then.gpu))) }
        if before.linked, !after.linked { out.append(GoalChange("Link CPU and GPU", "on", "off")) }
        let asked = s.asksForLowPower(before), asks = s.asksForLowPower(after)
        if asked != asks { out.append(GoalChange("Low Power Mode", asked ? "asked for" : "not asked for", asks ? "asked for, by your setting for low CPU levels" : "no longer asked for")) }
        if after.on, !before.on, s.brightnessCeiling {
            out.append(GoalChange("Brightness ceiling", "not applied", "applied, because it belongs to Limit performance"))
            if s.extraBrightness { out.append(GoalChange("Extra brightness", "on", "off, because of the ceiling. It does not come back by itself")) }
        }
        return out
    }

    /// With these settings a CPU level pauses nothing and asks for no Low Power Mode.
    public static func cpuLevelDoesNothing(_ level: Int, _ s: GoalSituation) -> Bool {
        let rule = s.rule(Levels(on: true, cpu: level, gpu: 100))
        return !rule.pausesApps && !rule.asksForLowPowerMode
    }

    public static func plan(_ wanted: Goal, _ s: GoalSituation) -> GoalPlan {
        let goal = wanted.tidied, now = s.levels.effective
        var changes: [GoalChange] = [], conflicts: [String] = [], problems: [String] = [], tradeoffs: [String] = [], stays: [String] = []
        var controls: Set<GoalControl> = [], consent = false
        let endsAt = goal.end.date(from: s.now, calendar: s.calendar)

        // The two limits.
        func limit(_ part: GoalRule.Part, _ current: Int) -> Int {
            let r = settle(part, must: goal.must, prefers: goal.prefers, now: current)
            if let c = r.contradiction { problems.append(c); return current }
            conflicts += r.leftOut
            guard r.level != current else { return current }
            var why: String?
            if !goal.allowed.contains(part.control) { why = "this goal may not change the \(part.control.title)" }
            else if part == .gpu, r.level < 100, let g = s.gpuUnavailable { why = g.hasSuffix(".") ? String(g.dropLast()) : g }
            else if part == .gpu, r.level < 100, !s.gpuAllowed { why = "the GPU limit is experimental and you have not allowed it yet"; consent = true }
            else if part == .cpu, r.level < 100 {
                var l = Levels(on: true, cpu: r.level, gpu: 100)
                l.linked = false
                let rule = s.rule(l)
                if !rule.pausesApps, !rule.asksForLowPowerMode { why = "with your settings a CPU limit changes nothing: the time budget is off and Low Power Mode is not asked for at this level" }
            }
            guard let why else { controls.insert(part.control); return r.level }
            // What must hold and does not is a reason not to start; a wish is only left out.
            if let broken = goal.must.first(where: { $0.part == part && !$0.holds(current) }) { problems.append("“\(broken.words)” must hold, but \(why).") }
            else { conflicts.append("The \(part.control.title) stays as it is: \(why).") }
            return current
        }
        let cpu = limit(.cpu, now.cpu), gpu = limit(.gpu, now.gpu)
        var levels = s.levels
        if problems.isEmpty, cpu != now.cpu || gpu != now.gpu {
            levels = Levels(on: s.levels.on || cpu < 100 || gpu < 100, cpu: cpu, gpu: gpu, linked: s.levels.on && s.levels.linked && cpu == gpu)
            changes += levelChanges(from: s.levels, to: levels, s)
            let asked = s.asksForLowPower(s.levels), asks = s.asksForLowPower(levels)
            if cpu < now.cpu {
                tradeoffs.append(s.rule(levels).pausesApps ? "Busy apps are paused for part of the time. Builds, exports and other CPU work take longer, and sound can stutter."
                                                           : "CPU work takes longer.")
                if s.rule(levels).usesBackgroundPriority { tradeoffs.append("Busy apps also get background priority, which can slow their disk and network use.") }
            }
            if gpu < now.gpu { tradeoffs.append("Games, video effects and local models run slower, and drawing can stutter.") }
            if cpu > now.cpu || gpu > now.gpu { tradeoffs.append("With less held back, the Mac can use more power and get warmer and louder.") }
            if asks, !asked { tradeoffs.append("Low Power Mode slows the whole Mac and may lower the display’s refresh rate.") }
        }

        // Who is not paused.
        let own = Set(s.neverPause.map { $0.lowercased() })
        var adds: [String] = []
        if goal.allowed.contains(.neverPause) {
            for a in goal.neverPause where !own.contains(a.lowercased()) {
                guard let b = s.budgeted.first(where: { $0.isCovered(by: a) }) else { adds.append(a); continue }
                let which = b.name.lowercased() == a.lowercased() ? "\(a) has" : "\(a) also stands for \(b.name), which has"
                conflicts.append("\(which) a CPU budget of its own. That stays, so \(a) is not added to Never pause.")
            }
        }
        if s.neverPause.count + adds.count > AppRuleBook.maxExcluded { adds = []; conflicts.append("Your Never pause list is full, so no app is added.") }
        if !adds.isEmpty {
            controls.insert(.neverPause)
            changes += adds.map { GoalChange(GoalChange.neverPause + $0, "off", "on") }
            if s.rule(levels).pausesApps, levels.on { tradeoffs.append("Apps that are never paused can take the CPU above its limit.") }
        }

        // Awake.
        var awake = false
        if goal.stayAwake, goal.allowed.contains(.keepAwake) {
            if let until = s.awakeUntil {
                if endsAt.map({ until < $0 }) ?? true { conflicts.append("Your own Keep awake stays as you set it and ends at \(s.clock(until)), before this goal does.") }
                else { stays.append("Keep awake is on already, until \(s.clock(until))") }
            } else if let e = endsAt {
                awake = true; controls.insert(.keepAwake)
                changes.append(.keptAwake(s.endWords(e)))
                tradeoffs.append("An awake Mac uses more energy than a sleeping one. Closing the lid still puts it to sleep.")
            } else { conflicts.append("Keeping the Mac awake needs an end time, so it is left out.") }
        }

        // The battery.
        var deadline: BatteryDeadline?
        if goal.task == .batteryDeadline {
            if let e = endsAt {
                let d = BatteryDeadline(s.battery, reservePercent: goal.reservePercent, now: s.now, end: e, clock: s.clock)
                deadline = d
                if let p = d.problem { problems.append(p) }
                else if d.standing == .over { tradeoffs.append("Whether these limits are enough is not known. Compare the figures again after a few minutes; a darker screen and fewer open apps help too.") }
            } else { problems.append("A battery deadline needs an end time.") }
        }

        let usesHelper = levels != s.levels || !adds.isEmpty
        if usesHelper, !s.helperReady { problems.append("These changes need the helper: Settings → Helper.") }

        stays = s.held + stays
        if let p = s.profile { stays.append("The profile “\(p)” waits and is back when the goal ends") }

        var evidence = ["The changes are read from your settings as they are now."]
        if goal.must.contains(where: { $0.level < 100 }) || !goal.prefers.isEmpty { evidence.append("The levels are starting points you can change. They were not measured on this Mac.") }
        if goal.task == .localAI { evidence.append("If you have measured runs of your model, Compare runs (Settings → AI models) shows which GPU level kept its speed.") }
        if goal.task == .quiet { evidence.append("macOS decides how fast the fans turn. Less work usually means less heat, but how quiet it gets is not known beforehand.") }

        var stops = [endsAt.map { "at \(s.clock($0))" } ?? "only when you stop it", "when you press Stop, Restore everything or quit PerfLimiter"]
        if levels != s.levels { stops.append("when you move a limit yourself, switch limits off, choose a profile, or start Sustained performance, and what you chose stays") }
        if usesHelper { stops.append("when the helper stops answering. The rest then goes back as soon as it answers again") }
        if goal.task == .batteryDeadline { stops.append("when the power adapter is connected") }

        let may = problems.isEmpty                       // a plan that cannot start asks for nothing
        return GoalPlan(goal: goal, changes: may ? changes : [], controls: may ? GoalControl.allCases.filter(controls.contains) : [], levels: may ? levels : s.levels,
                        addsNeverPause: may ? adds : [], keepsAwake: may && awake, conflicts: conflicts, problems: problems, tradeoffs: may ? tradeoffs : [],
                        stays: stays, evidence: evidence, stops: stops, deadline: deadline, wantsGPUConsent: consent, madeAt: s.now, endsAt: endsAt,
                        endWords: s.endWords(endsAt), basis: s.basis)
    }
}
