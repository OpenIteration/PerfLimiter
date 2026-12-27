// What the panel and the Limits page say and do when an answer is missing, a measurement is running or the helper goes.
// Made-up states and a pretend helper only. Runs with the other WholeApp tests (see there for the environment it needs).
import Testing
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private let isolated = HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil

/// Keeps what it was sent and reports it back.
private final class EchoHelper: HelperClient {
    var stored = LimitConfig(), sent: [LimitConfig] = []
    private func answer(_ done: @escaping (HelperStatus?) -> Void) {
        var s = HelperStatus()
        s.config = stored; s.applied = stored.enabled; s.fansAlone = true; s.overclockAvailable = true; s.gpuMemoryRange = GPUMemoryRange(totalMB: 49_152, defaultMB: 36_864)
        DispatchQueue.main.async { done(s) }
    }
    override func status(_ done: @escaping (HelperStatus?) -> Void) { answer(done) }
    override func heartbeat(_ done: @escaping (Bool) -> Void) { done(true) }
    override func beginSession(minutes: Int, _ done: @escaping (UInt64) -> Void) { DispatchQueue.main.async { done(7) } }
    override func releaseAll(_ done: @escaping (HelperStatus?) -> Void) { stored.enabled = false; stored.session = nil; answer(done) }
    override func apply(_ c: LimitConfig, _ done: @escaping (HelperStatus?) -> Void) { stored = c; sent.append(c); answer(done) }
    override func beginAppRules(automatic: Bool, _ done: @escaping (UInt64, String) -> Void) { DispatchQueue.main.async { done(1, "") } }
    override func setAppRules(_ r: AppRulesRequest, _ done: @escaping (AppRulesStatus?) -> Void) {
        var s = AppRulesStatus(); s.session = r.session; s.revision = r.revision
        s.rules = r.rules.map { AppRuleStatus(id: $0.id, target: $0.target, state: .waiting) }
        DispatchQueue.main.async { done(s) }
    }
}

extension WholeApp { @MainActor @Suite(.serialized, .enabled(if: isolated)) struct WholeAppTruth {
    private func said<V: View>(_ v: V, height: CGFloat = 200) -> String { spoken(v, height: height).map { $0.label + " " + $0.value }.joined(separator: "\n") }
    /// The card of a panel that was opened while `on` was on.
    private func card(_ m: AppModel, opened on: Set<ActiveThing>) -> String {
        let place = ActiveNowPlace(); _ = place.rows(on: on, known: true)
        return said(ActiveNowCard(goals: m.goals, boost: m.extraBrightness, place: place).environmentObject(m))
    }
    private func echo() async -> (EchoHelper, AppModel) {
        SliderMemory().defaults.removeObject(forKey: SliderMemory.key)
        let h = EchoHelper(), m = AppModel(helper: h).onPretendMac()
        m.stopMonitoring(); m.helperInstalled = true; m.helperReachable = true; m.config = LimitConfig()
        m.consent = ExperimentalConsent(saved: [ExperimentalControl.gpuPower, .fans, .gpuMemory].map(\.rawValue))
        m.fans = FanDriver(bus: FakeFanBus()).all
        await settle(m)
        return (h, m)
    }
    private func settle(_ m: AppModel) async {
        try? await Task.sleep(nanoseconds: 500_000_000); m.refreshStatus(); try? await Task.sleep(nanoseconds: 100_000_000)
    }

    // MARK: the card "On now"

    @Test func anOffWithoutAnAnswerIsNotCalledOff() {
        let m = MadeUp.model(limits: true, apps: false, filled: false)
        m.helperReachable = false; m.config.enabled = false; m.stops.owed = OwedStop(session: 1)
        let unsure = card(m, opened: [.limits])
        #expect(unsure.contains(OffWords.answer(stillOn: nil)) && !unsure.contains("switched off"), "\(unsure)")
        m.helperReachable = true                                    // it answers, but has not confirmed the Off yet
        #expect(card(m, opened: [.limits]).contains(OffWords.answer(stillOn: nil)))
        m.stops.owed = nil
        #expect(card(m, opened: [.limits]).contains("Limits are switched off"))
    }
    @Test func sustainedPerformanceWithoutAnAnswerIsNotCalledOff() {
        let m = MadeUp.model(apps: false, filled: false)
        m.helperReachable = false; m.stops.owed = OwedStop(session: 1)
        let unsure = card(m, opened: [.sustained])
        #expect(unsure.contains("Sustained performance: not known") && unsure.contains("may still be on") && !unsure.contains("switched off"), "\(unsure)")
        m.helperReachable = true                                    // it answers, but has not confirmed the Off yet
        #expect(card(m, opened: [.sustained]).contains("Sustained performance: not known"))
        m.stops.owed = nil
        #expect(card(m, opened: [.sustained]).contains("Sustained performance is switched off"))
        m.stops.owed = OwedStop(session: 1); m.helperInstalled = false             // no helper is left that could hold it
        #expect(card(m, opened: [.sustained]).contains("Sustained performance is switched off"))
    }
    @Test func fansThatSustainedPerformanceHoldsAreNotOnAuto() {
        let m = MadeUp.model(apps: false, filled: false)
        m.fansBeforeOverclock = (3000, nil); m.config.overclock = true; m.config.fanRPM = 5777
        let held = card(m, opened: [.fans])
        #expect(held.contains("Fans: set by Sustained performance") && !held.contains("Fans: Auto"), "\(held)")
        m.config.overclock = nil; m.config.fanRPM = nil
        #expect(card(m, opened: [.fans]).contains("Fans: Auto"))
    }
    @Test func aGoalOverAProfileGoesBackToTheProfile() async {
        let (_, m) = await echo()
        func start() async {
            m.goals = GoalsModel(goals: Goal.examples, hands: m.goalHands(GoalStore(path: "/nowhere/goals.json")))
            m.goals.preview(m.goals.goals[3]); m.goals.start(); await settle(m)
            #expect(m.goals.run != nil && m.goals.beneath?.on == true, "\(m.goals.problem ?? "")")
        }
        m.setCPU(90); m.setEnabled(true); await settle(m); await start()
        #expect(card(m, opened: []).contains("Stop goes back to your own limits."))
        m.restoreEverything(); await settle(m)
        let p = m.profiles.settings.profiles[1]
        m.profiles.choose(p); await settle(m); await start()
        let over = card(m, opened: [])
        #expect(over.contains("Stop goes back to the profile “\(p.name)”.") && !over.contains("your own limits"), "\(over)")
        m.restoreEverything(); await settle(m)
    }

    // MARK: the switch and the first question

    @Test func theMenuCommandShowsItsQuestion() {
        let d = UserDefaults.standard, was = d.object(forKey: FirstActivation.key)
        d.removeObject(forKey: FirstActivation.key); defer { d.set(was, forKey: FirstActivation.key) }
        let m = MadeUp.model(apps: false, filled: false)
        m.settingsTab = "monitor"
        m.switchLimitsFromMenu()
        #expect(m.activationAsking && m.settingsTab == "limits" && !m.config.enabled)
        m.settingsVisible = true                                    // the window opens after the question was asked
        #expect(m.activationAsking)
        m.settingsVisible = false                                   // nobody looks at it any more
        #expect(!m.activationAsking)
        m.settingsTab = "monitor"; m.panelVisible = true            // the open panel shows it by itself
        m.switchLimitsFromMenu()
        #expect(m.activationAsking && m.settingsTab == "monitor")
        m.panelVisible = false
    }
    private func limitSwitch(_ m: AppModel) -> NSSwitch? {
        let host = NSHostingView(rootView: Form { LimitsNowSection() }.formStyle(.grouped).environmentObject(m).frame(width: 600, height: 700))
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.3)); host.layoutSubtreeIfNeeded()
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        return all(host).compactMap { $0 as? NSSwitch }.max { $0.convert($0.bounds, to: nil).maxY < $1.convert($1.bounds, to: nil).maxY }
    }
    @Test func theSwitchOnTheLimitsPageGoesOffWithoutAnAnswer() throws {
        let m = MadeUp.model(limits: true, apps: false, filled: false)
        m.helperReachable = false
        #expect(try #require(limitSwitch(m)).isEnabled)
        m.config.enabled = false
        #expect(try #require(limitSwitch(m)).isEnabled == false)
    }
    @Test func theLimitsPageNamesWhatStays() {
        let m = MadeUp.model(limits: true, apps: false, filled: false)
        func page() -> String { said(Form { LimitsNowSection() }.formStyle(.grouped).environmentObject(m).frame(height: 700), height: 700) }
        #expect(page().contains("Turn off to hand control back to macOS"))
        MadeUp.holdMore(m)
        let line = StopPreview.switchLine(m.recoveryFacts)
        #expect(line.contains("custom fans") && page().contains(line), "\(page())")
    }

    // MARK: a calibration

    enum Choice: CaseIterable { case on, cpu, gpu, link, neverPause, fans, memory }
    /// The run used to go on, and its copy from before then overwrote the choice.
    @Test(arguments: Choice.allCases) func aChoiceDuringACalibrationStays(_ c: Choice) async {
        let (h, m) = await echo()
        m.config.linked = false; m.setCPU(60); m.setGPU(50); await settle(m)
        m.calibrating = true; h.apply(m.config.calibrationProbe()) { _ in }
        let before = h.sent.count
        switch c {
        case .on: m.setEnabled(true)
        case .cpu: m.setCPU(40)
        case .gpu: m.setGPU(30)
        case .link: m.setLinked(true)
        case .neverPause: m.update { $0.excludedApps = ["Mail"] }
        case .fans: m.setFanRPM(3000)
        case .memory: m.setGPUMemory(40_960)
        }
        #expect(!m.calibrating)
        await settle(m); await settle(m)
        #expect(h.sent.count > before + 1 && h.sent[before].cpuLevel == 60 && h.sent[before].gpuLevel == 50, "the settings from before go back first")
        switch c {
        case .on: #expect(m.config.enabled && h.stored.enabled && h.stored.gpuLevel == 50)
        case .cpu: #expect(h.stored.cpuLevel == 40 && h.stored.gpuLevel == 50)
        case .gpu: #expect(h.stored.cpuLevel == 60 && h.stored.gpuLevel == 30)
        case .link: #expect(h.stored.linked && h.stored.gpuLevel == 60)
        case .neverPause: #expect(h.stored.excludedApps == ["Mail"] && h.stored.cpuLevel == 60)
        case .fans: #expect(h.stored.fanRPM == 3000 && h.stored.cpuLevel == 60)
        case .memory: #expect(h.stored.gpuMemoryMB == 40_960 && h.stored.cpuLevel == 60)
        }
        #expect(m.config.cpuLevel == h.stored.cpuLevel && m.config.gpuLevel == h.stored.gpuLevel)
        m.restoreEverything(); await settle(m)
    }

    /// The end of the run used to ask for its copy from before, with Sustained performance in it. No await between
    /// the calls: the load never starts.
    @Test(.enabled(if: OwnWork.allowed(ProcessInfo.processInfo.thermalState)), arguments: [true, false])
    func sustainedPerformanceSwitchedOffDuringACalibrationStaysOff(ownFans: Bool) async {
        let (h, m) = await echo()
        if ownFans { m.setFanRPM(3000); await settle(m); await settle(m) }
        m.startOverclock(fullFans: false, moreGPUMemory: false); await settle(m)
        #expect(m.overclockOn && h.stored.wantsOverclock)
        m.calibrateGPU()
        #expect(m.calibrating)
        m.stopOverclock()
        #expect(!m.calibrating && !m.overclockOn)
        m.cancelCalibration()
        #expect(!m.overclockOn)
        await settle(m); await settle(m)
        #expect(!m.overclockOn && !h.stored.wantsOverclock && h.sent.last?.wantsOverclock == false)
        #expect(m.config.fanRPM == (ownFans ? 3000 : nil) && h.stored.fanRPM == m.config.fanRPM)
        m.restoreEverything(); await settle(m)
    }

    // MARK: the helper goes, or is updated

    @Test func aCancelledUninstallChangesNothing() {
        let m = MadeUp.model(limits: true, apps: false, filled: false)
        m.uninstallEnded(ok: false, output: "execution error: User canceled. (-128)", installed: true)
        #expect(m.config.enabled && m.helperReachable && m.helperStatus != nil && m.helperInstalled && m.installMessage == "Cancelled.")
    }
    /// The brightness itself is not looked at here: a run that only draws never touches the display.
    @Test func afterAnUninstallNothingGoesOnAlone() {
        let m = MadeUp.model(limits: true, apps: false, filled: false)
        m.optimizeOn = true; m.config.overclock = true; m.config.session = 7; m.config.gpuMemoryMB = 40_960; m.calibrating = true
        m.fansBeforeOverclock = (3000, nil)
        m.uninstallEnded(ok: true, output: "", installed: false)
        #expect(!m.config.enabled && !m.optimizeOn && !m.helperReachable && m.helperStatus == nil && !m.helperInstalled)
        #expect(!m.overclockOn && !m.config.wantsManaging && m.config.session == nil && !m.calibrating)
        let left = card(m, opened: []).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(m.fansBeforeOverclock.one == nil && left.isEmpty, "\(left)")
    }
    @Test func theUpdateNoteCountsAppBudgets() {
        let m = MadeUp.model(apps: false, filled: false)
        m.helperOutdated = true
        #expect(m.helperUpdateNote == nil)
        m.helperStatus?.appBudgetCount = 1
        #expect(m.helperUpdateNote != nil)
    }
    @Test func theUpdateCardSaysHowTheHelperReallyIs() {
        let m = MadeUp.model(apps: false, filled: false)
        func panel() -> String { said(PopoverView().environmentObject(m), height: 1600) }
        m.helperOutdated = true; m.helperUpdateLater = false
        #expect(panel().contains(HelperAccess.updateAvailable.reason))
        m.helperReachable = false
        let silent = panel()
        #expect(silent.contains(HelperAccess.silent.reason) && !silent.contains("keeps working"))
        m.helperUnreadable = 2
        #expect(panel().contains(HelperAccess.unreadable.title))
        m.helperStatus = nil; m.helperUnreadable = 0; m.stops.tried = false        // just started: the first answer is on its way
        #expect(m.askingFirst && m.updateCard == .updateAvailable)
    }

    // MARK: the rest

    @Test func aReadingThatFailedEmptiesItsGraph() {
        let m = MadeUp.model(apps: false, filled: false)
        #expect(m.tempHistory.values.count == 90 && m.systemPowerHistory.values.count == 90)
        var s = MadeUp.sample(); s.socTempC = 0; s.systemPowerW = 0
        m.ingest(s, elapsed: 1)
        #expect(m.tempHistory.values.isEmpty && m.systemPowerHistory.values.isEmpty)
        #expect(MonitorTab.temperature(0) == "No reading" && MonitorTab.temperature(58).hasSuffix(" °C"))
        m.ingest(MadeUp.sample(), elapsed: 1)
        #expect(m.tempHistory.values == [58] && m.systemPowerHistory.values == [48])
    }
    @Test func restoreLeavesNoOlderBudgetToUndo() async throws {
        let (_, m) = await echo()
        let i = AppListItem(id: ProcessIdentity(pid: 99_999, startSec: 1, startUsec: 0), name: "Pretend", bundleID: "test.pretend", path: "/nowhere")
        let half = try CPUBudget.make(2, .cores, logicalCPUs: 8).get(), quarter = try CPUBudget.make(1, .cores, logicalCPUs: 8).get()
        m.apps.set(i, budget: half, alert: nil, seconds: nil); await settle(m)
        m.apps.set(i, budget: quarter, alert: nil, seconds: nil); await settle(m)
        #expect(m.apps.managed[i.id]?.before?.budget == half)
        m.apps.releaseAllBudgets()
        #expect(m.apps.budgetCount == 0 && m.apps.managed[i.id]?.before == nil)
        await settle(m)
        #expect(m.apps.managed[i.id] == nil, "an app with nothing left to say leaves the list")
    }
    @Test func theFirstRunOpensThePreviewItPromises() {
        let m = MadeUp.model(apps: false, filled: false)
        m.onboarding = .optimize; m.settingsTab = "general"
        m.showOptimizePreview()
        #expect(m.onboarding == nil && m.settingsTab == "optimize" && m.optimizeSettings.activation == .preview)
    }
} }
