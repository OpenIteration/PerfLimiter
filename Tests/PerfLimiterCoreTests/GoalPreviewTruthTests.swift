// What a goal's preview says, and small rules around profiles, the battery chart and the brightness preview.
import Testing
import Foundation
@testable import PerfLimiterCore

private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
private let start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 16, minute: 58))!
private func mac(_ l: Levels, _ edit: (inout GoalSituation) -> Void = { _ in }) -> GoalSituation {
    var s = GoalSituation(levels: l, battery: BatteryPower(hasBattery: true, onAC: true), now: start, calendar: calendar, locale: Locale(identifier: "en_GB"))
    edit(&s)
    return s
}

@Suite struct GoalPreviewTruth {
    private let off = Levels(on: false, cpu: 100, gpu: 100)

    @Test func aLinkThatOpensWithTheLimitsOffIsNamedToo() {
        let p = GoalPlanner.plan(.example(.quiet, id: "q"), mac(Levels(on: false, cpu: 100, gpu: 100, linked: true)))
        #expect(!p.levels.linked && p.changes.map(\.words).contains("Link CPU and GPU: on → off"))
        #expect(!GoalPlanner.plan(.example(.quiet, id: "q"), mac(off)).changes.contains { $0.what == "Link CPU and GPU" })
    }
    @Test func anEndTimeThatHasPassedIsTheReasonGiven() {
        var g = Goal.example(.quiet, id: "q"); g.end = .at(minute: 17 * 60)
        var s = mac(off)
        let p = GoalPlanner.plan(g, s)
        s.now = start.addingTimeInterval(119)
        #expect(p.outOfDate(goal: g, in: s) == nil)
        s.now = start.addingTimeInterval(120)
        #expect(p.outOfDate(goal: g, in: s) == "The end time of this goal has passed.")
        g.end = .whenStopped
        let open = GoalPlanner.plan(g, mac(off))
        s.now = start.addingTimeInterval(300)
        #expect(open.outOfDate(goal: g, in: s) == "The preview is more than five minutes old.")
    }
    /// It cannot be started while a goal's limits are on.
    @Test func startingOptimizeIsNotNamedAsAnEnd() {
        let stops = GoalPlanner.plan(.example(.quiet, id: "q"), mac(off)).stops
        #expect(stops.contains { $0.contains("start Sustained performance") } && !stops.contains { $0.contains("Optimize") })
    }
    /// "Xcode" under Never pause also stands for the Simulator inside it, whose budget the helper would end.
    @Test func anAppInsideAnotherKeepsItsBudget() {
        let inside = "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app"
        let budget = BudgetedApp("Simulator", path: inside + "/Contents/MacOS/Simulator", shownNames: ["/Applications/Xcode.app": ["Xcode Shown"], inside: ["Simulator"]])
        for name in ["Xcode", "xcode.app", "Xcode Shown"] {
            var g = Goal.example(.quiet, id: "q"); g.neverPause = [name, "Music"]
            let p = GoalPlanner.plan(g, mac(off) { $0.budgeted = [budget] })
            #expect(p.addsNeverPause == ["Music"] && p.conflicts.contains("\(name) also stands for Simulator, which has a CPU budget of its own. That stays, so \(name) is not added to Never pause."), "\(p.conflicts)")
        }
    }
}

@Suite struct EnergyModeOfTheOtherChoice {
    /// Nothing new is written then, but the mode of the other choice does not stay on.
    @Test func onlyTheOtherChoicesModeIsOver() {
        #expect(EnergyModeStep.isOver(held: .number(2), overclock: false) && EnergyModeStep.isOver(held: .number(0), overclock: false))
        #expect(!EnergyModeStep.isOver(held: .number(1), overclock: false) && EnergyModeStep.isOver(held: .number(1), overclock: true))
        #expect(!EnergyModeStep.isOver(held: .number(2), overclock: true) && !EnergyModeStep.isOver(held: nil, overclock: false) && !EnergyModeStep.isOver(held: nil, overclock: true))
    }
}

@Suite struct OwnSlidersUnderAProfile {
    @Test func theyComeBackOnlyWhereNobodyChoseSince() {
        let r = ProfileReturn(own: Levels(on: true, cpu: 80, gpu: 80, linked: true), put: Levels(on: true, cpu: 50, gpu: 40))
        #expect(r.sliders(from: Levels(on: false, cpu: 50, gpu: 40)) == Levels(on: false, cpu: 80, gpu: 80, linked: true), "nothing is switched on")
        #expect(r.sliders(from: Levels(on: true, cpu: 50, gpu: 40)) == nil && r.sliders(from: Levels(on: false, cpu: 60, gpu: 40)) == nil)
    }
}

@Suite struct WholeDayWindow {
    @Test func theSameStartAndEndIsADay() {
        let saturday = TimeWindow(start: 0, end: 0, days: [7])
        #expect(saturday.contains(minute: 0, weekday: 7) && saturday.contains(minute: 1439, weekday: 7))
        #expect(!saturday.contains(minute: 1439, weekday: 6) && !saturday.contains(minute: 0, weekday: 1))
        let fromTen = TimeWindow(start: 600, end: 600, days: [7])
        #expect(!fromTen.contains(minute: 599, weekday: 7) && fromTen.contains(minute: 600, weekday: 7) && fromTen.contains(minute: 599, weekday: 1) && !fromTen.contains(minute: 600, weekday: 1))
    }
}

private let regions: [(String, Calendar.Identifier)] = [("en_US", .gregorian), ("ar_EG", .gregorian), ("my_MM", .gregorian), ("fa_IR", .persian), ("ar_SA", .islamicUmmAlQura), ("th_TH", .buddhist)]

@Suite struct BatteryDaysInOtherWriting {
    private func days(_ names: [String]) -> [BatteryDay] { names.map { BatteryDay(day: $0, cycles: 10, maxCapacityPercent: 90, segment: 0) } }
    /// As the date formatter writes them for a person whose region uses that calendar and those digits.
    private func written(_ locale: String, _ calendar: Calendar.Identifier) -> [String] {
        let f = DateFormatter(); f.locale = Locale(identifier: locale); f.calendar = Calendar(identifier: calendar)
        f.timeZone = TimeZone(identifier: "UTC")!; f.dateFormat = "yyyy-MM-dd"
        return (0..<14).map { f.string(from: Date(timeIntervalSince1970: 1_797_811_200 + Double($0) * 86_400)) }     // from Monday, 21 December 2026
    }
    @Test(arguments: regions)
    func aDayIsTheSameDay(locale: String, calendar: Calendar.Identifier) {
        let d = days(written(locale, calendar))
        #expect(BatteryTrend.points(d).map(\.x) == Array(0..<14) && BatteryTrend.points(d).first?.day == "2026-12-21", "\(d[0].day)")
        #expect(BatteryTrend.periods(d, by: .week).map(\.label) == ["Week of 2026-12-21", "Week of 2026-12-28"])
        #expect(BatteryTrend.periods(d, by: .month).map(\.label) == ["2026-12"])
    }
    @Test func daysInTwoWritingsMakeOneLine() {
        let d = days(Array(written("fa_IR", .persian).prefix(3)) + ["2026-12-24"])
        #expect(BatteryTrend.points(d).map(\.x) == [0, 1, 2, 3])
    }
}

@Suite struct CeilingPreviewThatShowsNothing {
    /// 90 % is more than the person's own 70 %, so there is nothing to show. The 50 % in force stays.
    @Test(arguments: [false, true]) func theCeilingInForceComesBack(afterAnother: Bool) {
        let screen = FakeAdapter("display.brightness", scope: "builtin", hardware: .number(70)), key = screen.descriptor.key
        screen.ceilingOnly = true
        let (core, _) = rig([screen]), t = core.beginSession()!
        _ = core.apply(key, .number(50), token: t)
        var p = CeilingPreview()
        if afterAnother { let shown = p.start(30, on: core, key: key, token: t, now: 0); #expect(shown == nil && screen.hardware == .number(30)) }
        let why = p.start(90, on: core, key: key, token: t, now: 0)
        #expect(why != nil && p.value == nil && screen.hardware == .number(50) && core.heldValues()[key] == .number(50))
        core.turnOff(reason: "test")
        #expect(screen.hardware == .number(70))
    }
}
