// Starting and ending goals with pretend hands, over the real ProfilesModel: what is applied, what goes
// back, and what is left alone.
import Testing
import Foundation
import Combine
import PerfLimiterCore
@testable import PerfLimiter

@MainActor final class GoalDesk {
    var levels = Levels(on: false, cpu: 100, gpu: 100) { didSet { changed?() } }
    var list = ["Mail"]
    var awake: Date?
    var awakeRefused = false
    var awakeEnd: KeepAwake.End?
    /// The helper has taken what was sent.
    var settled = true
    var blocked: String?
    var ready = true, gone = false, switching = false, onAC = false
    var screen = ConsoleOwner.Screen.mine
    /// Fans or GPU memory stay held without the limits.
    var holdsMore = false
    var time = Date(timeIntervalSince1970: 1_800_000_000)
    var journal: [GoalRun?] = []
    var journalWorks = true
    /// What was asked for, and whether as nobody's or somebody's word just now.
    var asked: [(levels: Levels, byItself: Bool, own: Bool)] = []
    var delivered = 0
    var saved: [Goal] = []
    var changed: (() -> Void)?
    var byItself = false, own = false

    lazy var profiles: ProfilesModel = {
        var s = ProfileSettings()
        s.profiles[1].onAC = false
        return ProfilesModel(settings: s, hands: .init(
            levels: { [unowned self] in levels }, apply: { [unowned self] in asked.append(($0, byItself, own)); levels = $0 },
            context: { [unowned self] in ProfileContext(onAC: onAC, minute: 600, weekday: 2) }, blocked: { [unowned self] in blocked }, save: { _ in }, readBack: { "read" },
            now: { 0 }, screen: { [unowned self] in screen }, byItself: { [unowned self] in byItself = $0 }, own: { [unowned self] in own = $0 },
            switching: { [unowned self] in switching }, underGoal: { [unowned self] in goals.beneath }, covered: { [unowned self] in goals.setsLevels }, endGoal: { [unowned self] in goals.giveWay() }, goalOver: { [unowned self] in goals.lie(over: $0) }))
    }()
    private(set) lazy var goals = make()
    func make(left: GoalRun? = nil) -> GoalsModel {
        GoalsModel(goals: Goal.examples, left: left, hands: .init(
            situation: { [unowned self] _ in
                var s = GoalSituation(levels: levels, battery: BatteryPower(hasBattery: true, onAC: onAC, availableWh: 40, chargePercent: 50), now: time)
                s.neverPause = list; s.awakeUntil = awake; s.helperReady = ready
                return s
            },
            blocked: { [unowned self] in blocked }, levels: { [unowned self] in levels },
            apply: { [unowned self] in profiles.put(goal: $0, byItself: $1, own: $2) },
            neverPause: { [unowned self] in list }, setNeverPause: { [unowned self] in list = $0 },
            awakeUntil: { [unowned self] in awake },
            stayAwake: { [unowned self] m in awake = awakeRefused ? nil : time.addingTimeInterval(Double(m) * 60); return awake },
            endAwake: { [unowned self] in awake = nil }, awakeEnd: { [unowned self] in awakeEnd },
            ready: { [unowned self] in ready }, settled: { [unowned self] in settled }, gone: { [unowned self] in gone }, switching: { [unowned self] in switching }, screen: { [unowned self] in screen },
            holdsMore: { [unowned self] in holdsMore },
            save: { [unowned self] in saved = $0 }, journal: { [unowned self] in if journalWorks || $0 == nil { journal.append($0) }; return journalWorks },
            deliver: { [unowned self] in delivered += 1 },
            watch: { [unowned self] f in changed = f; return AnyCancellable { [weak self] in self?.changed = nil } },
            handTookOver: { [unowned self] in profiles.handTookOver() }))
    }
    func relaunch(_ r: GoalRun) { goals = make(left: r) }
    func start(_ t: GoalTask, _ edit: (inout Goal) -> Void = { _ in }) {
        goals.change(t.rawValue, edit)
        goals.preview(goals.goals.first { $0.id == t.rawValue }!)
        goals.start()
    }
}

@MainActor @Suite struct GoalSteps {
    private let on = Levels(on: true, cpu: 60, gpu: 60), own = Levels(on: false, cpu: 100, gpu: 100)

    @Test func aPreviewChangesNothingAndCanBePutAway() {
        let d = GoalDesk()
        d.goals.preview(d.goals.goals[3])
        #expect(d.goals.plan?.changes.isEmpty == false && d.asked.isEmpty && d.journal.isEmpty)
        d.goals.dropPreview()
        d.goals.start()
        #expect(d.goals.run == nil && d.goals.plan == nil && d.asked.isEmpty)
    }
    @Test func exactlyThePreviewIsDoneAndWrittenDownFirst() {
        let d = GoalDesk()
        d.start(.quiet) { $0.neverPause = ["Music"]; $0.stayAwake = true }
        #expect(d.levels == on && d.list == ["Mail", "Music"] && d.awake == d.goals.run?.endsAt)
        #expect(d.journal.first??.before == own && d.journal.count == 2 && d.journal.last??.awakeUntil == d.awake)
        #expect(d.asked.count == 1 && !d.asked[0].byItself && !d.asked[0].own)
        #expect(d.saved.first { $0.id == "quiet" }?.consent?.controls == [.cpuLimit, .gpuLimit, .neverPause, .keepAwake])
    }
    @Test func withoutARecordOfTheSettingBeforeNothingIsChanged() {
        let d = GoalDesk()
        d.journalWorks = false
        d.start(.quiet)
        #expect(d.goals.run == nil && d.asked.isEmpty && d.levels == own && d.goals.problem?.contains("nothing was changed") == true)
    }
    @Test func anOldPreviewIsNotStarted() {
        for spoil in [{ $0.levels.cpu = 90 }, { $0.onAC = true }, { $0.time += 400 }, { $0.list = [] }] as [(GoalDesk) -> Void] {
            let d = GoalDesk()
            d.goals.preview(d.goals.goals[3])
            spoil(d)
            d.goals.start()
            #expect(d.goals.run == nil && d.asked.isEmpty && d.goals.outOfDate != nil)
            d.goals.preview(d.goals.goals[3]); d.goals.start()
            #expect(d.goals.run != nil)
        }
    }
    @Test func theTimeEndsIt() {
        let d = GoalDesk()
        d.start(.quiet) { $0.neverPause = ["Music"]; $0.stayAwake = true }
        d.time += 7199; d.goals.tick()
        #expect(d.goals.run != nil)
        d.time += 1; d.goals.tick()
        #expect(d.goals.run == nil && d.levels == own && d.list == ["Mail"] && d.awake == nil && d.journal.last! == nil)
        #expect(d.asked.last?.byItself == true && d.asked.last?.own == true && d.goals.lastEnd == "“Quiet” ended. Its time was up.")
    }
    @Test func stopIsThePersonsWord() {
        let d = GoalDesk()
        d.start(.quiet); d.goals.stop()
        #expect(d.levels == own && d.asked.last?.byItself == false && d.asked.last?.own == true)
    }
    @Test func aLimitMovedByHandEndsItAndStays() {
        let d = GoalDesk()
        d.levels = Levels(on: true, cpu: 90, gpu: 80)
        d.start(.quiet)
        d.levels.cpu = 40                                             // the watcher tells at once, without a tick
        #expect(d.goals.run == nil && d.levels == Levels(on: true, cpu: 40, gpu: 80) && d.asked.last?.byItself == false)
        #expect(d.goals.lastEnd?.contains("that stays") == true)
    }
    @Test func theirOwnKeepAwakeAndListAreLeftAlone() {
        let d = GoalDesk()
        d.start(.quiet) { $0.neverPause = ["Music"]; $0.stayAwake = true }
        let theirs = d.time.addingTimeInterval(9 * 3600)
        d.awake = theirs; d.list = ["Music", "Notes"]                 // changed by hand meanwhile
        d.goals.stop()
        #expect(d.awake == theirs && d.list == ["Notes"])
        d.start(.quiet)
        #expect(d.awake == theirs && d.goals.run?.awakeUntil == nil)
        d.goals.stop()
        #expect(d.awake == theirs)
    }
    @Test func aRefusedKeepAwakeIsSaid() {
        let d = GoalDesk()
        d.awakeRefused = true
        d.start(.localAI)
        #expect(d.goals.problem?.contains("may still sleep") == true && d.goals.run?.awakeUntil == nil)
        #expect(d.goals.run == nil && d.journal.last! == nil && d.goals.goals[0].consent == nil, "it was all it would change")
        d.awakeEnd = .tooHot
        d.start(.quiet) { $0.stayAwake = true }
        #expect(d.goals.run != nil && d.goals.problem?.contains("too hot") == true && !d.goals.changes.contains { $0.to.contains("awake") })
    }
    @Test func aKeepAwakeThatEndedIsNotShownAsInForce() {
        let d = GoalDesk()
        d.start(.localAI)
        #expect(d.goals.changes.map(\.to) == ["kept awake " + d.goals.endWords])
        d.awake = nil; d.awakeEnd = .tooHot; d.goals.tick()
        #expect(d.goals.run == nil && d.goals.lastEnd?.contains("too hot") == true && d.journal.last! == nil)
        d.start(.quiet) { $0.stayAwake = true }
        #expect(d.goals.changes.count == 4)
        d.awake = nil; d.awakeEnd = .cancelled; d.goals.tick()
        #expect(d.goals.run != nil && d.goals.changes.count == 3 && d.goals.problem?.contains("You ended it.") == true && d.levels == on)
        d.goals.stop()
        d.start(.quiet)
        let theirs = d.time.addingTimeInterval(9000)
        d.awake = theirs; d.goals.tick()
        #expect(d.goals.problem?.contains("set it yourself") == true)
        d.goals.stop()
        #expect(d.awake == theirs)
    }
    @Test func theEndIsStillTrueAfterMidnight() {
        let d = GoalDesk(), calendar = Calendar.current
        d.time = calendar.date(bySettingHour: 23, minute: 0, second: 0, of: d.time)!
        d.start(.quiet) { $0.stayAwake = true }
        #expect(d.goals.endWords.hasPrefix("until tomorrow ") && d.goals.changes.last?.to.contains("tomorrow") == true)
        d.time += 5400; d.goals.tick()
        #expect(d.goals.run != nil && !d.goals.endWords.contains("tomorrow") && d.goals.changes.last?.to == "kept awake " + d.goals.endWords)
    }
    @Test func aLinkedSliderIsDraggedToItsEnd() {
        let d = GoalDesk()
        d.levels = Levels(on: true, cpu: 80, gpu: 80, linked: true)
        d.start(.quiet)
        for v in [50, 40, 30] { d.levels = Levels(on: true, cpu: v, gpu: d.levels.linked ? v : d.levels.gpu, linked: d.levels.linked) }
        #expect(d.goals.run == nil && d.levels == Levels(on: true, cpu: 30, gpu: 30, linked: true))
    }
    /// The record goes only when the helper holds the setting from before.
    @Test func theRecordStaysUntilTheHelperHasTakenIt() {
        let d = GoalDesk()
        d.start(.quiet) { $0.neverPause = ["Music"] }
        d.settled = false; d.goals.stop()
        #expect(d.goals.run == nil && d.levels == own && d.journal.last! != nil)
        d.goals.tick()
        #expect(d.journal.last! != nil)
        d.settled = true; d.goals.tick()
        #expect(d.journal.last! == nil)
        // Refused, because the helper had just started again: it still holds the goal's values.
        d.start(.quiet) { $0.neverPause = ["Music"] }
        d.settled = false; d.goals.stop()
        d.levels = Levels(on: false, cpu: 60, gpu: 60); d.list = ["Mail", "Music"]; d.settled = true
        d.goals.helperBack()
        #expect(d.goals.run == nil && d.levels == own && d.list == ["Mail"] && d.journal.last! == nil)
    }
    @Test func limitsSwitchedOnAfterTheyWereSeenOffAreThePersons() throws {
        let d = GoalDesk()
        d.start(.quiet) { $0.neverPause = ["Music"] }
        let left = try #require(d.journal.last!)
        d.ready = false; d.relaunch(left)
        d.levels = Levels(on: false, cpu: 60, gpu: 60)
        d.ready = true; d.goals.helperBack()                          // as soon as the helper's setting is read
        #expect(d.goals.run == nil && d.levels == own)
        d.start(.quiet) { $0.neverPause = ["Music"] }
        d.screen = .another; d.goals.tick(); d.levels.on = false; d.goals.tick()
        d.screen = .mine; d.levels.on = true                          // before the next tick
        d.goals.tick()
        #expect(d.goals.run == nil && d.levels == on && d.list == ["Mail"])
    }
    @Test func aLostHelperEndsItAndTheRestGoesBackWhenItAnswers() {
        let d = GoalDesk()
        d.start(.quiet) { $0.neverPause = ["Music"] }
        d.ready = false; d.goals.tick()
        #expect(d.goals.ending == .helperLost && d.levels == on && d.goals.run != nil && d.journal.last! != nil)
        d.goals.stop()                                                // nothing can be done yet, and nothing is claimed
        #expect(d.goals.ending == .helperLost && d.goals.lastEnd == nil)
        d.levels.on = false                                           // the helper gave everything back as it came up again
        d.ready = true; d.goals.tick()
        #expect(d.goals.run == nil && d.levels == own && d.list == ["Mail"] && d.asked.last?.byItself == true)
    }
    @Test func aRemovedHelperLeavesNothingWaiting() {
        let d = GoalDesk()
        d.start(.quiet); d.ready = false; d.goals.tick(); d.gone = true; d.goals.tick()
        #expect(d.goals.run == nil && d.goals.ending == nil && d.journal.last! == nil)
    }
    /// Keep awake is not the helper's, so losing the helper is no reason to end.
    @Test func aGoalWithoutTheHelperGoesOnWithoutIt() {
        let d = GoalDesk()
        d.ready = false
        d.start(.localAI); d.goals.tick()
        #expect(d.goals.run != nil && d.goals.ending == nil && d.asked.isEmpty)
        d.goals.stop()
        #expect(d.awake == nil && d.asked.isEmpty)
    }
    @Test func quittingHandsBackBeforeTheGoodbye() {
        let d = GoalDesk()
        d.settled = false
        d.start(.quiet); d.goals.quitting()
        #expect(d.levels == own && d.delivered == 1 && d.journal.last! == nil)
        d.start(.quiet); d.ready = false; d.goals.quitting()
        #expect(d.delivered == 1 && d.journal.last! != nil, "it stays written down for the next launch")
    }
    @Test func aCrashIsPutRightAtTheNextLaunch() throws {
        let d = GoalDesk()
        d.levels = Levels(on: false, cpu: 30, gpu: 20)
        d.start(.quiet) { $0.neverPause = ["Music"] }
        let left = try #require(d.journal.last!)
        d.ready = false; d.relaunch(left)
        d.levels = Levels(on: false, cpu: 60, gpu: 60)                // the helper gave the limits back; the sliders are still the goal's
        d.goals.tick()
        #expect(d.goals.ending == .interrupted && d.levels.cpu == 60)
        d.ready = true; d.goals.tick()
        #expect(d.levels == Levels(on: false, cpu: 30, gpu: 20) && d.list == ["Mail"] && d.goals.run == nil)
    }
    @Test func nothingIsMovedWhileAMeasurementRuns() {
        let d = GoalDesk()
        d.start(.quiet)
        d.switching = true; d.levels.gpu = 100                        // the calibration's, not a change by hand
        d.goals.tick(); d.goals.stop()
        #expect(d.goals.ending == .stopped && d.levels.gpu == 100)
        d.levels.gpu = 60; d.switching = false; d.goals.tick()
        #expect(d.goals.run == nil && d.levels == own)
    }
    @Test func anotherPersonAtTheScreenEndsIt() {
        let d = GoalDesk()
        d.start(.quiet)
        d.screen = .another; d.goals.tick()
        let asked = d.asked.count
        d.levels.on = false                                           // the helper hands the limits back then
        d.goals.tick()
        #expect(d.goals.ending == .otherPerson && d.asked.count == asked)
        d.screen = .mine; d.goals.tick()
        #expect(d.goals.run == nil && d.levels == own)
    }
    /// The login window may switch off, but not on. So what goes back with the limits off does not wait there.
    @Test func atTheLoginWindowLimitsEndOnTimeAndNoneAreSwitchedOn() {
        let d = GoalDesk()
        d.start(.quiet)
        d.screen = .nobody; d.time += 7200; d.goals.tick()
        #expect(d.goals.run == nil && d.levels == own && d.journal.last! == nil)
        d.screen = .mine; d.levels = Levels(on: true, cpu: 90, gpu: 80)
        d.start(.quiet)
        let asked = d.asked.count
        d.screen = .nobody; d.time += 7200; d.goals.tick()
        #expect(d.goals.ending == .timeUp && d.asked.count == asked && d.levels == on, "it was on before, so it waits")
        d.screen = .mine; d.goals.tick()
        #expect(d.goals.run == nil && d.levels == Levels(on: true, cpu: 90, gpu: 80))
    }
    /// With fans or GPU memory held, the request that ends the limits still holds something and would not be taken there.
    @Test func atTheLoginWindowAGoalWaitsWhileSomethingElseStaysHeld() {
        let d = GoalDesk()
        d.holdsMore = true
        d.start(.quiet)
        let asked = d.asked.count, written = d.journal.count
        d.screen = .nobody; d.time += 7200; d.goals.tick(); d.goals.tick()
        #expect(d.goals.ending == .timeUp && d.goals.run != nil && d.asked.count == asked && d.levels == on)
        #expect(d.journal.count == written && d.journal.last! != nil, "the record of the own setting stays")
        d.screen = .mine; d.goals.tick()
        #expect(d.goals.run == nil && d.levels == own && d.journal.last! == nil)
    }
    /// The limits are off already, and only the sliders go back: that request holds the fans too.
    @Test func atTheLoginWindowSlidersWaitWhileSomethingElseStaysHeld() {
        let d = GoalDesk()
        d.holdsMore = true
        d.start(.quiet)
        d.screen = .nobody; d.levels.on = false
        let asked = d.asked.count
        d.goals.stop()
        #expect(d.goals.run != nil && d.asked.count == asked && d.levels.cpu == 60)
        d.holdsMore = false; d.goals.tick()
        #expect(d.goals.run == nil && d.levels == own, "given back meanwhile, so nothing is in the way")
    }
    @Test func theAdapterEndsABatteryDeadline() {
        let d = GoalDesk()
        d.start(.batteryDeadline)
        #expect(d.levels == Levels(on: true, cpu: 50, gpu: 60) && d.goals.deadline?.budgetWatts != nil)
        d.onAC = true; d.goals.tick()
        #expect(d.goals.run == nil && d.levels == own && d.goals.lastEnd?.contains("adapter") == true)
        d.start(.quiet); d.onAC = false; d.goals.tick()
        #expect(d.goals.run != nil, "only the deadline depends on it")
    }
    @Test func releasingEverythingSwitchesNothingByItself() {
        let d = GoalDesk()
        d.levels = Levels(on: false, cpu: 30, gpu: 20)
        d.start(.quiet) { $0.neverPause = ["Music"] }
        d.goals.abandon(.released)
        #expect(d.levels == Levels(on: true, cpu: 30, gpu: 20) && d.list == ["Mail"] && d.goals.run == nil, "the caller switches off")
    }
    @Test func onlyOneGoalAtATimeAndNoneWhileSomethingElseDecides() {
        let d = GoalDesk()
        d.blocked = "Optimize is on."
        d.start(.quiet)
        #expect(d.goals.run == nil && d.goals.problem == "Optimize is on.")
        d.blocked = nil
        d.start(.quiet)
        d.goals.preview(d.goals.goals[0])
        #expect(d.goals.plan == nil)
    }
}

@MainActor @Suite struct GoalsOverProfiles {
    private let quiet = Levels(on: true, cpu: 60, gpu: 60)

    @Test func theProfileWaitsAndGoesOn() {
        let d = GoalDesk(), own = d.levels
        d.onAC = true
        d.profiles.choose(d.profiles.settings.profiles[1])
        let saver = d.levels
        d.start(.gaming)
        #expect(d.levels == Levels(on: true, cpu: 100, gpu: 100) && d.profiles.current?.id == "battery")
        d.profiles.tick()                                             // not taken for a change by hand
        #expect(d.profiles.changes(d.profiles.settings.profiles[1]).isEmpty, "seen from the setting under the goal")
        d.goals.stop(); d.profiles.tick()
        #expect(d.levels == saver && d.profiles.current?.id == "battery" && d.asked.last?.own == false)
        d.profiles.leave()
        #expect(d.levels == own)
    }
    @Test func aProfileSaysThatItWaitsOnlyWhileItDoes() {
        let d = GoalDesk()
        d.onAC = true
        d.profiles.choose(d.profiles.settings.profiles[1])
        #expect(!d.profiles.underGoal && !d.profiles.covered)
        d.start(.quiet) { $0.prefers = []; $0.must = [GoalRule(.cpu, .atMost, 20)] }
        #expect(d.profiles.underGoal && d.profiles.covered)
        d.goals.stop()
        // Keep awake alone leaves the profile's limits in force, so a slider moved by hand ends the profile as always.
        d.start(.localAI) { $0.must = [] }
        #expect(d.profiles.underGoal && !d.profiles.covered)
        d.levels.cpu = 80; d.profiles.tick()
        #expect(d.profiles.current == nil && d.goals.run != nil && d.levels.cpu == 80)
    }
    @Test func automaticChoosingWaitsForTheGoal() {
        let d = GoalDesk()
        d.onAC = true
        d.start(.quiet)
        d.profiles.setAutomatic(true)
        d.onAC = false; d.profiles.tick()
        #expect(d.levels == quiet && d.profiles.current == nil)
        d.goals.stop(); d.profiles.tick()
        #expect(d.profiles.current?.id == "battery" && d.levels.cpu == 50)
        d.profiles.setAutomatic(false)
        #expect(d.levels == Levels(on: false, cpu: 100, gpu: 100))
    }
    @Test func aProfileChosenByHandTakesItsPlace() {
        let d = GoalDesk(), own = d.levels
        d.start(.quiet)
        d.profiles.choose(d.profiles.settings.profiles[1])
        #expect(d.goals.run == nil && d.levels == Levels(on: true, cpu: 50, gpu: 40) && d.goals.lastEnd?.contains("something else") == true)
        d.profiles.leave()
        #expect(d.levels == own)
    }
    @Test func aHandChangeUnderAGoalEndsTheProfileToo() {
        let d = GoalDesk()
        d.onAC = true
        d.profiles.choose(d.profiles.settings.profiles[1])
        d.start(.gaming)
        d.levels.cpu = 80
        d.profiles.tick()
        #expect(d.goals.run == nil && d.profiles.current == nil && d.levels == Levels(on: true, cpu: 80, gpu: 40))
    }
    @Test func changingTheWaitingProfileAppliesItAndEndsTheGoal() {
        let d = GoalDesk()
        d.onAC = true
        d.profiles.choose(d.profiles.settings.profiles[1])
        d.start(.gaming)
        d.profiles.change { $0[1].name = "Saver" }
        #expect(d.goals.run != nil)
        d.profiles.change { $0[1].cpu = 40 }
        #expect(d.goals.run == nil && d.levels == Levels(on: true, cpu: 40, gpu: 40) && d.profiles.current?.id == "battery")
    }
}

@MainActor @Suite struct GoalList {
    @Test func duplicateRenameAddAndDelete() {
        let d = GoalDesk(), g = d.goals
        g.duplicate(g.goals[3]); g.duplicate(g.goals[4])
        #expect(g.goals.map(\.name).prefix(7) == ["Local AI", "Build", "Gaming", "Quiet", "Quiet 2", "Quiet 3", "Video export"] && Set(g.goals.map(\.id)).count == g.goals.count)
        g.add(.quiet)
        #expect(g.goals.last?.name == "Quiet 4")
        g.change(g.goals[4].id) { $0.name = "Night" }
        g.delete(g.goals[5])
        #expect(d.saved == g.goals && d.saved.contains { $0.name == "Night" } && !d.saved.contains { $0.name == "Quiet 3" })
        for _ in 0..<60 { g.add(.build) }
        #expect(g.goals.count == GoalStore.mostGoals)
    }
    @Test func aChangeHasToBeAgreedToAgainAndANameDoesNot() {
        let d = GoalDesk()
        d.start(.quiet); d.goals.stop()
        #expect(d.goals.goals[3].consent != nil)
        d.goals.change("quiet") { $0.name = "Calm" }
        #expect(d.goals.goals[3].consent != nil)
        d.goals.change("quiet") { $0.prefers[1].level = 50 }
        #expect(d.goals.goals[3].consent == nil)
        d.start(.quiet); d.goals.stop(); d.goals.duplicate(d.goals.goals[3])
        #expect(d.goals.goals[4].consent == nil)
    }
    @Test func aNameIsPutRightWhenItIsTyped() {
        let d = GoalDesk()
        d.goals.change("quiet") { $0.name = " " }
        #expect(d.goals.goals[3].title == "Quiet")
        d.goals.nameTyped("quiet")
        #expect(d.goals.goals[3].name == "Quiet")
        d.goals.change("quiet") { $0.name = String(repeating: "a", count: 200) }; d.goals.nameTyped("quiet")
        #expect(d.goals.goals[3].name.count == Goal.longestName)
    }
    /// What was approved stays in force; a new name is only a name.
    @Test func changingTheGoalThatIsOnChangesNothingButItsName() {
        let d = GoalDesk()
        d.start(.quiet)
        let end = d.goals.run?.endsAt
        d.goals.change("quiet") { $0.name = "Night"; $0.end = .after(minutes: 30); $0.prefers = [] }
        #expect(d.goals.run?.endsAt == end && d.levels.cpu == 60 && d.goals.run?.goal.prefers.count == 3 && d.goals.run?.goal.name == "Night")
    }
    @Test func deletingTheGoalThatIsOnPutsItsChangesBack() {
        let d = GoalDesk()
        d.start(.quiet); d.goals.delete(d.goals.goals[3])
        #expect(d.levels == Levels(on: false, cpu: 100, gpu: 100) && d.goals.run == nil && d.goals.goals.count == 5)
    }
    @Test func aDeletedGoalComesBackWhereItStood() {
        let d = GoalDesk(), g = d.goals
        d.start(.quiet)
        let before = g.goals
        #expect(before[3].consent != nil && g.deleted == nil)
        g.delete(before[3])
        #expect(g.deleted?.goal == before[3] && d.saved.count == 5)
        g.undoDelete()
        #expect(g.goals == before && d.saved == before && g.deleted == nil)
        #expect(g.run == nil && !d.levels.on, "it is back, not on")
        g.undoDelete()
        #expect(g.goals == before, "once")
    }
    @Test func onlyTheLastDeletedGoalIsKeptAndNeverOneTooMany() {
        let d = GoalDesk(), g = d.goals, before = g.goals
        g.delete(before[0]); g.delete(before[5]); g.undoDelete()
        #expect(g.goals == Array(before[1...5]))
        g.delete(before[5])
        while g.goals.count < GoalStore.mostGoals { g.add(.build) }
        g.undoDelete()
        #expect(g.goals.count == GoalStore.mostGoals && g.deleted != nil)
        g.forgetDeleted(); g.delete(g.goals[0]); g.forgetDeleted(); g.undoDelete()
        #expect(g.goals.count == GoalStore.mostGoals - 1)
    }
    @Test func changingTheGoalOnScreenMakesItsPreviewOld() {
        let d = GoalDesk()
        d.goals.preview(d.goals.goals[3])
        d.goals.change("quiet") { $0.prefers.removeAll() }
        #expect(d.goals.outOfDate == "The goal was changed.")
    }
    /// The card of the assistant looks at a goal in the way this page does, and starts nothing by looking.
    @Test func aLookForTheAssistantStartsNothing() {
        let d = GoalDesk(), before = d.goals.goals.count
        d.goals.preview(d.goals.goals[3], once: true); #expect(d.goals.run == nil && d.goals.goals.count == before)
    }
}
