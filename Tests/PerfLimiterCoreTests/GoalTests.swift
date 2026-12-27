// Goals and their plans, with a made-up Mac and clock.
import Testing
import Foundation
@testable import PerfLimiterCore
@testable import PerfLimiterShared

private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
/// 14:00 on an ordinary day.
private let two = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 14))!
private let off = Levels(on: false, cpu: 100, gpu: 100)
private func mac(_ l: Levels = off, battery: BatteryPower = .init(hasBattery: true, onAC: true), _ edit: (inout GoalSituation) -> Void = { _ in }) -> GoalSituation {
    var s = GoalSituation(levels: l, battery: battery, now: two, calendar: calendar, locale: Locale(identifier: "en_GB"))
    s.lowPowerAtOrBelow = 50; s.backgroundAtOrBelow = 30
    edit(&s)
    return s
}
private func quiet(_ edit: (inout Goal) -> Void = { _ in }) -> Goal { var g = Goal.example(.quiet, id: "q"); edit(&g); return g }
private func words(_ p: GoalPlan) -> [String] { p.changes.map(\.words) }

@Suite struct GoalPlans {
    @Test func theLineOfAGoalNamesEachPartOnce() {
        let more = GoalRule(.gpu, .atLeast, 60), less = GoalRule(.gpu, .atMost, 60), cpu = GoalRule(.cpu, .atMost, 50)
        #expect(GoalRule.line([more, cpu, less]) == ["GPU at 60 %", "CPU at 50 % or less"])
        #expect(GoalRule.line([GoalRule(.gpu, .atLeast, 40), less]) == ["GPU at 40 to 60 %"])
        #expect(GoalRule.line([more, GoalRule(.gpu, .atMost, 40)]) == ["GPU at 60 % or more", "GPU at 40 % or less"])
        #expect(GoalRule.line([GoalRule(.gpu, .atLeast, 100)]) == ["GPU not limited"])
    }
    @Test func theSameInputsGiveTheSamePlan() {
        let g = quiet { $0.neverPause = ["Music", "Mail"] }, s = mac { $0.held = ["Your fan speed"] }
        #expect(GoalPlanner.plan(g, s) == GoalPlanner.plan(g, s))
    }
    @Test func quietNamesEveryChange() {
        let p = GoalPlanner.plan(quiet(), mac())
        #expect(words(p) == ["Limit performance: off → on", "CPU limit: no limit → 60 %", "GPU limit: no limit → 60 %"])
        #expect(p.levels == Levels(on: true, cpu: 60, gpu: 60) && p.canStart && p.endWords == "until 16:00" && p.controls == [.cpuLimit, .gpuLimit])
        #expect(p.conflicts.isEmpty && !p.tradeoffs.isEmpty)
    }
    /// No tradeoff or piece of evidence claims a figure: none was measured.
    @Test(arguments: GoalTask.allCases) func tradeoffsHoldNoFigures(task: GoalTask) {
        let p = GoalPlanner.plan(.example(task, id: "x"), mac(Levels(on: true, cpu: 90, gpu: 90), battery: .init(hasBattery: true, onAC: false, availableWh: 60, chargePercent: 80)))
        for t in p.tradeoffs + p.evidence { #expect(!t.contains { $0.isNumber }, "\(t)") }
    }
    @Test func whatTheGoalSaysNothingAboutStays() {
        let p = GoalPlanner.plan(.example(.build, id: "b"), mac(Levels(on: true, cpu: 50, gpu: 40)))
        #expect(p.levels == Levels(on: true, cpu: 100, gpu: 40))
        #expect(words(p) == ["CPU limit: 50 % → no limit", "Low Power Mode: asked for → no longer asked for", "Sleep when idle: as macOS decides → kept awake until 15:00"])
    }
    @Test func aSliderWaitingWithLimitsOffIsNotSwitchedOn() {
        let p = GoalPlanner.plan(quiet { $0.prefers = [GoalRule(.cpu, .atMost, 60)] }, mac(Levels(on: false, cpu: 30, gpu: 20)))
        #expect(p.levels == Levels(on: true, cpu: 60, gpu: 100))
    }
    @Test func aStricterSettingOfTheirOwnIsKept() {
        let p = GoalPlanner.plan(quiet { $0.prefers = [GoalRule(.cpu, .atMost, 60)] }, mac(Levels(on: true, cpu: 40, gpu: 100)))
        #expect(p.changes.isEmpty && !p.canStart && p.levels == Levels(on: true, cpu: 40, gpu: 100))
    }
    @Test func anEarlierWishWinsAndTheOtherIsNamed() {
        let less = GoalRule(.gpu, .atMost, 40), smooth = GoalRule(.gpu, .atLeast, 60)
        let a = GoalPlanner.plan(quiet { $0.prefers = [smooth, less] }, mac()), b = GoalPlanner.plan(quiet { $0.prefers = [less, smooth] }, mac())
        #expect(a.changes.isEmpty && a.conflicts == ["“GPU at 40 % or less” is left out: “GPU at 60 % or more” comes first."])
        #expect(b.levels.gpu == 40 && b.conflicts == ["“GPU at 60 % or more” is left out: “GPU at 40 % or less” comes first."])
    }
    @Test func whatMustHoldBeatsEveryWish() {
        let p = GoalPlanner.plan(quiet { $0.must = [GoalRule(.gpu, .atLeast, 100)] }, mac())
        #expect(p.levels == Levels(on: true, cpu: 60, gpu: 100) && p.conflicts.contains { $0.contains("“GPU not limited” comes first") })
    }
    @Test func aContradictionInWhatMustHoldDoesNotStart() {
        let p = GoalPlanner.plan(quiet { $0.must = [GoalRule(.cpu, .atLeast, 80), GoalRule(.cpu, .atMost, 40)] }, mac())
        #expect(!p.canStart && p.problems.count == 1 && p.changes.isEmpty && p.levels == off && p.controls.isEmpty)
    }
    @Test func aLimitItMayNotChangeStays() {
        let wish = GoalPlanner.plan(quiet { $0.allowed.remove(.gpuLimit) }, mac())
        #expect(wish.levels == Levels(on: true, cpu: 60, gpu: 100) && wish.conflicts == ["The GPU limit stays as it is: this goal may not change the GPU limit."] && wish.canStart)
        let must = GoalPlanner.plan(quiet { $0.must = [GoalRule(.gpu, .atMost, 50)]; $0.allowed.remove(.gpuLimit) }, mac())
        #expect(!must.canStart && must.problems == ["“GPU at 50 % or less” must hold, but this goal may not change the GPU limit."])
    }
    @Test func theExperimentalLimitWaitsForItsOwnConsent() {
        let p = GoalPlanner.plan(quiet(), mac { $0.gpuAllowed = false })
        #expect(p.wantsGPUConsent && p.levels.gpu == 100 && p.canStart)
        // Giving the GPU back to macOS never needs it.
        let up = GoalPlanner.plan(.example(.gaming, id: "g"), mac(Levels(on: true, cpu: 100, gpu: 50)) { $0.gpuAllowed = false })
        #expect(up.levels.gpu == 100 && !up.wantsGPUConsent)
        #expect(GoalPlanner.plan(quiet(), mac { $0.gpuUnavailable = OSGate.reason }).conflicts.contains { $0.contains("Run the check again.") && !$0.contains("..") })
    }
    @Test func aCPULimitWithoutEffectIsNotPromised() {
        let p = GoalPlanner.plan(quiet(), mac { $0.timeBudgetOn = false })
        #expect(p.levels == Levels(on: true, cpu: 100, gpu: 60) && p.conflicts.contains { $0.contains("changes nothing") })
    }
    @Test func aLinkThatHasToOpenIsNamed() {
        let p = GoalPlanner.plan(quiet { $0.prefers = [GoalRule(.cpu, .atMost, 60)] }, mac(Levels(on: true, cpu: 80, gpu: 80, linked: true)))
        #expect(words(p) == ["CPU limit: 80 % → 60 %", "Link CPU and GPU: on → off"] && p.levels == Levels(on: true, cpu: 60, gpu: 80))
        #expect(GoalPlanner.plan(quiet(), mac(Levels(on: true, cpu: 80, gpu: 80, linked: true))).levels.linked)      // both to 60: it may stay
    }
    /// Switching the limits on also dims the display, which ends Extra brightness. Both are said beforehand.
    @Test func whatComesWithSwitchingLimitsOnIsNamed() {
        let p = GoalPlanner.plan(quiet(), mac { $0.brightnessCeiling = true; $0.extraBrightness = true })
        #expect(p.changes.map(\.what).suffix(2) == ["Brightness ceiling", "Extra brightness"])
        #expect(!GoalPlanner.plan(quiet(), mac(Levels(on: true, cpu: 100, gpu: 100)) { $0.brightnessCeiling = true }).changes.contains { $0.what == "Brightness ceiling" })
    }
    @Test func appsAreAddedOnceAndNeverCostABudget() {
        let g = quiet { $0.neverPause = ["Music", "music", " Mail ", "Xcode"] }
        let p = GoalPlanner.plan(g, mac { $0.neverPause = ["mail"]; $0.budgeted = [BudgetedApp("Xcode")] })
        #expect(p.addsNeverPause == ["Music"] && p.conflicts.contains { $0.hasPrefix("Xcode has a CPU budget") })
        #expect(GoalPlanner.plan(g, mac { $0.neverPause = (0..<AppRuleBook.maxExcluded).map(String.init) }).addsNeverPause.isEmpty)
    }
    @Test func keepAwakeNeedsAnEndAndLeavesTheirOwnAlone() {
        let g = Goal.example(.localAI, id: "a")
        #expect(GoalPlanner.plan(g, mac()).keepsAwake)
        var open = g; open.end = .whenStopped
        #expect(!GoalPlanner.plan(open, mac()).keepsAwake && GoalPlanner.plan(open, mac()).conflicts.contains { $0.contains("needs an end time") })
        let theirs = GoalPlanner.plan(g, mac { $0.awakeUntil = two.addingTimeInterval(600) })
        #expect(!theirs.keepsAwake && theirs.conflicts.contains { $0.contains("ends at 14:10") })
    }
    @Test func timesAreWrittenAsThePersonWritesThemAndSeenFromNow() {
        var s = mac(); s.locale = Locale(identifier: "en_US")
        func plain(_ t: String) -> String { t.replacingOccurrences(of: "\u{202F}", with: " ") }
        #expect(plain(GoalPlanner.plan(quiet { $0.end = .at(minute: 17 * 60) }, s).endWords) == "until 5:00 PM")
        #expect(plain(GoalEnd.at(minute: 17 * 60).words(s.locale)) == "until 5:00 PM" && GoalEnd.at(minute: 665).words(Locale(identifier: "en_GB")) == "until 11:05")
        s = mac(); s.now = two.addingTimeInterval(9 * 3600)              // 23:00
        let end = two.addingTimeInterval(11 * 3600)
        // macOS decides whether the hour gets a leading zero.
        #expect(s.endWords(end).hasPrefix("until tomorrow ") && s.endWords(end).hasSuffix("1:00"))
        s.now += 5400
        #expect(["until 1:00", "until 01:00"].contains(s.endWords(end)))
        s.now -= 2 * 86_400
        #expect(!s.endWords(end).contains("tomorrow") && s.endWords(end).hasSuffix("1:00"))
    }
    @Test func theHelperIsNeededOnlyForWhatItDoes() {
        #expect(GoalPlanner.plan(.example(.localAI, id: "a"), mac { $0.helperReady = false }).canStart)
        #expect(!GoalPlanner.plan(quiet(), mac { $0.helperReady = false }).canStart)
    }
    @Test func theEndIsTheNextTimeTheClockShowsIt() {
        #expect(GoalPlanner.plan(quiet { $0.end = .at(minute: 17 * 60) }, mac()).endWords == "until 17:00")
        #expect(GoalPlanner.plan(quiet { $0.end = .at(minute: 11 * 60 + 5) }, mac()).endWords == "until tomorrow 11:05")
        #expect(GoalPlanner.plan(quiet { $0.end = .whenStopped }, mac()).endsAt == nil)
        // The night the clocks go forward has no 02:30.
        let night = calendar.date(from: DateComponents(year: 2026, month: 3, day: 28, hour: 23))!
        let end = GoalEnd.at(minute: 150).date(from: night, calendar: calendar)
        #expect(end.map { $0 > night && $0.timeIntervalSince(night) < 5 * 3600 } == true)
    }
}

@Suite struct GoalPlansOutOfDate {
    private func why(_ edit: (inout GoalSituation) -> Void) -> String? {
        let g = quiet(), s = mac { $0.device = "A"; $0.owner = "1" }, p = GoalPlanner.plan(g, s)
        var later = s
        edit(&later)
        return p.outOfDate(goal: g, in: later)
    }
    @Test func onlyWhatItWasMadeForCounts() {
        #expect(why { _ in } == nil)
        #expect(why { $0.now += 299; $0.battery.availableWh = 12; $0.battery.recent = RecentUse(watts: 3, seconds: 200, until: two) } == nil)
        #expect(why { $0.device = "B" }?.contains("Mac") == true)
        #expect(why { $0.owner = "2" }?.contains("Somebody else") == true)
        #expect(why { $0.battery.onAC = false } == "The power source changed.")
        #expect(why { $0.levels.cpu = 90 } == "A setting changed.")
        #expect(why { $0.lowPowerAtOrBelow = nil } == "A setting changed.")
        #expect(why { $0.gpuAllowed = false } == "A setting changed.")
        #expect(why { $0.now += 300 }?.contains("five minutes") == true)
        let late = mac { $0.now = two.addingTimeInterval(10 * 3600 - 60) }, p = GoalPlanner.plan(quiet(), late)      // 23:59
        var next = late; next.now += 120
        #expect(p.endWords.contains("tomorrow") && p.outOfDate(goal: quiet(), in: next) == "It is a new day.")
        #expect(why { $0.now -= 60 } != nil, "the clock was set back")
    }
    @Test func aChangedOrDeletedGoalNeedsANewPreviewAndANewNameDoesNot() {
        let g = quiet(), p = GoalPlanner.plan(g, mac())
        #expect(p.outOfDate(goal: nil, in: mac()) != nil)
        var other = g; other.prefers.removeLast()
        #expect(p.outOfDate(goal: other, in: mac()) == "The goal was changed.")
        var named = g; named.name = "Night"
        #expect(p.outOfDate(goal: named, in: mac()) == nil)
    }
    @Test func aPreviewEndsWithTheGoalAtTheLatest() {
        let p = GoalPlanner.plan(quiet { $0.end = .at(minute: 14 * 60 + 2) }, mac())
        #expect(p.expiresAt == two.addingTimeInterval(120))
    }
}

@Suite struct BatteryDeadlines {
    private func deadline(_ b: BatteryPower, reserve: Int = 10, hours: Double = 3) -> BatteryDeadline {
        BatteryDeadline(b, reservePercent: reserve, now: two, end: two.addingTimeInterval(hours * 3600), clock: mac().clock)
    }
    private func unplugged(_ watts: Double? = nil) -> BatteryPower {
        .init(hasBattery: true, onAC: false, availableWh: 40, chargePercent: 50, recent: watts.map { RecentUse(watts: $0, seconds: 720, until: two) })
    }
    /// (40 Wh − 8 Wh) ÷ 3.2 h = 10 W for the whole Mac.
    @Test func theBudgetIsWhatIsLeftLessTheReserveOverTheHours() throws {
        let d = deadline(unplugged(), hours: 3.2), b = try #require(d.budgetWatts)
        #expect(abs(b - 10) < 1e-9 && d.standing == .budgetOnly && d.lines.contains { $0.contains("no recent reading") })
    }
    @Test func theEnergyLeftIsChargeTimesVoltageOrUnknown() throws {
        #expect(abs(try #require(BatteryReader.energy(mAh: 5000, mV: 12_000)) - 60) < 1e-9)
        for (c, v) in [(nil, 12_000), (5000, nil), (0, 12_000), (-1, 12_000), (90_000, 12_000), (5000, 12), (5000, 90_000)] as [(Double?, Double?)] { #expect(BatteryReader.energy(mAh: c, mV: v) == nil) }
    }
    @Test func recentUseIsComparedWithIt() {
        let over = deadline(unplugged(16), hours: 3.2), fits = deadline(unplugged(8), hours: 3.2)
        #expect(over.standing == .over && over.lines[1].contains("16 W") && over.lines[1].contains("about 16:00"))
        #expect(fits.standing == .within && fits.lines[1].contains("8.0 W"))
        #expect(deadline(unplugged(10), hours: 3.2).standing == .within, "exactly the budget")
    }
    @Test func itSaysWhenThereIsNothingToWorkWith() {
        #expect(deadline(.init(hasBattery: false, onAC: true)).lines == ["This Mac has no battery, so there is no battery deadline."])
        #expect(deadline(.init(hasBattery: true, onAC: true, availableWh: 40, chargePercent: 50)).standing == .onAdapter)
        #expect(deadline(.init(hasBattery: true, onAC: false)).standing == .noReading)
        #expect(deadline(unplugged(), reserve: 50).standing == .pastReserve)
        #expect(deadline(unplugged(), hours: 0.01).budgetWatts == nil)
        for d in [deadline(.init(hasBattery: false, onAC: true)), deadline(unplugged(), reserve: 60)] { #expect(d.budgetWatts == nil && d.problem != nil) }
    }
    @Test func everyFigureSaysItIsNotForTheGPU() {
        for d in [deadline(unplugged()), deadline(unplugged(30))] { #expect(d.lines.last == BatteryDeadline.wholeMac && d.lines.last!.contains("never sent to the GPU")) }
    }
    /// Whatever the watts come to, the levels asked for are the goal's own.
    @Test func theBudgetNeverChangesTheLevels() {
        let g = Goal.example(.batteryDeadline, id: "d")
        let plans = [nil, 2, 16, 90].map { GoalPlanner.plan(g, mac(battery: unplugged($0))) }
            + [1, 12, 90].map { GoalPlanner.plan(g, mac(battery: .init(hasBattery: true, onAC: false, availableWh: $0, chargePercent: 50))) }
        for p in plans { #expect(p.levels == Levels(on: true, cpu: 50, gpu: 60) && p.canStart) }
        #expect(Set(plans.compactMap { $0.deadline?.budgetWatts }).count > 2)
    }
    @Test func itDoesNotStartWithoutABatteryOrAnEnd() {
        let g = Goal.example(.batteryDeadline, id: "d")
        #expect(!GoalPlanner.plan(g, mac(battery: .init(hasBattery: false, onAC: true))).canStart)
        #expect(!GoalPlanner.plan(g, mac(battery: .init(hasBattery: true, onAC: true))).canStart)
        var open = g; open.end = .whenStopped
        #expect(GoalPlanner.plan(open, mac(battery: unplugged())).problems == ["A battery deadline needs an end time."])
        #expect(GoalPlanner.plan(g, mac(battery: unplugged())).stops.contains("when the power adapter is connected"))
    }

    private func history(from: Double, to: Double, every: Double = 1, watts: Double = 12) -> HistoryStore {
        let h = HistoryStore()
        for t in stride(from: from, through: to, by: every) { h.add(HistorySample(time: two.addingTimeInterval(t), values: [.systemPower: watts], every: every)) }
        return h
    }
    @Test func recentUseComesOnlyFromReadingsOnTheBattery() throws {
        let h = history(from: -800, to: -301, watts: 60)
        for t in stride(from: -300.0, through: 0, by: 1) { h.add(HistorySample(time: two.addingTimeInterval(t), values: [.systemPower: 12])) }
        let u = try #require(RecentUse(h.view(.systemPower, .quarter, now: two), since: two.addingTimeInterval(-290), now: two))
        #expect(abs(u.watts - 12) < 0.01 && u.seconds >= 280 && u.seconds <= 300)
        #expect(RecentUse(h.view(.systemPower, .quarter, now: two), since: two.addingTimeInterval(-60), now: two) == nil, "too short to say")
        #expect(RecentUse(h.view(.gpuPower, .quarter, now: two), since: .distantPast, now: two) == nil)
    }
    @Test func slowReadingsCountAndOldOnesDoNot() {
        #expect(RecentUse(history(from: -600, to: 0, every: 30).view(.systemPower, .quarter, now: two), since: .distantPast, now: two)?.watts == 12)
        #expect(RecentUse(history(from: -800, to: -200).view(.systemPower, .quarter, now: two), since: .distantPast, now: two) == nil)
        #expect(RecentUse(HistoryStore().view(.systemPower, .quarter, now: two), since: .distantPast, now: two) == nil)
    }
}

@Suite struct GoalRuns {
    private func run(_ before: Levels, _ rules: [GoalRule], neverPause: [String] = []) -> GoalRun {
        GoalRun(GoalPlanner.plan(quiet { $0.prefers = rules; $0.neverPause = neverPause }, mac(before)), before: before, at: two)
    }
    private let cpu60 = GoalRule(.cpu, .atMost, 60), gpu60 = GoalRule(.gpu, .atMost, 60)

    @Test func untouchedItGoesBackExactly() {
        for before in [off, Levels(on: false, cpu: 30, gpu: 20), Levels(on: true, cpu: 80, gpu: 80, linked: true), Levels(on: true, cpu: 90, gpu: 70)] {
            let r = run(before, [cpu60, gpu60])
            #expect(r.changedLevels && r.handingBack(from: r.left) == before && r.changed(r.left) == nil)
        }
    }
    @Test func aLimitMovedByHandStaysInForceAndTheOtherGoesBack() {
        let r = run(Levels(on: false, cpu: 30, gpu: 20), [cpu60, gpu60]), now = Levels(on: true, cpu: 60, gpu: 40)
        #expect(r.changed(now) == .changedByHand && r.handingBack(from: now) == Levels(on: true, cpu: 100, gpu: 40))
        // Raised to "no limit" with none before: nothing is left to hold, and the waiting slider is back.
        #expect(r.handingBack(from: Levels(on: true, cpu: 60, gpu: 100)) == Levels(on: false, cpu: 30, gpu: 100))
        let own = run(Levels(on: true, cpu: 90, gpu: 70), [cpu60, gpu60])
        #expect(own.handingBack(from: Levels(on: true, cpu: 50, gpu: 60)) == Levels(on: true, cpu: 50, gpu: 70))
    }
    @Test func switchedOffStaysOffWithTheOldSliders() {
        let r = run(Levels(on: true, cpu: 90, gpu: 70), [cpu60, gpu60])
        #expect(r.changed(Levels(on: false, cpu: 60, gpu: 60)) == .limitsOff)
        #expect(r.handingBack(from: Levels(on: false, cpu: 60, gpu: 60)) == Levels(on: false, cpu: 90, gpu: 70))
        #expect(r.handingBack(from: Levels(on: false, cpu: 10, gpu: 60)) == Levels(on: false, cpu: 10, gpu: 70))
        let linked = run(Levels(on: true, cpu: 80, gpu: 80, linked: true), [cpu60])
        #expect(linked.handingBack(from: Levels(on: false, cpu: 60, gpu: 80)) == Levels(on: false, cpu: 80, gpu: 80, linked: true))
        #expect(linked.handingBack(from: Levels(on: false, cpu: 30, gpu: 80)) == Levels(on: false, cpu: 30, gpu: 80), "no limit nobody chose")
    }
    /// Linking makes the GPU follow the CPU. The CPU level is still the goal's, so that goes back and only the link stays.
    @Test func linkingByHandKeepsTheLinkAndNotTheGoalsLevel() {
        let r = run(off, [cpu60]), now = Levels(on: true, cpu: 60, gpu: 60, linked: true)
        #expect(r.changed(now) == .changedByHand && r.handingBack(from: now) == Levels(on: false, cpu: 100, gpu: 100, linked: true))
        let own = run(Levels(on: true, cpu: 90, gpu: 70), [cpu60, gpu60])
        #expect(own.handingBack(from: now) == Levels(on: true, cpu: 90, gpu: 90, linked: true))
        let theirs = Levels(on: true, cpu: 40, gpu: 40, linked: true)
        #expect(r.handingBack(from: theirs) == theirs, "linked and moved: all of it is theirs")
    }
    @Test func aLinkNobodyTouchedStays() {
        let both = Levels(on: true, cpu: 80, gpu: 80, linked: true), r = run(both, [cpu60, gpu60]), now = Levels(on: true, cpu: 50, gpu: 50, linked: true)
        #expect(r.left.linked && r.handingBack(from: now) == now)
        #expect(r.handingBack(from: Levels(on: true, cpu: 60, gpu: 60)) == Levels(on: true, cpu: 80, gpu: 80), "unlinked by hand")
        // The goal had to open the link itself.
        #expect(run(both, [cpu60]).handingBack(from: Levels(on: true, cpu: 80, gpu: 80)) == both)
        #expect(run(both, [cpu60]).handingBack(from: Levels(on: true, cpu: 40, gpu: 80)) == Levels(on: true, cpu: 40, gpu: 80))
    }
    @Test func whatIsLeftOfItIsRecognised() {
        let r = run(off, [cpu60, gpu60], neverPause: ["Music"])
        #expect(r.isLeft(in: Levels(on: false, cpu: 60, gpu: 60), neverPause: []) && r.isLeft(in: off, neverPause: ["Music"]))
        #expect(!r.isLeft(in: off, neverPause: ["Mail"]) && !run(off, []).isLeft(in: off, neverPause: []))
    }
    @Test func limitsItNeverTouchedAreNotItsBusiness() {
        let r = run(off, [])
        #expect(!r.changedLevels && r.changed(Levels(on: true, cpu: 10, gpu: 10)) == nil && r.handingBack(from: Levels(on: true, cpu: 10, gpu: 10)) == Levels(on: true, cpu: 10, gpu: 10))
    }
    @Test func onlyItsOwnNamesLeaveTheList() {
        let r = run(off, [cpu60], neverPause: ["Music", "Mail"])
        #expect(r.neverPause(from: ["Xcode", "Music", "Mail"]) == ["Xcode"])
        #expect(r.neverPause(from: ["Xcode", "Mail", "Notes"]) == ["Xcode", "Notes"])
    }
    @Test func itComesBackFromItsRecordUnchanged() throws {
        var r = run(Levels(on: true, cpu: 80, gpu: 80, linked: true), [cpu60], neverPause: ["Music"])
        r.awakeUntil = two
        #expect(try JSONDecoder().decode(GoalRun.self, from: JSONEncoder().encode(r)) == r)
    }
    /// The history of PerfLimiter holds no app names.
    @Test func theSentenceAboutTheEndNamesNoApp() { #expect(!run(off, [cpu60], neverPause: ["Music"]).ended(.timeUp).contains("Music")) }
}

@Suite struct SavedGoals {
    private func store(_ name: String = UUID().uuidString) -> GoalStore { GoalStore(path: FileManager.default.temporaryDirectory.appendingPathComponent("pl-goals-\(name)/goals.json").path) }
    private func with(_ body: (GoalStore) throws -> Void) throws {
        let s = store(), dir = s.url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(s)
    }
    @Test func thereAreSixExamplesAndTheyAreTidy() {
        #expect(Goal.examples.map(\.task) == GoalTask.allCases && Goal.examples.allSatisfy { $0 == $0.tidied && $0.consent == nil })
    }
    @Test func whatIsSavedComesBack() throws {
        try with { s in
            #expect(s.load().goals == Goal.examples && s.load().problem == nil)
            var list = Goal.examples; list[0].consent = GoalConsent(controls: [.cpuLimit], at: two); list[1].end = .at(minute: 1020); list[2].neverPause = ["Music"]
            try s.save(list)
            #expect(s.load().goals == list && s.load().problem == nil)
        }
    }
    @Test func oneDamagedGoalDoesNotTakeTheOthers() throws {
        try with { s in
            try s.save([.example(.quiet, id: "a"), .example(.build, id: "b")])
            let text = try String(contentsOf: s.url, encoding: .utf8).replacingOccurrences(of: "\"task\":\"build\"", with: "\"task\":\"from the future\"")
            try Data(text.utf8).write(to: s.url)
            #expect(s.load().goals.map(\.id) == ["a"] && s.load().problem == "1 saved goal could not be read and is not shown.")
            try s.save(s.load().goals, keepingDamaged: true)
            #expect(try String(contentsOf: s.damagedCopy, encoding: .utf8) == text && s.load().problem == nil)
            try Data("nonsense".utf8).write(to: s.url)
            #expect(s.load().goals == Goal.examples && s.load().problem == GoalStore.unreadable)
        }
    }
    @Test func aFileEditedByHandIsBroughtIntoBounds() {
        let g = Goal(id: "x", name: "  ", task: .quiet, must: [GoalRule(.cpu, .atMost, -7), GoalRule(.cpu, .atMost, .max), GoalRule(.gpu, .atLeast, .min)], prefers: (0..<20).map { GoalRule(.gpu, .atMost, 33 + $0) },
                     neverPause: ["a", "A", ""], end: .after(minutes: 1_000_000), reservePercent: 400).tidied
        #expect(g.name == "Quiet" && g.must.map(\.level) == [0, 100, 0] && g.prefers.count == Goal.mostRules && g.prefers[0].level == 30)
        #expect(g.neverPause == ["a"] && g.end == .after(minutes: GoalEnd.longest) && g.reservePercent == 90)
    }
}

@Suite struct ProfilesFromBefore {
    /// profiles.json as 2.5.0 writes it, with and without the later `automaticGPU`.
    static let saved = #"{"automatic":true,"profiles":[{"cpu":60,"gpu":60,"id":"quiet","keepDisplaySmooth":true,"name":"Quiet"},{"cpu":50,"gpu":40,"id":"battery","keepDisplaySmooth":false,"name":"Battery saver","onAC":false},{"cpu":70,"frontApp":"a.game","gpu":30,"id":"5C1F","keepDisplaySmooth":false,"name":"Mine","window":{"days":[6],"end":420,"start":1320}}]}"#

    @Test func theyLoadUnchangedAndAreWrittenTheSame() throws {
        let store = ProfileStore(path: FileManager.default.temporaryDirectory.appendingPathComponent("pl-old-profiles-\(UUID().uuidString).json").path)
        defer { try? FileManager.default.removeItem(at: store.url) }
        for extra in ["", #","automaticGPU":true"#] {
            let text = extra.isEmpty ? Self.saved : Self.saved.replacingOccurrences(of: #""automatic":true,"#, with: #""automatic":true,"automaticGPU":true,"#)
            try Data(text.utf8).write(to: store.url)
            var (s, problem) = store.load()
            #expect(problem == nil && !s.automatic && s.automaticGPU == (extra.isEmpty ? nil : true))
            #expect(s.profiles == [Profile(id: "quiet", name: "Quiet", cpu: 60, gpu: 60, keepDisplaySmooth: true), Profile(id: "battery", name: "Battery saver", cpu: 50, gpu: 40, onAC: false),
                                   Profile(id: "5C1F", name: "Mine", cpu: 70, gpu: 30, window: TimeWindow(start: 1320, end: 420, days: [6]), frontApp: "a.game")])
            s.automatic = true
            try store.save(s)
            #expect(try String(contentsOf: store.url, encoding: .utf8) == text, "an earlier version can still read it")
        }
    }
}
