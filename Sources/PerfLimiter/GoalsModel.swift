// GoalsModel.swift: previews, starts and ends a goal. The limits go through the one way profiles use
// (ProfilesModel.put), the "Never pause" list and Keep awake through the calls their own controls use;
// there is no second way to the helper here. A goal lies over the profile in use, which waits.
import Foundation
import Combine
import PerfLimiterCore
import PerfLimiterShared

/// Runs one goal at a time with whatever it is given, so that tests need no app and no Mac.
@MainActor final class GoalsModel: ObservableObject {
    struct Hands {
        /// `readings` also asks for the battery's energy and recent use, which take a look at the history.
        var situation: (_ readings: Bool) -> GoalSituation
        /// Why no goal may start right now.
        var blocked: () -> String? = { nil }
        var levels: () -> Levels
        /// The profiles' way to the limits: the levels, whether nobody asked for them just now, and whether they are the person's own again.
        var apply: (_ levels: Levels, _ byItself: Bool, _ own: Bool) -> Void
        var neverPause: () -> [String] = { [] }
        var setNeverPause: ([String]) -> Void = { _ in }
        var awakeUntil: () -> Date? = { nil }
        /// The end of the Keep awake that was started; nil when macOS refused.
        var stayAwake: (_ minutes: Int) -> Date? = { _ in nil }
        var endAwake: () -> Void = {}
        /// Why there is no Keep awake now, or none of the goal's own.
        var awakeEnd: () -> KeepAwake.End? = { nil }
        /// The helper answers, and since it does its setting was read and is the one shown.
        var ready: () -> Bool = { true }
        /// The helper holds what the app shows, and nothing is on its way.
        var settled: () -> Bool = { true }
        /// There is no helper any more, so nothing of a goal can be left.
        var gone: () -> Bool = { false }
        /// PerfLimiter itself is moving the limits (a comparison, a measurement).
        var switching: () -> Bool = { false }
        var screen: () -> ConsoleOwner.Screen = { .mine }
        /// Something else stays held once the limits are off: the fans, the GPU memory, Sustained performance.
        var holdsMore: () -> Bool = { false }
        var save: ([Goal]) -> Void = { _ in }
        /// Writes down what is about to change, or (nil) that nothing is left. False = it could not be written.
        var journal: (GoalRun?) -> Bool = { _ in true }
        /// The app is quitting: hand the setting to the helper before returning.
        var deliver: () -> Void = {}
        /// Controls whose restore macOS has not confirmed.
        var pending: () -> [String] = { [] }
        var readBack: () -> String = { "" }
        /// Puts up the one-time question about the experimental GPU limit.
        var askGPU: () -> Void = {}
        /// Somebody can see the page or the panel.
        var watched: () -> Bool = { true }
        var log: (String) -> Void = { _ in }
        /// Calls back when the limits change. Only used while a goal is on.
        var watch: (@escaping () -> Void) -> AnyCancellable? = { _ in nil }
        /// A goal began or ended: the profiles' page says so too.
        var noted: () -> Void = {}
        /// The limits were moved or switched off by hand under the goal, so no profile that fits now may undo that.
        var handTookOver: () -> Void = {}
    }

    @Published private(set) var goals: [Goal]
    /// The preview on screen. It never changes: it is made again, or it is out of date.
    @Published private(set) var plan: GoalPlan?
    @Published private(set) var outOfDate: String?
    @Published private(set) var run: GoalRun? { didSet { if run?.goal.id != oldValue?.goal.id { hands.noted() } } }
    /// "until 17:00", kept true past midnight by `tick`.
    @Published private(set) var endWords = ""
    /// Ended, and what it changed is not put back yet.
    @Published private(set) var ending: GoalEnding?
    @Published private(set) var deadline: BatteryDeadline?
    @Published private(set) var lastEnd: String?
    @Published private(set) var pending: [String] = []
    @Published var problem: String?
    /// The goal deleted last and where it stood, until the page closes or another one is deleted.
    @Published private(set) var deleted: (goal: Goal, at: Int)?
    private let hands: Hands
    private var once: Goal?
    private var watching: AnyCancellable?
    /// Handed back, and the helper has not confirmed it. Its record stays until then.
    private var sent: GoalRun?
    /// While a goal waits to be put right, the limits were seen off. Limits that are on after that are the person's.
    private var seenOff = false

    /// `left` = a goal that was on when PerfLimiter last stopped without ending it.
    init(goals: [Goal], left: GoalRun? = nil, hands: Hands, problem: String? = nil) {
        self.goals = goals; self.hands = hands; self.problem = problem
        run = left; ending = left == nil ? nil : .interrupted
    }

    /// The limits a goal lies over; nil while none is on.
    var beneath: Levels? { run?.before }
    var setsLevels: Bool { run?.changedLevels == true }
    /// What the goal has in force, for the page.
    var changes: [GoalChange] { run.map { $0.changes + ($0.awakeUntil == nil ? [] : [.keptAwake(endWords)]) } ?? [] }
    var blocked: String? { hands.blocked() }
    var readBack: String { hands.readBack() }
    func askGPU() { hands.askGPU() }

    // MARK: preview

    /// `once`: a goal that is not in the list and is not saved, made for one start (the assistant's "for two hours").
    func preview(_ g: Goal, once: Bool = false) {
        guard run == nil else { return }
        self.once = once ? g : nil
        problem = nil; lastEnd = nil; outOfDate = nil
        plan = GoalPlanner.plan(g, hands.situation(true))
    }
    /// Leave unchanged.
    func dropPreview() { plan = nil; outOfDate = nil; once = nil }
    private func checkPreview() {
        guard let p = plan else { return }
        let why = p.outOfDate(goal: once ?? goals.first { $0.id == p.goal.id }, in: hands.situation(false))
        if why != outOfDate { outOfDate = why }
    }

    // MARK: start

    /// The person approved the preview on screen: exactly that is done.
    func start() {
        checkPreview()
        guard run == nil, let p = plan, p.canStart, outOfDate == nil else { return }
        if let why = hands.blocked() { problem = why; return }
        let s = hands.situation(false), now = s.now
        var r = GoalRun(p, before: hands.levels(), at: now)
        r.goal.name = goals.first { $0.id == p.goal.id }?.title ?? r.goal.name
        guard hands.journal(r) else { problem = "Your setting from before could not be written down, so nothing was changed."; return }
        plan = nil; once = nil; problem = nil; lastEnd = nil; pending = []; sent = nil; seenOff = false
        if p.keepsAwake, let end = p.endsAt {
            r.awakeUntil = hands.stayAwake(max(Int((end.timeIntervalSince(now) / 60).rounded(.up)), 1))
            if r.awakeUntil == nil {
                problem = (hands.awakeEnd() == .tooHot ? "macOS reports that the Mac is too hot, so it is not kept awake" : "macOS did not accept Keep awake") + " and may still sleep."
                if r.changes.isEmpty { problem! += " That was all this goal would change, so it was not started."; _ = hands.journal(nil); return }
            }
            _ = hands.journal(r)
        }
        deadline = p.deadline; endWords = s.endWords(r.endsAt)
        run = r                                            // first, so that the profile in use waits
        if !r.addedNeverPause.isEmpty { hands.setNeverPause(hands.neverPause() + r.addedNeverPause) }
        if r.changedLevels { hands.apply(r.left, false, false) }
        if let i = goals.firstIndex(where: { $0.id == p.goal.id }) { goals[i].consent = GoalConsent(controls: p.controls, at: now); hands.save(goals) }
        let l = r.left.effective
        hands.log("Goal “\(r.goal.name)” started, \(endWords)" + (r.changedLevels ? " (CPU \(l.cpu) %, GPU \(l.gpu) %)." : "."))
        watching = hands.watch { [weak self] in self?.look() }
    }

    // MARK: end

    func stop() { finish(.stopped) }
    /// Another choice made in PerfLimiter takes its place, by the ordinary way.
    func giveWay() { finish(.replaced) }

    /// The profile that waited under the goal was dropped. The goal goes on, and ends with `own` instead.
    func lie(over own: Levels) {
        guard run != nil, setsLevels else { return }
        run?.lie(over: own, in: hands.situation(false))
        _ = hands.journal(run)
    }
    /// Optimize or Sustained performance takes the limits over. A goal that set none goes on beside it.
    func limitsTaken() { dropPreview(); if setsLevels { abandon() } }

    /// Everything is being released, or the limits are taken over: the sliders and lists go
    /// back, and nothing is switched on or off, because the caller does that.
    func abandon(_ why: GoalEnding = .replaced) {
        dropPreview()
        guard run != nil else { return }
        if waits { ending = ending ?? why; return }
        handBack(why, switching: false)
    }
    /// Before the goodbye, after which the helper takes nothing more from this app. What cannot be handed
    /// back now stays written down for the next launch.
    func quitting() {
        if run != nil, !waits { handBack(ending ?? .quit) }
        guard sent != nil, hands.ready() else { return }
        hands.deliver()
        confirmed()
    }
    private func confirmed() { sent = nil; _ = hands.journal(nil) }

    /// The helper's setting was read for the first time since a launch or an outage. What is left of a goal
    /// goes back at once, before anybody can take its levels for their own.
    func helperBack() {
        if let r = sent, run == nil {
            // The helper went away with the request, or refused it, and still has the goal's values.
            if r.isLeft(in: hands.levels(), neverPause: hands.neverPause()) { sent = nil; run = r; ending = .helperLost } else { confirmed() }
        }
        if ending != nil { putRight() }
    }
    private func putRight() {
        if let r = run, r.left.on, hands.ready(), !hands.switching(), !hands.levels().on { seenOff = true }
        if let e = ending, !waits { handBack(e) }
    }

    /// Something of the goal is with the helper, and it cannot be told now.
    private var waits: Bool {
        if hands.switching() || (run?.usesHelper == true && !hands.ready()) { return true }
        switch hands.screen() {
        case .mine: return false
        case .another: return true
        // At the login window the helper lets nothing be switched on, but it does let everything be switched off.
        // A request that still holds something counts as switching on, so it waits for the person.
        case .nobody:
            if run?.usesHelper == true, hands.holdsMore() { return true }
            return run.map { goesBack($0, from: hands.levels()).on } ?? true
        }
    }
    private func goesBack(_ r: GoalRun, from now: Levels) -> Levels {
        r.changedLevels && seenOff && now.on ? now : r.handingBack(from: now)
    }

    private func finish(_ why: GoalEnding) {
        guard run != nil else { return }
        if ending == nil { ending = why }
        if !waits { handBack(ending ?? why) }
    }

    private func handBack(_ why: GoalEnding, switching: Bool = true) {
        guard let r = run else { return }
        watching = nil
        // First, so that the note about the limits does not say that it is still on.
        if let mine = r.awakeUntil, hands.awakeUntil() == mine { hands.endAwake() }
        let list = hands.neverPause(), names = r.neverPause(from: list)
        if names != list { hands.setNeverPause(names) }
        let now = hands.levels()
        var back = goesBack(r, from: now)
        if !switching { back.on = now.on }
        // Said again also when only the list changed, so that the request counts as what it is.
        if r.usesHelper, back != now || names != list { hands.apply(back, !why.byPerson, true) }
        run = nil; ending = nil; deadline = nil; problem = nil; seenOff = false
        if r.usesHelper, !hands.settled() { sent = r } else { confirmed() }
        lastEnd = r.ended(why)
        if why == .limitsOff || why == .changedByHand { hands.handTookOver() }
        hands.log("Goal ended. \(why.words)")
    }

    /// The limits may have changed: a choice made by hand wins, and the goal is over.
    func look() {
        guard let r = run, ending == nil, !waits, let why = r.changed(hands.levels()) else { return }
        finish(why)
    }

    /// With the app's own readings; there is no timer here.
    func tick() {
        if plan != nil { checkPreview() }
        if sent != nil, hands.settled() { confirmed() }
        if lastEnd != nil { let p = hands.pending(); if p != pending { pending = p } }
        guard let r = run else { return }
        if r.usesHelper, hands.gone() {
            _ = hands.journal(nil); watching = nil
            if let mine = r.awakeUntil, hands.awakeUntil() == mine { hands.endAwake() }
            run = nil; ending = nil; deadline = nil
            lastEnd = r.ended(.helperLost) + " There is no helper any more, so none of its limits is left."
            return
        }
        if ending != nil { putRight(); return }
        if hands.screen() == .another { ending = .otherPerson; return }
        if r.usesHelper, !hands.ready(), !hands.switching() {
            // A silent helper cannot have changed what the app shows: that was the person.
            let why = r.changed(hands.levels()) ?? .helperLost
            ending = why; hands.log("Goal ended. \(why.words)"); return
        }
        look()
        guard run != nil else { return }
        let s = hands.situation(r.goal.task == .batteryDeadline && hands.watched())
        if let e = r.endsAt, s.now >= e { finish(.timeUp); return }
        let words = s.endWords(r.endsAt)
        if words != endWords { endWords = words }
        if let mine = r.awakeUntil, hands.awakeUntil() != mine {
            // Over early, or set anew by the person: it is not the goal's any more.
            let why = hands.awakeUntil() != nil ? "Keep awake is now as you set it yourself." : "Keep awake has ended, so this Mac may sleep. " + (hands.awakeEnd()?.rawValue ?? "")
            run?.awakeUntil = nil
            if r.changes.isEmpty { finish(.awakeOver); lastEnd? += " " + why; return }
            problem = why; _ = hands.journal(run)
        }
        if r.goal.task == .batteryDeadline {
            if s.battery.onAC { finish(.adapter); return }
            if hands.watched(), let e = r.endsAt {
                let d = BatteryDeadline(s.battery, reservePercent: r.goal.reservePercent, now: s.now, end: e, clock: s.clock)
                if d != deadline { deadline = d }
            }
        }
    }

    // MARK: the list

    func add(_ task: GoalTask) {
        guard goals.count < GoalStore.mostGoals else { return }
        var g = Goal.example(task, id: UUID().uuidString)
        g.name = freeName(g.name)
        goals.append(g); hands.save(goals)
    }
    func duplicate(_ g: Goal) {
        guard goals.count < GoalStore.mostGoals, let i = goals.firstIndex(where: { $0.id == g.id }) else { return }
        var copy = goals[i]
        copy.id = UUID().uuidString; copy.name = freeName(copy.name); copy.consent = nil
        goals.insert(copy, at: i + 1); hands.save(goals)
    }
    func delete(_ g: Goal) {
        if run?.goal.id == g.id { stop() }                 // what it changed goes back all the same
        guard let i = goals.firstIndex(where: { $0.id == g.id }) else { return }
        deleted = (goals[i], i)
        goals.remove(at: i); hands.save(goals)
        checkPreview()
    }
    /// Back where it stood, with everything set in it. It is not started again.
    func undoDelete() {
        guard let d = deleted, goals.count < GoalStore.mostGoals else { return }
        goals.insert(d.goal, at: min(d.at, goals.count)); hands.save(goals)
        deleted = nil
    }
    func forgetDeleted() { if deleted != nil { deleted = nil } }
    /// A changed goal has not been agreed to yet. Its name alone does not count.
    func change(_ id: String, _ edit: (inout Goal) -> Void) {
        guard let i = goals.firstIndex(where: { $0.id == id }) else { return }
        var g = goals[i]
        edit(&g)
        guard g != goals[i] else { return }
        if !g.asksTheSame(as: goals[i]) { g.consent = nil }
        goals[i] = g; hands.save(goals)
        if run?.goal.id == id, run?.goal.name != g.title { run?.goal.name = g.title }
        checkPreview()
    }
    /// The name was typed to the end: empty or endless ones are put right.
    func nameTyped(_ id: String) { change(id) { $0.name = $0.title } }
    /// "Quiet 2" when there is a "Quiet".
    private func freeName(_ n: String) -> String {
        let taken = Set(goals.map(\.name))
        if !taken.contains(n) { return n }
        let last = n.split(separator: " ").last.flatMap { Int($0) }, stem = last == nil ? n : n.split(separator: " ").dropLast().joined(separator: " ")
        return (2...).lazy.map { "\(stem) \($0)" }.first { !taken.contains($0) }!
    }
}

// MARK: - the app

extension AppModel {
    private static func supportFile(_ name: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PerfLimiter/" + name)
    }
    /// The goal that is on, written down before it changes anything.
    static var goalJournal: URL { supportFile("goal-on.json") }

    func makeGoals() -> GoalsModel {
        let store = GoalStore(path: Self.supportFile("goals.json").path), loaded = store.load()
        let left = (try? Data(contentsOf: Self.goalJournal)).flatMap { try? JSONDecoder().decode(GoalRun.self, from: $0) }
        return GoalsModel(goals: loaded.goals, left: left, hands: goalHands(store, damaged: loaded.problem != nil), problem: loaded.problem)
    }
    func goalHands(_ store: GoalStore, damaged: Bool = false) -> GoalsModel.Hands {
        var damaged = damaged
        return .init(
            situation: { [weak self] readings in self?.goalSituation(readings: readings) ?? GoalSituation(levels: Levels(on: false, cpu: 100, gpu: 100), battery: BatteryPower(hasBattery: false, onAC: true), now: Date()) },
            blocked: { [weak self] in
                guard let self else { return nil }
                if self.optimizeOn { return "Optimize is on and decides by itself. Turn it off to use a goal." }
                if self.overclockOn { return "Sustained performance is on. Turn it off to use a goal." }
                if self.trials.underWay { return "A comparison is running." }
                if self.checking || self.calibrating { return "A measurement is running." }
                if self.applying { return "A change is still being applied. Try again in a moment." }
                return nil
            },
            levels: { [weak self] in self?.profiles.levelsNow ?? Levels(on: false, cpu: 100, gpu: 100) },
            apply: { [weak self] l, byItself, own in self?.profiles.put(goal: l, byItself: byItself, own: own) },
            neverPause: { [weak self] in self?.config.excludedApps ?? [] },
            setNeverPause: { [weak self] list in self?.update { $0.excludedApps = list } },
            awakeUntil: { [weak self] in self?.keepAwakeEnds },
            stayAwake: { [weak self] minutes in self?.startKeepAwake(minutes: minutes); return self?.keepAwakeEnds },
            endAwake: { [weak self] in self?.endKeepAwake(.goalOver) },
            awakeEnd: { [weak self] in self?.keepAwakeEnded.flatMap(KeepAwake.End.init) },
            ready: { [weak self] in self?.helperRead ?? false },
            settled: { [weak self] in
                guard let self, self.helperRead, !self.applying, self.applyWork == nil, let held = self.helperStatus?.config else { return false }
                return Levels(held) == Levels(self.config) && held.excludedApps == self.config.excludedApps
            },
            gone: { [weak self] in self?.helperInstalled == false },
            switching: { [weak self] in self.map { $0.trials.underWay || $0.checking || $0.calibrating || $0.restoringCalibration } ?? false },
            screen: { getuid() < 501 ? .mine : ConsoleOwner.screen(of: getuid(), console: consoleUser()) },
            holdsMore: { [weak self] in
                guard var c = self?.config else { return false }
                c.enabled = false
                return c.wantsManaging
            },
            save: { [weak self] goals in
                if HelperClient.readOnly || self?.settingsRemoved == true { return }
                do { try store.save(goals, keepingDamaged: damaged); damaged = false }
                catch { self?.goals.problem = "The goals could not be saved: \(error.localizedDescription)" }
            },
            journal: { [weak self] run in
                if HelperClient.readOnly || self?.settingsRemoved == true { return true }
                guard let run else { try? FileManager.default.removeItem(at: Self.goalJournal); return true }
                return (try? JSONEncoder().encode(run).write(to: Self.goalJournal, options: .atomic)) != nil
            },
            deliver: { [weak self] in
                guard let self, self.helperReachable else { return }
                self.applyWork?.cancel(); self.applyWork = nil
                self.helper.applyAndWait(self.config)
            },
            pending: { [weak self] in self?.helperStatus?.restorePending.map(\.title) ?? [] },
            readBack: { [weak self] in self?.profiles.readBack ?? "" },
            askGPU: { [weak self] in _ = self?.mayUse(.gpuPower) },
            watched: { [weak self] in self.map { $0.panelVisible || $0.settingsVisible || $0.alwaysDraw } ?? false },
            log: { [weak self] in self?.logEvent(.mode, $0) },
            watch: { [weak self] changed in
                self?.$config.map { Levels($0) }.removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
                    .sink { _ in MainActor.assumeIsolated { changed() } }
            },
            noted: { [weak self] in self?.profiles.objectWillChange.send() },
            handTookOver: { [weak self] in self?.profiles.handTookOver() })
    }

    private static let bundleNames = BundleNames()
    private func budgetedApps() -> [BudgetedApp] {
        let held = apps.managed.values.filter(\.hasBudget)
        let out = held.map { (a: ManagedApp) -> BudgetedApp in
            let program = ProcessTable.path(a.target.main.pid), path = program.isEmpty ? a.path + "/" : program
            var shown: [String: [String]] = [:]
            for b in NeverSlow.bundles(of: path) { shown[b] = Self.bundleNames.of(b) }
            return BudgetedApp(a.name, path: path, shownNames: shown)
        }
        return out.sorted { ($0.name, $0.path) < ($1.name, $1.path) }
    }

    /// The Mac as it is now, for a plan. Everything here was read already, apart from the history for `readings`.
    func goalSituation(readings: Bool) -> GoalSituation {
        let now = Date(), b = battery, known = b.hasArrived && !b.isStale(now: now) && !b.simulated
        // Before the first reading nothing says that there is no battery.
        var power = BatteryPower(hasBattery: b.facts.hasBattery || !b.hasArrived, onAC: b.hasArrived ? b.onAC : sample.onAC,
                                 availableWh: known ? b.remainingWh : nil, chargePercent: known ? b.facts.chargePercent : nil)
        if readings, power.hasBattery, !power.onAC {
            // A change of the power source is noticed up to half a minute late.
            let since = history.events.last { $0.kind == .charger }.map { $0.time.addingTimeInterval(5) } ?? .distantPast
            power.recent = RecentUse(history.view(.systemPower, .quarter, now: now), since: since, now: now)
        }
        var s = GoalSituation(levels: Levels(config), battery: power, now: now)
        s.device = chip.name + " " + ProcessInfo.processInfo.operatingSystemVersionString
        s.owner = "\(getuid())" + (consoleUser().map { " \($0)" } ?? "")
        s.helperReady = helperRead
        s.timeBudgetOn = config.dutyCycleEnabled; s.lowPowerAtOrBelow = config.lowPowerModeAtOrBelow; s.backgroundAtOrBelow = config.efficiencyCoresAtOrBelow
        s.neverPause = config.excludedApps
        s.budgeted = budgetedApps()
        if fanCustom { s.held.append("Your fan speed") }
        if gpuMemoryCustom { s.held.append("Your GPU memory size") }
        if !s.budgeted.isEmpty { s.held.append(s.budgeted.count == 1 ? "1 app budget" : "\(s.budgeted.count) app budgets") }
        s.profile = profiles.current?.name
        s.gpuUnavailable = !chip.hasGPUPowerCap ? "this Mac’s GPU driver has no power target" : helperStatus?.undocumentedHeld == true ? OSGate.reason
            : helperStatus?.fields?.contains { $0.key.field == "gpu.cap" && $0.switchedOff == true } == true ? "the GPU limit is switched off under “What PerfLimiter has changed”" : nil
        s.gpuAllowed = consent.allows(.gpuPower)
        s.brightnessCeiling = brightnessCeilingOn; s.extraBrightness = extraBrightness.on
        s.awakeUntil = keepAwakeEnds
        return s
    }
}
