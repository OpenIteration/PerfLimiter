// The card right under the panel's header: what is on, until when, and its own way out. Made-up states only.
import Testing
import SwiftUI
import AppKit
@testable import PerfLimiterCore
@testable import PerfLimiterShared
@testable import PerfLimiter

private let isolated = HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil

/// Inside WholeApp: every AppModel shares the preferences of the process, and there no helper can be reached.
extension WholeApp { @MainActor @Suite(.serialized, .enabled(if: isolated)) struct WholeAppActiveNow {
    private func card(_ m: AppModel, size: TextSize = .standard, boost: ExtraBrightness? = nil, place: ActiveNowPlace? = nil) -> some View {
        ActiveNowCard(goals: m.goals, boost: boost ?? m.extraBrightness, place: place).environmentObject(m).environment(\.textScale, size.scale)
    }
    private func buttons(_ m: AppModel) -> [String] { spoken(card(m)).filter { $0.role == "AXButton" }.map(\.label) }
    private func text(_ v: some View) -> String { spoken(v).map { $0.label + " " + $0.value }.joined(separator: "\n") }
    private func held(_ m: AppModel, fans: Bool = true, memory: Bool = true) {
        if fans { m.config.fanRPM = 3000; m.helperStatus?.fields?.append(MadeUp.field("fan.speed", "0", "Fan 1 speed", .systemManaged, .number(3000), "Fan controller")) }
        if memory { m.config.gpuMemoryMB = 40_960; m.helperStatus?.gpuMemoryLimitMB = 40_960; m.helperStatus?.fields?.append(MadeUp.field("gpu.memory", "system", "GPU memory limit", .number(0), .number(40_960), "macOS setting")) }
    }

    @Test func nothingIsThereWhileNothingIsOn() {
        let m = MadeUp.model(apps: false, filled: false)
        #expect(NSHostingView(rootView: card(m)).fittingSize.height == 0 && buttons(m).isEmpty)
        #expect(m.headerLine == m.managerLine && !m.restoreWaits)
    }
    @Test func eachThingThatIsOnHasItsOwnWayOut() {
        let m = MadeUp.model(limits: true, apps: false, filled: false)
        #expect(buttons(m) == ["Turn limits off"] && m.headerLine == "Limits are on")
        m.keepAwakeEnds = Date().addingTimeInterval(3600)
        #expect(buttons(m) == ["Turn limits off", "End Keep awake"])
    }
    /// Its Stop gives the limits back, so they are not offered a second time with another word.
    @Test func theLimitsOfAGoalBelongToItsLine() {
        let m = MadeUp.model(limits: true, onAC: false, apps: false, filled: false), d = GoalDesk()       // pretend hands: no helper is asked
        d.goals.preview(d.goals.goals[3]); d.goals.start()
        let seen = spoken(ActiveNowCard(goals: d.goals, boost: m.extraBrightness).environmentObject(m)).filter { $0.role == "AXButton" }.map(\.label)
        #expect(d.goals.setsLevels && seen == ["Stop the goal Quiet"], "\(seen)")
    }
    /// A helper that does not answer: the way out stays, and nothing is called "in force".
    @Test func whatIsNotKnownIsSaid() {
        let m = MadeUp.model(limits: true, apps: false, filled: false)
        m.helperReachable = false
        let said = spoken(card(m)).map { $0.label + $0.value }.joined(separator: "\n")
        #expect(said.contains("not known whether this is in force") && !said.contains("In force:") && buttons(m) == ["Turn limits off"])
        #expect(m.headerLine == m.managerLine)
    }
    /// Never "Auto" over something that was not given back.
    @Test func aPendingRestoreIsInTheHeader() {
        let m = MadeUp.model(limits: true, apps: false, filled: false)
        m.helperStatus = MadeUp.helper(limits: true, pending: true)
        #expect(m.restoreWaits && m.headerLine.hasPrefix("Restore pending"))
        #expect(StatusPill(limiting: true, pending: true).word == "Pending" && StatusPill(limiting: false, unknown: true, pending: true).word == "Unknown")
    }
    /// "Turn off" stands next to what it gives back and nothing else, and what stays has its own way out.
    @Test func theLimitsRowListsOnlyWhatItsButtonGivesBack() {
        let m = MadeUp.model(limits: true, apps: false, filled: false); held(m)
        let stays = Set(m.stopPreview(.limits).stays.map(\.id))
        #expect(stays.isSuperset(of: ["fans", "gpu.memory"]))
        #expect(m.heldByLimits == ["CPU time budget (pauses busy apps)", "GPU power cap"])
        #expect(buttons(m) == ["Turn limits off", "Set the fans to Auto", "Set GPU memory to Auto"])
        let said = text(card(m))
        #expect(said.contains("Custom fans: \(3000.formatted()) rpm") && said.contains("Custom GPU memory: 40 GB"))
        m.helperStatus?.fansAlone = false                                   // an older helper: there the fans end with the limits
        #expect(m.heldByLimits.contains("Fan 1 speed") && !m.stopPreview(.limits).stays.contains { $0.id == "fans" })
    }
    @Test func whatIsHeldWithoutLimitsHasARowToo() {
        let m = MadeUp.model(apps: false, filled: false); held(m, memory: false)
        #expect(buttons(m) == ["Set the fans to Auto"] && m.headerLine == "CPU and GPU are managed by macOS")
        let bright = ExtraBrightness(on: true), dark = MadeUp.model(apps: false, filled: false)
        #expect(spoken(card(dark, boost: bright)).filter { $0.role == "AXButton" }.map(\.label) == ["Turn Extra brightness off"])
        m.helperReachable = false
        #expect(buttons(m).isEmpty && text(card(m)).contains("when the helper last answered"))
    }
    /// A speed Sustained performance set ends with it. One the person had before stays after it.
    @Test func fansOfSustainedPerformanceAreNotThePersonsOwn() {
        let m = MadeUp.model(apps: false, filled: false)
        m.config.overclock = true; m.config.fanRPM = 5777; m.config.gpuMemoryMB = 40_960
        #expect(!m.ownFans && !m.ownGPUMemory && buttons(m) == ["Turn Sustained performance off"])
        m.fansBeforeOverclock = (5777, nil); m.gpuMemoryBeforeOverclock = 40_960
        #expect(m.ownFans && m.ownGPUMemory)
    }
    @Test func theBrightnessCeilingIsNamed() {
        let m = MadeUp.model(limits: true, apps: false, filled: false)
        m.userFields = [MadeUp.field("display.brightness", "builtin", "Display brightness", .number(90), .number(60), "macOS setting")]
        #expect(m.heldByLimits.last == "Display brightness" && text(card(m)).contains("Display brightness"))
        #expect(m.stopPreview(.limits).givesBack.contains { $0.id == "display.brightness" })
    }
    @Test func optimizeWithoutALevelIsNotCalledALimit() {
        let m = MadeUp.model(limits: true, apps: false, filled: false)
        m.optimizeOn = true; m.config.cpuLevel = 100; m.config.gpuLevel = 100; m.helperStatus?.config = m.config; m.helperStatus?.fields = []
        #expect(text(card(m)).contains("Optimize is starting") && !text(card(m)).contains("100 %") && m.headerLine == "Optimize is on")
        m.optimizePause = "Paused for 15 minutes"
        #expect(text(card(m)).contains("Optimize: paused for 15 minutes") && m.headerLine == "Optimize is paused")
        m.optimizeOn = false
    }
    @Test func theCardIsSettledWhenThePanelOpens() {
        let p = ActiveNowPlace()
        #expect(p.rows(on: [], known: false).isEmpty && p.rows(on: [.limits], known: true) == [.limits])   // the helper's first answer still counts
        #expect(p.rows(on: [.fans], known: true) == [.limits])
        p.closed(); #expect(p.rows(on: [.fans], known: true) == [.fans])
    }
    /// No row comes or goes above the switch while the panel is open.
    @Test(arguments: [false, true]) func theSwitchDoesNotMoveWhenItIsPressed(startsOn: Bool) {
        let m = MadeUp.model(limits: startsOn, apps: false, filled: false)
        let host = NSHostingView(rootView: PopoverView().environmentObject(m).frame(height: 1600, alignment: .top))
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 1600), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host
        func top() -> CGFloat? {
            for _ in 0..<4 { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
            func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
            // The uppermost switch of the panel is "Limit performance".
            return all(host).filter { $0 is NSSwitch }.map { 1600 - $0.convert($0.bounds, to: nil).maxY }.min()
        }
        func limits(_ on: Bool) { m.config.enabled = on; m.helperStatus = MadeUp.helper(limits: on); m.helperStatus?.config = m.config }
        guard let before = top() else { Issue.record("the switch was not found"); return }
        limits(!startsOn); let after = top()
        limits(startsOn); let again = top()
        held(m); let fans = top()
        #expect(before > 100 && after == before && again == before, "\(before) \(after ?? -1) \(again ?? -1) \(fans ?? -1)")
        // Here only the switch's own line gets longer ("Stays: custom fans, …"), and the switch stands in the middle of its lines.
        #expect(abs((fans ?? 0) - before) < 10)
        w.contentView = nil
    }
    @Test(arguments: [TextSize.standard, .largest]) func itFitsThePanel(size: TextSize) {
        let m = MadeUp.model(limits: true, size: size, apps: false, filled: false)
        m.keepAwakeEnds = Date().addingTimeInterval(3600)
        let width = 332 * size.scale, v = NSHostingView(rootView: card(m, size: size).frame(width: width))
        #expect(v.fittingSize.width == width && v.fittingSize.height > 60 && v.fittingSize.height < 260 * size.scale)
    }
} }
