// The real AppModel over a pretend helper: the helper's rules for a request (Engine.apply) on the
// real coordinator with pretend hardware. scripts/test.sh runs these in a read-only run with a
// home folder of its own; without that they are skipped, because AppModel reads the user's files.
import Testing
import Foundation
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private let isolated = HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil

private final class PretendHelper: HelperClient {
    let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged, title: "GPU power cap")
    let ac = FakeAdapter("power.mode", scope: "ac", hardware: .number(0), title: "Low Power Mode (adapter)")
    lazy var core = ControlCoordinator(adapters: [gpu, ac], store: MemoryJournalStore(), clock: VirtualClock())
    var stored = LimitConfig()
    var token: SessionToken?
    var log: [String] = []
    /// How long giving everything back takes.
    var releaseDelay = 0.0
    var unreadable: Bool?
    /// Takes nothing in and answers nothing.
    var deaf = false
    override init() { super.init(); core.start() }

    private func answer(_ done: @escaping (HelperStatus?) -> Void, after delay: Double = 0) {
        if deaf { DispatchQueue.main.async { done(nil) }; return }
        var s = HelperStatus()
        s.config = stored
        s.applied = stored.enabled && core.mode == .managing
        s.fields = core.status()
        s.recordUnreadable = unreadable
        s.gpuCapW = gpu.hardware.number.map { $0 / 1000 }
        s.lowPowerMode = ac.hardware == .number(1)
        s.fansAlone = true; s.perFanSpeeds = true; s.overclockAvailable = true
        s.gpuMemoryRange = GPUMemoryRange(totalMB: 49_152, defaultMB: 36_864)
        s.gpuMemoryLimitMB = stored.gpuMemoryMB ?? 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { done(s) }
    }
    override func status(_ done: @escaping (HelperStatus?) -> Void) { _ = core.observe(); answer(done) }
    override func heartbeat(_ done: @escaping (Bool) -> Void) { done(true) }
    override func beginSession(minutes: Int, _ done: @escaping (UInt64) -> Void) {
        log.append("begin")
        token = core.beginSession()
        let g = token?.generation ?? 0
        DispatchQueue.main.async { done(g) }
    }
    override func releaseAll(_ done: @escaping (HelperStatus?) -> Void) {
        if deaf { answer(done); return }
        log.append("releaseAll")
        stored.enabled = false; stored.session = nil; stored.clearHeldRequests()
        core.turnOff(reason: "test"); token = nil
        answer(done, after: releaseDelay)
    }
    override func apply(_ c: LimitConfig, _ done: @escaping (HelperStatus?) -> Void) {
        log.append("apply enabled=\(c.enabled) gpu=\(c.effectiveGPU)\(c.automatic == true ? " by itself" : "")")
        guard c.wantsManaging else {
            let was = core.mode == .managing
            stored = c; stored.session = nil
            if was { core.turnOff(reason: "requested", keepingChoices: c.automatic == true); token = nil }
            answer(done, after: was ? releaseDelay : 0); return
        }
        guard let t = token, core.isCurrent(t), c.session == t.generation else { answer(done); return }
        stored = c
        if c.automatic != true { core.resume(gpu.descriptor.key); core.resume(ac.descriptor.key) } else { _ = core.observe() }
        let on = c.enabled && !c.wantsOverclock, level = on ? c.effectiveGPU : 100
        if level < 100 { _ = core.apply(gpu.descriptor.key, .number((c.gpuReferenceWatts * Double(level) * 10).rounded()), token: t) }
        else { core.releaseField(gpu.descriptor.key) }
        if on, c.cpuRule(level: c.effectiveCPU).asksForLowPowerMode { _ = core.apply(ac.descriptor.key, .number(1), token: t) }
        else { core.releaseField(ac.descriptor.key) }
        answer(done)
    }
    /// The app budgets the helper holds.
    var budgets: [AppRule] = []
    private var rulesSession: UInt64 = 0
    override func beginAppRules(automatic: Bool, _ done: @escaping (UInt64, String) -> Void) {
        rulesSession += 1; budgets = []
        let s = rulesSession
        DispatchQueue.main.async { done(s, "") }
    }
    override func setAppRules(_ r: AppRulesRequest, _ done: @escaping (AppRulesStatus?) -> Void) {
        budgets = r.rules
        var s = AppRulesStatus()
        s.session = r.session; s.revision = r.revision
        s.rules = r.rules.map { AppRuleStatus(id: $0.id, target: $0.target, state: .waiting) }
        DispatchQueue.main.async { done(s) }
    }
    override func applyAndWait(_ c: LimitConfig) { apply(c) { _ in } }
}

@MainActor private final class App {
    let helper = PretendHelper()
    let model: AppModel
    init(allowed: [ExperimentalControl] = []) {
        SliderMemory().defaults.removeObject(forKey: SliderMemory.key)
        model = AppModel(helper: helper).onPretendMac()
        model.stopMonitoring()                     // nothing by itself: each test moves the time
        model.helperInstalled = true; model.helperReachable = true
        model.config = LimitConfig()
        model.consent = ExperimentalConsent(saved: allowed.map(\.rawValue))
    }
    func wait(_ seconds: Double = 0.5) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    func settle() async { await wait(); model.refreshStatus(); await wait(0.1) }
}

@MainActor @Suite(.serialized, .enabled(if: isolated)) struct WholeApp {
    // MARK: "Switch limits off" in the palette

    /// It is said when the helper has answered, and what is said is what the helper reports.
    @Test func limitsOffIsToldAfterTheAnswer() async {
        let a = App(), m = a.model
        await a.settle()
        m.setCPU(50); m.setEnabled(true); await a.settle()
        a.helper.releaseDelay = 0.4
        var told: [String] = []
        m.limitsOffAndTell { told.append($0) }
        await a.wait(0.15); #expect(told.isEmpty, "the helper has not answered yet")
        await a.wait(0.7); #expect(told == ["Limits are switched off."] && !m.config.enabled && !a.helper.stored.enabled && m.restoreNote == nil)
    }
    @Test func limitsThatAreNotOffAreNotCalledOff() async {
        let a = App(), m = a.model
        await a.settle()
        m.setCPU(50); m.setEnabled(true); await a.settle()
        a.helper.deaf = true
        var told: [String] = []
        m.limitsOffAndTell { told.append($0) }; await a.wait()
        #expect(told == ["The helper did not answer, so the limits may still be on."] && m.restoreNote == told.first && m.settingsTab == "limits")
        a.helper.deaf = false; m.setEnabled(false); await a.settle()
    }

    // MARK: Link CPU and GPU

    @Test(arguments: [false, true])
    func linkingWithoutTheAllowedGPULimitSetsNone(limitsOnFirst: Bool) async {
        let a = App(), m = a.model
        await a.settle()
        m.setCPU(50)
        if limitsOnFirst { m.setEnabled(true); await a.settle() }
        m.setLinked(true)
        #expect(!m.config.linked && m.consentAsked.contains(.gpuPower))
        m.answerConsent(.gpuPower, allow: false)
        if !limitsOnFirst { m.setEnabled(true) }
        await a.settle()
        #expect(m.config.enabled && m.config.cpuLevel == 50 && m.config.effectiveGPU == 100)
        #expect(a.helper.gpu.writes.isEmpty && !a.helper.log.contains { $0.contains("gpu=50") })
    }

    @Test func aLinkFromElsewhereEndsWhenTheCPUIsMovedWithoutTheAllowedLimit() async {
        let a = App(), m = a.model
        await a.settle()
        m.config.linked = true
        m.setEnabled(true); await a.settle()
        m.setCPU(50); await a.settle()
        #expect(m.config.cpuLevel == 50 && !m.config.linked && m.config.effectiveGPU == 100 && a.helper.gpu.writes.isEmpty)
    }

    @Test func linkingWorksOnceAllowed() async {
        let a = App(allowed: [.gpuPower]), m = a.model
        await a.settle()
        m.setCPU(50); m.setEnabled(true); m.setLinked(true)
        await a.settle()
        #expect(m.config.linked && m.config.gpuLevel == 50 && a.helper.gpu.hardware != .systemManaged)
        m.setCPU(70); await a.settle()
        #expect(m.config.gpuLevel == 70)
    }

    // MARK: Off and quickly On again

    @Test(arguments: [0.0, 0.4], [0.0, 0.15])
    func onPressedBeforeOffIsAnsweredStays(release: Double, gap: Double) async {
        let a = App(), m = a.model
        await a.settle()
        m.setCPU(50); m.setEnabled(true); await a.settle()
        a.helper.releaseDelay = release
        m.setEnabled(false)
        if gap > 0 { await a.wait(gap) }
        m.setEnabled(true)
        await a.wait(0.8); await a.settle()
        #expect(m.config.enabled && a.helper.stored.enabled && a.helper.core.mode == .managing && a.helper.ac.hardware == .number(1), "\(a.helper.log)")
    }

    @Test func onPressedBeforeRestoreEverythingIsAnsweredStays() async {
        let a = App(), m = a.model
        await a.settle()
        m.setCPU(50); m.setEnabled(true); await a.settle()
        a.helper.releaseDelay = 0.4
        var told: RestoreResult?
        m.restoreEverything { told = $0 }
        await a.wait(0.15)
        m.setEnabled(true)
        await a.wait(0.8); await a.settle()
        #expect(told == .restored)
        #expect(m.config.enabled && a.helper.stored.enabled && a.helper.ac.hardware == .number(1), "\(a.helper.log)")
    }

    /// The helper goes away while Off is under way, and On is pressed: later answers must still count.
    @Test func onWithoutAHelperLeavesNothingWaiting() async {
        let a = App(), m = a.model
        await a.settle()
        m.setCPU(50); m.setEnabled(true); await a.settle()
        a.helper.releaseDelay = 0.2
        m.setEnabled(false)
        m.helperReachable = false
        m.setEnabled(true)
        await a.wait(0.4)
        #expect(!m.config.enabled && !m.applying)
    }

    @Test func restoreEverythingDoesNotSayRestoredWhenTheRecordCannotBeRead() async {
        let a = App(), m = a.model
        await a.settle()
        a.helper.unreadable = true
        var told: RestoreResult?
        m.restoreEverything { told = $0 }
        await a.settle()
        #expect(told == .recordUnreadable && m.restoreNote?.contains("cannot be read") == true)
        #expect(m.managerLine.contains("cannot be read"))
    }

    /// Controls can report their own value again while redrawing; a link set with plctl stays then.
    @Test func reportingTheSameCPULevelAgainKeepsALinkFromElsewhere() async {
        let a = App(), m = a.model
        await a.settle()
        m.config.linked = true; m.config.cpuLevel = 50; m.config.gpuLevel = 50
        m.setCPU(50)
        #expect(m.config.linked && m.config.gpuLevel == 50 && m.consentAsked.isEmpty)
    }

    @Test func offStaysOff() async {
        let a = App(), m = a.model
        await a.settle()
        m.setCPU(50); m.setEnabled(true); await a.settle()
        a.helper.releaseDelay = 0.2
        m.setEnabled(false); m.setEnabled(true); m.setEnabled(false)
        await a.wait(0.6); await a.settle()
        #expect(!m.config.enabled && a.helper.core.ownedCount == 0 && a.helper.ac.hardware == .number(0))
    }

    // MARK: what stays when the limits are switched off

    /// Off is for the limits. Fans and GPU memory are controls of their own; only Restore everything ends them.
    @Test(arguments: [false, true], [false, true])
    func offNamesAndKeepsWhatIsItsOwnControl(fans: Bool, memory: Bool) async {
        let a = App(allowed: [.gpuPower, .fans, .gpuMemory]), m = a.model
        await a.settle()
        m.fans = FanDriver(bus: FakeFanBus()).all
        if fans { m.setFanRPM(3000) }
        if memory { m.setGPUMemory(40_960) }
        m.setGPU(50); m.setEnabled(true); await a.settle()
        #expect(a.helper.gpu.hardware != .systemManaged)
        m.setEnabled(false); await a.settle()
        #expect(!a.helper.stored.enabled && a.helper.gpu.hardware == .systemManaged && a.helper.ac.hardware == .number(0))
        #expect(a.helper.stored.fanRPM == (fans ? 3000 : nil) && a.helper.stored.gpuMemoryMB == (memory ? 40_960 : nil))
        #expect(m.config.fanRPM == (fans ? 3000 : nil) && m.config.gpuMemoryMB == (memory ? 40_960 : nil))
        let note = m.history.events.last { $0.text.hasPrefix("Limits switched off") }?.text ?? ""
        #expect(note.contains("custom fans") == fans && note.contains("custom GPU memory") == memory && note.contains("Still active") == (fans || memory), "\(note)")
        m.restoreEverything(); await a.settle()
        #expect(a.helper.stored.fanRPM == nil && a.helper.stored.gpuMemoryMB == nil && !m.fanCustom && !m.gpuMemoryCustom)
    }

    // MARK: Optimize

    private func optimizing() async -> App {
        let a = App(allowed: [.gpuPower]), m = a.model
        await a.settle()
        m.setCPU(80)
        m.optimizeSettings.allowed = [.gpuCap]
        var b = BatteryReading.notYet
        b.takenAt = Date(); b.facts.hasBattery = true; b.facts.chargePercent = 15; b.onAC = false
        m.battery = b
        m.startOptimize()
        await a.settle()
        return a
    }

    @Test func linkingWhileOptimizeRunsTakesOver() async {
        let a = await optimizing(), m = a.model
        #expect(m.optimizeOn && a.helper.gpu.hardware != .systemManaged)
        m.setLinked(true)
        await a.settle()
        #expect(!m.optimizeOn && m.config.linked && m.config.cpuLevel == 80 && m.config.gpuLevel == 80)
        #expect(a.helper.stored.effectiveGPU == 80 && a.helper.stored.automatic == nil)
    }

    @Test func optimizeSetsItsLevelsAgainButNotOverAPersonsRequest() async {
        let a = await optimizing(), m = a.model
        let level = m.config.gpuLevel
        #expect(level < 100)
        m.config.gpuLevel = 100
        m.optimizeTick()
        #expect(m.config.gpuLevel == level)
        await a.settle()
        #expect(m.config.gpuLevel == level && a.helper.stored.gpuLevel == level)
        m.config.gpuLevel = 90; m.config.automatic = nil           // plctl set, taken over from the helper
        m.optimizeTick()
        #expect(m.config.gpuLevel == 90)
    }

    @Test func offAndOnAgainAfterOptimizeUsesThePersonsSliders() async {
        let a = await optimizing(), m = a.model
        a.helper.releaseDelay = 0.4
        m.setEnabled(false); m.setEnabled(true)
        await a.wait(0.8); await a.settle()
        #expect(m.config.enabled && !m.optimizeOn && m.config.cpuLevel == 80 && a.helper.stored.cpuLevel == 80)
    }

    // MARK: coming from 2.5.0 or earlier

    private func with(_ values: [String: Any], _ body: () async -> Void) async {
        let d = UserDefaults.standard, keys = ["consent.v1", "optimizeAllowed", "brightnessCeiling", "brightnessCeilingAdapter"]
        let before = keys.map { ($0, d.object(forKey: $0)) }
        for k in keys { d.set(values[k], forKey: k) }
        await body()
        for (k, v) in before { d.set(v, forKey: k) }
    }
    private func lowBattery(_ m: AppModel) {
        var b = BatteryReading.notYet
        b.takenAt = Date(); b.facts.hasBattery = true; b.facts.chargePercent = 8; b.onAC = false
        m.battery = b
    }

    /// The tick was the approval then, also with the GPU slider at 100 %.
    @Test func theGPULimitTickedForOptimizeBeforeTheQuestionExistedStillWorks() async {
        await with(["optimizeAllowed": ["gpuCap"]]) {
            SliderMemory().defaults.removeObject(forKey: SliderMemory.key)
            let h = PretendHelper(), m = AppModel(helper: h).onPretendMac()
            m.stopMonitoring(); m.helperInstalled = true; m.helperReachable = true
            m.refreshStatus(); try? await Task.sleep(nanoseconds: 300_000_000)
            lowBattery(m)
            m.startOptimize(); try? await Task.sleep(nanoseconds: 500_000_000)
            #expect(m.optimizeOn && m.consentAsked.isEmpty && h.gpu.hardware != .systemManaged)
            m.setEnabled(false); try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }
    /// Ticked and not allowed: the question comes up, and nothing claims that it runs.
    @Test func optimizeAsksForATickedGPULimitThatIsNotAllowed() async {
        let a = App(), m = a.model
        await a.settle()
        m.optimizeSettings.allowed = [.gpuCap]
        lowBattery(m)
        m.startOptimize(); await a.settle()
        #expect(!m.optimizeOn && !m.config.enabled && m.consentAsked == [.gpuPower])
        m.optimizeSettings.allowed = [.gpuCap, .lowPowerMode]
        m.startOptimize(); await a.settle()
        #expect(m.optimizeOn && a.helper.gpu.hardware == .systemManaged)
        #expect(m.optimizeLog.contains { $0.text == "Optimize started with: Low Power Mode." })
        m.setEnabled(false); await a.settle()
    }
    /// The card says it only while something is held that the update ends.
    @Test func theUpdateCardSaysThatItSwitchesTheLimitsOff() async {
        let a = App(), m = a.model
        await a.settle()
        m.helperOutdated = true
        #expect(m.helperUpdateNote == nil)
        m.setCPU(50); m.setEnabled(true); await a.settle()
        #expect(m.helperUpdateNote != nil)
        m.config.resumeAfterRestart = true
        #expect(m.helperUpdateNote != nil)                      // this helper does not know whose they are
        m.helperStatus?.endedBecause = HelperStatus.nothingEnded
        #expect(m.helperUpdateNote == nil)
        m.setEnabled(false); await a.settle()
    }
    @Test func aFanSpeedThatWasLeftOutIsExplainedAtTheFans() async {
        let a = App(), m = a.model
        await a.settle()
        #expect(m.fanStateLine == "macOS manages the fans.")
        m.helperStatus?.rejected = LimitConfig.staleFans
        #expect(m.fanStateLine == LimitConfig.staleFans && m.fanStateNeedsAttention)
    }
    @Test func loweringTheBatteryCeilingLeavesTheAdaptersAlone() async {
        await with(["brightnessCeiling": 80.0]) {
            let first = App().model
            #expect(first.brightnessCeilingAdapter == 80)
            first.brightnessCeiling = 40
            let next = App().model
            #expect(next.brightnessCeiling == 40 && next.brightnessCeilingAdapter == 80)
        }
    }

    // MARK: fans and Sustained performance

    @Test func theFanChoiceMadeDuringSustainedPerformanceStays() async {
        for choice in [nil, 4000] as [Int?] {
            let a = App(allowed: [.fans]), m = a.model
            await a.settle()
            m.fans = FanDriver(bus: FakeFanBus()).all
            m.setFanRPM(3000); await a.settle()
            m.startOverclock(fullFans: false); await a.settle()
            #expect(m.overclockOn && m.config.fanRPM == 3000)
            m.setFanRPM(choice); await a.settle()
            m.stopOverclock(); await a.settle()
            #expect(!m.overclockOn && m.config.fanRPM == choice && a.helper.stored.fanRPM == choice)
        }
    }

    // MARK: Did it help?

    @Test func aModeSwitchedOffByHandDuringAComparisonStaysOffAndEndsIt() async {
        let a = App(), m = a.model
        await a.settle()
        var time = 0.0
        var hands = m.trialHands()
        hands.now = { time }
        m.trials = TrialModel(hands: hands)
        func run() async { m.trials.start(); time += 60; m.trials.finishRun(); await a.settle() }
        m.beginTrial(TrialControl(gpu: false, level: 40)); await a.settle()
        await run()
        #expect(m.trials.underWay && a.helper.ac.hardware == .number(1) && a.helper.stored.automatic == nil)
        a.helper.ac.hardware = .number(0)                          // System Settings, during the second run
        await a.settle(); await a.settle()
        #expect(!m.trials.underWay && !m.config.enabled)
        #expect(m.trials.trial?.answer.joined().contains("changed during the comparison") == true)
        #expect(a.helper.ac.hardware == .number(0) && a.helper.ac.writes.count == 1)
    }

    /// Runs three to six are the comparison's own requests: they manage nothing the person took back.
    @Test func onlyTheStartAndKeepCountAsThePersonsWord() async {
        let a = App(), m = a.model
        await a.settle()
        var time = 0.0
        var hands = m.trialHands()
        hands.now = { time }
        m.trials = TrialModel(hands: hands)
        func run() async { m.trials.start(); time += 60; m.trials.finishRun(); await a.settle() }
        m.beginTrial(TrialControl(gpu: false, level: 40)); await a.settle()
        await run()
        #expect(a.helper.stored.enabled && a.helper.stored.automatic == nil)
        for _ in 0..<5 where m.trials.underWay { await run() }
        #expect(m.trials.trial?.phase == .finished)
        let on = a.helper.log.filter { $0.contains("enabled=true") }
        #expect(on.count > 1 && !on[0].contains("by itself") && on.dropFirst().allSatisfy { $0.contains("by itself") }, "\(a.helper.log)")
        #expect(!m.config.enabled && a.helper.ac.hardware == .number(0))
        m.trials.keep(); await a.settle()
        #expect(a.helper.stored.enabled && a.helper.stored.automatic == nil && a.helper.ac.hardware == .number(1))
        m.setEnabled(false); await a.settle()
    }

    // MARK: goals

    /// The ways a goal ends.
    enum Exit: String, CaseIterable { case time, stop, byHand, quit, helperSilent, helperRestarted, profile }

    /// A Mac with fans, GPU memory and one app budget of the person's own, and the goal Quiet over it.
    private func goalOn(before: Levels) async throws -> (App, UnsafeMutablePointer<Double>) {
        let a = App(allowed: [.gpuPower, .fans, .gpuMemory]), m = a.model
        await a.settle()
        m.fans = FanDriver(bus: FakeFanBus()).all
        m.setFanRPM(3000); m.setGPUMemory(40_960)
        m.update { $0.excludedApps = ["Mail"] }
        let app = AppListItem(id: ProcessIdentity(pid: 99_999, startSec: 1, startUsec: 0), name: "Pretend", bundleID: "test.pretend", path: "/nowhere")
        m.apps.set(app, budget: try CPUBudget.make(1, .cores, logicalCPUs: 8).get(), alert: nil, seconds: nil)
        m.config.cpuLevel = before.cpu; m.config.gpuLevel = before.gpu
        if before.on { m.setEnabled(true) }
        await a.settle()
        let later = UnsafeMutablePointer<Double>.allocate(capacity: 1); later.pointee = 0
        var hands = m.goalHands(GoalStore(path: "/nowhere/goals.json"))
        #expect(hands.holdsMore(), "the fans and the GPU memory stay when the limits go off")
        let real = hands.situation
        hands.situation = { var s = real($0); s.now += later.pointee; return s }
        m.goals = GoalsModel(goals: Goal.examples, hands: hands)
        m.goals.change("quiet") { $0.neverPause = ["Music", "Pretend"] }
        m.goals.preview(m.goals.goals[3])
        #expect(m.goals.plan?.conflicts.contains { $0.contains("Pretend has a CPU budget") } == true)
        m.goals.start(); await a.settle()
        #expect(a.helper.stored.enabled && a.helper.stored.cpuLevel == 60 && a.helper.stored.effectiveGPU == 60 && a.helper.stored.excludedApps == ["Mail", "Music"], "\(a.helper.log)")
        #expect(a.helper.gpu.hardware != .systemManaged)
        return (a, later)
    }

    /// Whichever way it ends: the helper holds the levels and the list from before, and the fans, the GPU
    /// memory and the app budget were never given up on the way.
    @Test(arguments: Exit.allCases, [false, true])
    func aGoalHandsBackOnlyWhatItChanged(exit: Exit, limitsOnBefore: Bool) async throws {
        let before = Levels(on: limitsOnBefore, cpu: 90, gpu: 80)
        let (a, later) = try await goalOn(before: before), m = a.model
        defer { later.deallocate() }
        let logged = a.helper.log.count
        var expected = before
        switch exit {
        case .time: later.pointee = 7201; m.goals.tick()
        case .stop: m.goals.stop()
        case .byHand: m.setCPU(40); expected = Levels(on: true, cpu: 40, gpu: limitsOnBefore ? 80 : 100)
        case .quit: m.goals.quitting()
        case .helperSilent, .helperRestarted:
            m.helperReachable = false; m.goals.tick()
            #expect(m.goals.ending == .helperLost && a.helper.log.count == logged, "nothing can be sent")
            if exit == .helperRestarted {
                // As Engine.start does: the limits, the fans and the GPU memory went back to macOS, by the helper's own rule.
                a.helper.stored.enabled = false; a.helper.stored.session = nil; a.helper.stored.clearHeldRequests(); a.helper.core.turnOff(reason: "restart")
                expected.on = false
            }
            await a.settle(); m.goals.tick()
        case .profile: m.profiles.choose(m.profiles.settings.profiles[1]); expected = Levels(on: true, cpu: 50, gpu: 40)
        }
        await a.wait(0.6); await a.settle()
        let s = a.helper.stored
        #expect(m.goals.run == nil && m.goals.lastEnd != nil)
        #expect(Levels(on: s.enabled, cpu: s.cpuLevel, gpu: s.gpuLevel) == expected && Levels(m.config) == expected, "\(a.helper.log)")
        #expect((a.helper.gpu.hardware == .systemManaged) == (!expected.on || expected.gpu == 100))
        #expect(s.excludedApps == ["Mail"] && m.config.excludedApps == ["Mail"])
        let held = exit != .helperRestarted
        #expect(s.fanRPM == (held ? 3000 : nil) && s.gpuMemoryMB == (held ? 40_960 : nil) && m.config.fanRPM == s.fanRPM && m.config.gpuMemoryMB == s.gpuMemoryMB, "\(a.helper.log)")
        #expect(a.helper.budgets.count == 1 && m.apps.budgetCount == 1)
        #expect(!a.helper.log.contains("releaseAll"), "\(a.helper.log)")
        m.profiles.leave(); m.restoreEverything(); await a.settle()
    }

    /// The person drags the one slider for both while a goal is on: it ends at the first step, and the drag goes on.
    @Test func aLinkedDragUnderAGoalMovesBothToItsEnd() async throws {
        let a = App(allowed: [.gpuPower]), m = a.model
        await a.settle()
        m.config.cpuLevel = 80; m.config.gpuLevel = 80; m.config.linked = true
        m.setEnabled(true); await a.settle()
        m.goals = GoalsModel(goals: Goal.examples, hands: m.goalHands(GoalStore(path: "/nowhere/goals.json")))
        m.goals.preview(m.goals.goals[3]); m.goals.start(); await a.settle()
        #expect(a.helper.stored.cpuLevel == 60 && a.helper.stored.linked)
        for v in [50, 40, 30] { m.setCPU(v); await a.wait(0.05) }
        await a.wait(0.6); await a.settle()
        let expected = Levels(on: true, cpu: 30, gpu: 30, linked: true)
        #expect(m.goals.run == nil && Levels(m.config) == expected && Levels(a.helper.stored) == expected, "\(a.helper.log)")
        m.restoreEverything(); await a.settle()
    }

    /// The helper answers its first heartbeat before its setting was read again. Nothing is handed back
    /// over the old picture, and everything is as soon as the new one is there.
    @Test func aGoalWaitsForTheRestartedHelpersSetting() async throws {
        let (a, later) = try await goalOn(before: Levels(on: true, cpu: 90, gpu: 80)), m = a.model
        defer { later.deallocate() }
        m.helperReachable = false; m.goals.tick()
        a.helper.stored.enabled = false; a.helper.stored.session = nil; a.helper.stored.clearHeldRequests(); a.helper.core.turnOff(reason: "restart")
        let logged = a.helper.log.count
        m.helperReachable = true; m.goals.tick()
        #expect(m.goals.ending == .helperLost && a.helper.log.count == logged)
        m.refreshStatus(); await a.wait(0.1)
        #expect(m.goals.run == nil, "without another tick")
        await a.wait(0.6); await a.settle()
        let expected = Levels(on: false, cpu: 90, gpu: 80)
        #expect(Levels(m.config) == expected && Levels(a.helper.stored) == expected && a.helper.stored.excludedApps == ["Mail"], "\(a.helper.log)")
        m.restoreEverything(); await a.settle()
    }

    // What else is pressed while a goal is on, and what is said about it beforehand.

    /// Goals whose Keep awake is a pretend one, over `before`.
    private func goalsApp(before: Levels = Levels(on: false, cpu: 100, gpu: 100)) async -> App {
        let a = App(allowed: [.gpuPower]), m = a.model
        await a.settle()
        m.config.cpuLevel = before.cpu; m.config.gpuLevel = before.gpu
        if before.on { m.setEnabled(true); await a.settle() }
        var hands = m.goalHands(GoalStore(path: "/nowhere/goals.json"))
        #expect(!hands.holdsMore(), "limits alone are not in the way")
        hands.stayAwake = { [unowned m] minutes in m.keepAwakeEnds = Date().addingTimeInterval(Double(minutes) * 60); return m.keepAwakeEnds }
        hands.endAwake = { [unowned m] in m.keepAwakeEnds = nil }
        m.goals = GoalsModel(goals: Goal.examples, hands: hands)
        return a
    }
    private func start(_ t: GoalTask, in a: App, _ edit: (inout Goal) -> Void = { _ in }) async {
        let g = a.model.goals
        g.change(t.rawValue, edit)
        g.preview(g.goals.first { $0.id == t.rawValue }!)
        g.start(); await a.settle()
        #expect(g.run != nil, "\(g.problem ?? "") \(g.plan?.problems ?? [])")
    }
    /// Battery saver is on by itself, and waits or not.
    private func saverOn(_ a: App) async {
        a.model.profiles.change { $0[1].window = nil; $0[1].onAC = a.model.sample.onAC }
        a.model.profiles.setAutomatic(true); await a.settle()
        #expect(a.model.profiles.current?.id == "battery")
    }
    private func notes(_ m: AppModel, since n: Int) -> [String] { m.history.events.dropFirst(n).map(\.text) }

    /// Keep awake for a long export does not contradict either of them.
    @Test(arguments: [false, true]) func aGoalThatOnlyKeepsTheMacAwakeGoesOn(optimize: Bool) async {
        let a = await goalsApp(), m = a.model
        await start(.videoExport, in: a)
        #expect(m.keepAwakeEnds != nil && !m.goals.setsLevels)
        if optimize { m.optimizeSettings.allowed = [.gpuCap]; m.startOptimize() } else { m.startOverclock(fullFans: false, moreGPUMemory: false) }
        await a.settle(); m.goals.tick()
        #expect(m.optimizeOn == optimize && m.overclockOn == !optimize)
        #expect(m.goals.run != nil && m.keepAwakeEnds != nil, "\(m.goals.lastEnd ?? "")")
        m.goals.stop(); await a.settle()
        #expect(m.keepAwakeEnds == nil && m.optimizeOn == optimize && m.overclockOn == !optimize)
        m.restoreEverything(); await a.settle()
    }
    @Test func aGoalWithLimitsEndsWithSustainedPerformanceAndSaysSoBefore() async {
        let a = await goalsApp(), m = a.model
        await start(.quiet, in: a) { $0.stayAwake = true }
        #expect(m.goalEndsWithTakeOver == "The goal “Quiet” ends too, and its Keep awake with it.")
        m.overclockAsking = true
        for (size, dark, name) in [(TextSize.standard, true, "dark"), (.standard, false, "light"), (.largest, false, "largest")] {
            #expect(render(OverclockRow().environmentObject(m).appAccessibility(size), width: 330 * min(size.scale, 1.6), name: "goal-sustained-\(name)", dark: dark).height > 200)
            #expect(render(Form { ProfilesPage(profiles: m.profiles) }.formStyle(.grouped).frame(height: 620).appAccessibility(size), width: 680 * min(size.scale, 1.4), name: "goal-profiles-\(name)", dark: dark).height > 200)
        }
        m.overclockAsking = false
        m.startOverclock(fullFans: false, moreGPUMemory: false); await a.settle()
        #expect(m.goals.run == nil && m.keepAwakeEnds == nil && m.overclockOn && m.goalEndsWithTakeOver == nil)
        m.restoreEverything(); await a.settle()
    }

    /// A profile that began to fit while the goal was on does not bring the limits back.
    @Test(arguments: [false, true]) func offUnderAGoalLasts(waiting: Bool) async {
        let a = await goalsApp(before: Levels(on: true, cpu: 90, gpu: 80)), m = a.model
        if waiting { await saverOn(a) } else { m.profiles.setAutomatic(true) }
        await start(.quiet, in: a)
        if !waiting { m.profiles.change { $0[1].window = nil; $0[1].onAC = m.sample.onAC } }
        m.setEnabled(false); await a.settle()
        for _ in 0..<2 { m.goals.tick(); m.profiles.tick(); await a.settle() }
        #expect(m.goals.run == nil && !m.config.enabled && !a.helper.stored.enabled && m.profiles.current == nil, "\(a.helper.log)")
        m.profiles.setAutomatic(false); m.restoreEverything(); await a.settle()
    }
    @Test func aSliderMovedUnderAGoalLasts() async {
        let a = await goalsApp(before: Levels(on: true, cpu: 90, gpu: 80)), m = a.model
        m.profiles.setAutomatic(true)
        await start(.quiet, in: a)
        m.profiles.change { $0[1].window = nil; $0[1].onAC = m.sample.onAC }
        m.setCPU(30); await a.settle()
        for _ in 0..<2 { m.goals.tick(); m.profiles.tick(); await a.settle() }
        #expect(m.config.cpuLevel == 30 && a.helper.stored.cpuLevel == 30 && m.profiles.current == nil)
        m.profiles.setAutomatic(false); m.restoreEverything(); await a.settle()
    }

    /// Automatic profiles off, or a pause: only the profile that waits is dropped.
    @Test(arguments: [false, true], [GoalTask.videoExport, .quiet])
    func theGoalGoesOnWithoutTheProfileBeneath(pause: Bool, task: GoalTask) async {
        let own = Levels(on: true, cpu: 90, gpu: 80), a = await goalsApp(before: own), m = a.model
        await saverOn(a)
        // The export only keeps the Mac awake: the profile's own limits stay in force under it.
        await start(task, in: a) { $0.stayAwake = true; if task == .videoExport { $0.must = []; $0.prefers = [] } }
        if pause { m.profiles.pause(minutes: 60) } else { m.profiles.setAutomatic(false) }
        await a.settle(); m.goals.tick(); m.profiles.tick()
        #expect(m.goals.run != nil && m.keepAwakeEnds != nil && m.profiles.current == nil, "\(m.goals.lastEnd ?? "")")
        let during = task == .quiet ? m.goals.run!.left : own
        #expect(Levels(m.config) == during && Levels(a.helper.stored) == during)
        if task == .quiet { #expect(m.goals.changes.contains { $0.what == "CPU limit" && $0.from == "90 %" }, "\(m.goals.changes.map(\.words))") }
        m.goals.stop(); await a.settle()
        #expect(Levels(m.config) == own && Levels(a.helper.stored) == own && m.keepAwakeEnds == nil, "\(a.helper.log)")
        m.profiles.setAutomatic(false); m.restoreEverything(); await a.settle()
    }

    /// The preview names the goal, and each way to stop does what it said.
    @Test(arguments: [StopAction.goal, .limits, .everything], [Levels(on: false, cpu: 100, gpu: 100), Levels(on: true, cpu: 90, gpu: 80)])
    func thePreviewKnowsTheGoal(action: StopAction, before: Levels) async {
        let a = await goalsApp(before: before), m = a.model
        await start(.quiet, in: a) { $0.stayAwake = true; $0.neverPause = ["Music"] }
        #expect(m.stopChoices == [.goal, .limits, .everything])
        let p = m.stopPreview(action), back = p.givesBack.map(\.id)
        #expect(back.first == "goal" && back.contains("keep.awake") && back.contains("never.pause"), "\(p.text)")
        #expect(p.givesBack[0].title == "Goal “Quiet”" && !p.notes.contains { $0.hasPrefix("No goal") })
        #expect(p.stays.contains { $0.id == "own" } == (action == .goal && before.on), "\(p.text)")
        #expect(StopPreview.switchLine(m.recoveryFacts) == "Turn off to hand control back to macOS")
        let n = m.history.events.count
        m.perform(stop: action); await a.settle()
        #expect(m.goals.run == nil && m.keepAwakeEnds == nil && m.config.excludedApps.isEmpty)
        #expect(m.config.enabled == (action == .goal && before.on))
        #expect(!notes(m, since: n).contains { $0.contains("Still active") }, "\(notes(m, since: n))")
        m.restoreEverything(); await a.settle()
    }
    @Test func thePreviewOfAGoalOverAProfileGoesBackToTheProfile() async {
        let a = await goalsApp(before: Levels(on: true, cpu: 90, gpu: 80)), m = a.model
        m.profiles.choose(m.profiles.settings.profiles[1]); await a.settle()
        await start(.quiet, in: a) { $0.must = [GoalRule(.cpu, .atLeast, 70)] }
        let p = m.stopPreview(.goal)
        #expect(p.stays.first { $0.id == "own" }?.title == "Limit performance, at the levels of Profile “Battery saver”", "\(p.text)")
        #expect(m.stopPreview(.limits).givesBack.contains { $0.id == "beneath" })
        for (size, dark, name) in [(TextSize.standard, true, "dark"), (.standard, false, "light"), (.largest, false, "largest")] { for way in [StopAction.goal, .limits] {
            #expect(render(StopPreviewCard(choices: m.stopChoices, chosen: way, preview: m.stopPreview(way), close: {}).appAccessibility(size), width: 330 * min(size.scale, 1.6), name: "goal-stop-\(way)-\(name)", dark: dark).height > 150)
        } }
        m.perform(stop: .goal); await a.settle()
        #expect(m.profiles.current?.id == "battery" && Levels(m.config).cpu == 50)
        m.restoreEverything(); await a.settle()
    }
    /// It changes no limits, so the switch does not end it.
    @Test func aGoalWithoutLimitsStaysThroughOff() async {
        let a = await goalsApp(before: Levels(on: true, cpu: 90, gpu: 80)), m = a.model
        await start(.localAI, in: a) { $0.must = []; $0.prefers = []; $0.stayAwake = true }
        #expect(m.stopChoices.first == .goal && m.stopPreview(.goal).stays.contains { $0.id == "gpu.cap" })
        #expect(StopPreview.switchLine(m.recoveryFacts).hasSuffix("Stays: Goal “Local AI”, Keep awake"))
        m.perform(stop: .limits); await a.settle(); m.goals.tick()
        #expect(m.goals.run != nil && m.keepAwakeEnds != nil && !m.config.enabled)
        #expect(StopPreview.switchLine(m.recoveryFacts) == "Limits are off. Still on: Goal “Local AI”, Keep awake")
        m.perform(stop: .goal); await a.settle()
        #expect(m.goals.run == nil && m.keepAwakeEnds == nil)
    }

    @Test func theHistorySaysWhoSwitchedTheLimitsOn() async {
        let a = await goalsApp(), m = a.model
        var n = m.history.events.count
        await start(.quiet, in: a)
        #expect(notes(m, since: n).count == 1 && notes(m, since: n)[0].hasPrefix("Goal “Quiet” started, until ") && notes(m, since: n)[0].hasSuffix("(CPU 60 %, GPU 60 %)."), "\(notes(m, since: n))")
        m.goals.stop(); await a.settle(); n = m.history.events.count
        m.profiles.choose(m.profiles.settings.profiles[1]); await a.settle()
        #expect(notes(m, since: n) == ["Profile “Battery saver” switched limits on (CPU 50 %, GPU 40 %)."])
        m.profiles.leave(); await a.settle(); n = m.history.events.count
        m.setCPU(70); m.setEnabled(true); await a.settle()
        #expect(notes(m, since: n) == ["Manual limits turned on (CPU 70 %, GPU 100 %)."])
        m.restoreEverything(); await a.settle()
    }

    @Test func restoreEverythingEndsAGoalWithEverythingElse() async throws {
        let (a, later) = try await goalOn(before: Levels(on: true, cpu: 90, gpu: 80)), m = a.model
        defer { later.deallocate() }
        var told: RestoreResult?
        m.restoreEverything { told = $0 }
        await a.wait(0.6); await a.settle()
        #expect(told == .restored && m.goals.run == nil && !a.helper.stored.enabled && a.helper.gpu.hardware == .systemManaged)
        #expect(m.config.cpuLevel == 90 && m.config.gpuLevel == 80 && m.config.excludedApps == ["Mail"] && a.helper.stored.fanRPM == nil)
    }

    /// The helper holds the figure of the plan's level, whatever the battery's budget comes to.
    @Test func aBatteryDeadlineNeverSendsItsWatts() async {
        var sent: Set<String> = []
        for wh in [12.0, 70] {
            let a = App(allowed: [.gpuPower]), m = a.model
            await a.settle()
            var b = BatteryReading.notYet
            b.takenAt = Date(); b.facts.hasBattery = true; b.facts.chargePercent = 80; b.onAC = false; b.remainingWh = wh
            m.battery = b
            m.goals = GoalsModel(goals: Goal.examples, hands: m.goalHands(GoalStore(path: "/nowhere/goals.json")))
            m.goals.preview(m.goals.goals[5])
            #expect(m.goals.plan?.deadline?.budgetWatts != nil, "\(m.goals.plan?.deadline?.lines ?? [])")
            m.goals.start(); await a.settle()
            #expect(a.helper.stored.effectiveGPU == 60 && a.helper.gpu.writes.count == 1)
            sent.insert("\(a.helper.gpu.hardware)")
            m.restoreEverything(); await a.settle()
        }
        #expect(sent.count == 1)
    }
}
