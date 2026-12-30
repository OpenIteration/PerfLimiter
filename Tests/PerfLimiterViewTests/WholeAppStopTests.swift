// Every way to stop, pressed on the real AppModel over a pretend helper with the real coordinator:
// what the preview said before must be what happened. And the faults: silence, refusals, a helper
// that starts again. Runs with the other WholeApp tests (see there for the environment it needs).
import Testing
import Foundation
@testable import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private final class StopHelper: HelperClient {
    let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged, title: "GPU power cap")
    let ac = FakeAdapter("power.mode", scope: "ac", hardware: .number(0), title: "Energy mode (adapter)")
    let fans = [FakeAdapter("fan.speed", scope: "0", hardware: .systemManaged, title: "Fan 1"), FakeAdapter("fan.speed", scope: "1", hardware: .systemManaged, title: "Fan 2")]
    let memory = FakeAdapter("gpu.memory", hardware: .number(0), title: "GPU memory")
    let store = MemoryJournalStore()
    lazy var core = make()
    var stored = LimitConfig(), token: SessionToken?, log: [String] = [], budgets = 0, ended: EndReason?, event = ""
    /// Nothing is answered: the message is lost, as with a connection that broke.
    var silent = false
    private var all: [FakeAdapter] { [gpu, ac, memory] + fans }
    private func make() -> ControlCoordinator { ControlCoordinator(adapters: all, store: store, clock: VirtualClock()) }
    override init() { super.init(); core.start() }

    /// It crashed and launchd started it again: old changes are undone, nothing is resumed.
    func relaunch() {
        core = make(); core.start(); token = nil; budgets = 0
        if stored.enabled { ended = .notResumed }
        stored.enabled = false; stored.session = nil; stored.clearHeldRequests()
    }
    /// Stopped normally and started again, as an update does it, with "Resume limits after a normal restart" on.
    func relaunchAndResume() {
        core = make(); core.start(adopt: true); budgets = 0
        token = core.beginSession(automatic: true); resumed = token?.generation
        stored.session = token?.generation
        // Fans and GPU memory never start by themselves: the new helper gives them back.
        stored.clearHeldRequests()
        for a in [memory] + fans { core.releaseField(a.descriptor.key) }
    }
    private var resumed: UInt64?
    func expire() {
        core.turnOff(reason: "authorization expired"); token = nil; ended = .expired; event = "No PerfLimiter client checked in — limits removed and settings restored."
        stored.enabled = false; stored.session = nil; stored.clearHeldRequests()
    }
    private func answer(_ done: @escaping (HelperStatus?) -> Void) {
        var s = HelperStatus()
        s.config = stored; s.applied = stored.enabled && core.mode == .managing
        s.fields = core.status().map { f in var f = f; if f.lastCheck != nil { f.lastCheck = Date() }; return f }      // the pretend clock stands still
        s.gpuCapW = gpu.hardware.number.map { $0 / 1000 }; s.lowPowerMode = ac.hardware == .number(1)
        s.fansAlone = true; s.perFanSpeeds = true; s.overclockAvailable = true; s.highPowerSupported = true
        s.gpuMemoryRange = GPUMemoryRange(totalMB: 49_152, defaultMB: 36_864); s.gpuMemoryLimitMB = Int(memory.hardware.number ?? 0)
        s.resumed = resumed != nil && resumed == token?.generation ? true : nil
        s.appBudgetCount = budgets; s.lastEvent = event; s.highPowerMode = ac.hardware == .number(2); s.endedBecause = ended?.rawValue ?? HelperStatus.nothingEnded; s.endedAt = ended.map { _ in Date() }
        DispatchQueue.main.async { done(s) }
    }
    private func lost(_ done: @escaping (HelperStatus?) -> Void) -> Bool {
        if silent { DispatchQueue.main.async { done(nil) } }
        return silent
    }
    override func status(_ done: @escaping (HelperStatus?) -> Void) { if lost(done) { return }; _ = core.observe(); answer(done) }
    override func heartbeat(_ done: @escaping (Bool) -> Void) { done(!silent) }
    override func beginSession(minutes: Int, _ done: @escaping (UInt64) -> Void) {
        if silent { DispatchQueue.main.async { done(0) }; return }
        token = core.beginSession(); ended = nil
        let g = token?.generation ?? 0
        DispatchQueue.main.async { done(g) }
    }
    override func releaseAll(_ done: @escaping (HelperStatus?) -> Void) {
        if lost(done) { return }
        log.append("releaseAll"); budgets = 0; ended = nil
        stored.enabled = false; stored.session = nil; stored.clearHeldRequests()
        core.turnOff(reason: "test"); token = nil
        answer(done)
    }
    override func retryRestore(_ done: @escaping (HelperStatus?) -> Void) { if lost(done) { return }; core.retryPending(); answer(done) }
    override func giveUpRestore(_ key: FieldKey, _ done: @escaping (HelperStatus?) -> Void) { if lost(done) { return }; core.giveUp(key); answer(done) }
    override func apply(_ c: LimitConfig, _ done: @escaping (HelperStatus?) -> Void) {
        if lost(done) { return }
        log.append("apply \(c.enabled)")
        guard c.wantsManaging else {
            let was = core.mode == .managing
            stored = c; stored.session = nil
            if was { core.turnOff(reason: "requested", keepingChoices: c.automatic == true); token = nil }
            answer(done); return
        }
        guard let t = token, core.isCurrent(t), c.session == t.generation else { answer(done); return }
        stored = c
        if c.automatic != true { for a in all { core.resume(a.descriptor.key) } } else { _ = core.observe() }
        func set(_ a: FakeAdapter, _ v: ControlValue?) { if let v { _ = core.apply(a.descriptor.key, v, token: t) } else { core.releaseField(a.descriptor.key) } }
        let on = c.enabled && !c.wantsOverclock
        set(gpu, on && c.effectiveGPU < 100 ? .number((c.gpuReferenceWatts * Double(c.effectiveGPU) * 10).rounded()) : nil)
        set(ac, c.wantsOverclock ? .number(2) : on && c.cpuRule(level: c.effectiveCPU).asksForLowPowerMode ? .number(1) : nil)
        set(memory, c.gpuMemoryMB.map { .number(Double($0)) })
        let speeds = c.fanSpeeds(count: 2)
        for (i, f) in fans.enumerated() { set(f, speeds.map { .number(Double($0[i])) }) }
        answer(done)
    }
    override func applyAndWait(_ c: LimitConfig) { apply(c) { _ in } }

    /// What is really different from macOS's own, named like the rows of the preview.
    var held: Set<String> {
        var out: Set<String> = []
        if gpu.hardware != .systemManaged { out.insert("gpu.cap") }
        if stored.wantsOverclock { out.insert("sustained") } else if ac.hardware != .number(0) { out.insert("power.mode") }
        if fans.contains(where: { $0.hardware != .systemManaged }) { out.insert("fans") }
        if memory.hardware != .number(0) { out.insert("gpu.memory") }
        if stored.enabled, !stored.wantsOverclock, core.mode == .managing, stored.cpuRule(level: stored.effectiveCPU).pausesApps { out.insert("cpu.budget") }
        if budgets > 0 { out.insert("apps") }
        return out
    }
}

private let everyKind: Set<String> = ["gpu.cap", "power.mode", "cpu.budget", "sustained", "fans", "gpu.memory", "apps"]
private func kinds(_ rows: [StopPreview.Row]) -> Set<String> { Set(rows.map(\.id)).intersection(everyKind) }

extension WholeApp {
    @MainActor @Suite(.serialized) struct Stops {
        enum Mode: CaseIterable { case off, limits, sustained }
        private func app() async -> (StopHelper, AppModel) {
            SliderMemory().defaults.removeObject(forKey: SliderMemory.key)
            let h = StopHelper(), m = AppModel(helper: h).onPretendMac()
            m.stopMonitoring()
            m.helperInstalled = true; m.helperReachable = true
            m.config = LimitConfig()
            m.consent = ExperimentalConsent(saved: [ExperimentalControl.gpuPower, .fans, .gpuMemory].map(\.rawValue))
            m.fans = FanDriver(bus: FakeFanBus()).all
            await settle(m)
            return (h, m)
        }
        private func wait(_ s: Double = 0.45) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        private func settle(_ m: AppModel) async { await wait(); m.refreshStatus(); await wait(0.05) }
        private func limitsOn(_ m: AppModel) async { m.setCPU(40); m.setGPU(50); m.setEnabled(true); await settle(m) }

        /// Every mixture of what can be on, and each way to stop: the preview is the result.
        @Test(arguments: Mode.allCases, [StopAction.limits, .everything, .commandLine])
        func thePreviewIsWhatHappens(mode: Mode, action: StopAction) async {
            // Side by side, each with its own app and helper: one after the other takes three minutes.
            await withTaskGroup(of: Void.self) { group in
                for mix in 0..<8 { group.addTask { await self.press(mode, action, mix) } }
            }
        }
        private func press(_ mode: Mode, _ action: StopAction, _ mix: Int) async {
            let (h, m) = await app()
            if mix & 1 != 0 { m.setFanRPM(3000) }
            if mix & 2 != 0 { m.setGPUMemory(40_960) }
            await wait()
            if mode == .limits { await limitsOn(m) }
            if mode == .sustained { m.startOverclock(fullFans: false, moreGPUMemory: false) }
            if mix & 4 != 0 { h.budgets = 2 }
            await settle(m)
            let preview = m.stopPreview(action), what = "\(mode) \(action) \(mix): \(preview.text)"
            #expect(kinds(preview.givesBack).union(kinds(preview.stays)) == h.held, "before, \(what)")
            #expect(kinds(preview.givesBack).isDisjoint(with: kinds(preview.stays)))
            if action == .commandLine { h.releaseAll { _ in } } else { m.perform(stop: action) }
            await settle(m)
            #expect(h.held == kinds(preview.stays), "after, \(what), \(h.log)")
            #expect(!m.config.enabled && m.pendingNotice == nil)
            m.restoreEverything(); await wait(0.05)
        }

        @Test(arguments: [false, true]) func leavingAProfileIsWhatThePreviewSaid(ownLimits: Bool) async throws {
            let (h, m) = await app()
            m.setFanRPM(3000); await wait()
            if ownLimits { m.setCPU(80); m.setEnabled(true); await settle(m) }
            let p = try #require(m.profiles.settings.profiles.first { $0.id == "battery" })
            m.profiles.choose(p); await settle(m)
            #expect(m.stopChoices.first == .goal && h.gpu.hardware != .systemManaged)
            let preview = m.stopPreview(.goal)
            #expect(preview.stays.contains { $0.id == "own" } == ownLimits && preview.stays.contains { $0.id == "fans" })
            #expect(kinds(preview.givesBack).union(kinds(preview.stays)) == h.held, "\(preview.text)")
            m.perform(stop: .goal); await settle(m)
            #expect(h.held == kinds(preview.stays), "\(preview.text)")
            #expect(m.config.enabled == ownLimits && h.gpu.hardware == .systemManaged && h.held.contains("fans"))
            #expect(!ownLimits || m.config.cpuLevel == 80)
            #expect(m.goalInForce == nil)
            m.restoreEverything(); await wait()
        }

        @Test func aSliderMovedSinceMeansTheProfileIsNoLongerWhatRuns() async throws {
            let (_, m) = await app()
            m.profiles.choose(try #require(m.profiles.settings.profiles.first)); await settle(m)
            #expect(m.goalInForce != nil)
            m.setCPU(30)
            #expect(m.goalInForce == nil && m.stopChoices == [.limits, .everything])
            m.restoreEverything(); await wait()
        }

        @Test func restoreEverythingEndsKeepAwakeAndTheSwitchDoesNot() async {
            let (_, m) = await app()
            await limitsOn(m)
            m.keepAwakeEnds = Date().addingTimeInterval(600)
            #expect(m.stopPreview(.limits).stillHeld == ["Keep awake"])
            m.perform(stop: .limits); await settle(m)
            #expect(m.keepAwakeEnds != nil)
            #expect(m.stopPreview(.everything).givesBack.map(\.id) == ["keep.awake"])
            m.perform(stop: .everything); await settle(m)
            #expect(m.keepAwakeEnds == nil)
        }

        /// Looking changes nothing, and does not have to be closed first.
        @Test func thePreviewNeverHoldsTheSwitchUp() async {
            let (h, m) = await app()
            await limitsOn(m)
            let before = h.log
            m.stops.shown = .everything
            _ = StopAction.allCases.map(m.stopPreview)
            await wait(0.1)
            #expect(h.log == before)
            m.switchLimits(false)
            #expect(!m.config.enabled && h.gpu.hardware == .systemManaged)          // at once
        }

        // MARK: faults

        /// Off is pressed while the helper does not answer. When it answers again it still holds the
        /// limits; it is told again, and the switch does not jump back to on.
        @Test(arguments: [false, true]) func offDuringSilenceIsNotForgotten(everything: Bool) async {
            let (h, m) = await app()
            await limitsOn(m)
            h.silent = true
            if !everything { m.helperReachable = false }
            if everything { m.restoreEverything() } else { m.setEnabled(false) }
            await wait()
            #expect(!m.config.enabled && !m.applying && h.held.contains("gpu.cap"))
            if everything { #expect(m.restoreNote == RestoreResult.helperSilent.line) }
            h.silent = false
            await settle(m); await settle(m)
            #expect(!m.config.enabled && h.held.isEmpty && !h.stored.enabled, "\(h.log)")
            if everything { #expect(m.restoreNote == RestoreResult.restored.line) }
        }
        /// Pressed while the helper is being replaced: the new one takes the limits up under a new number.
        /// A GPU memory size or a fan speed held beside the limits has gone back with the old helper.
        @Test(arguments: [false, true], ["nothing", "memory", "fans"]) func offDuringAnUpdateOfTheHelperIsNotForgotten(everything: Bool, beside: String) async {
            let (h, m) = await app()
            if beside == "memory" { m.setGPUMemory(40_960) }
            if beside == "fans" { m.setFanRPM(3000) }
            await wait(0.6); await m.hasSent(answered: false)
            await limitsOn(m)
            #expect(m.heldAlone == (beside != "nothing"))
            h.silent = true
            if everything { m.restoreEverything() } else { m.setEnabled(false) }
            await wait(0.1)
            h.relaunchAndResume(); h.silent = false
            #expect(h.held.contains("gpu.cap") && h.stored.enabled)
            await settle(m); await settle(m)
            #expect(!m.config.enabled && h.held.isEmpty && !h.stored.enabled, "\(h.log)")
            #expect(!m.heldAlone && !m.applying && m.config.session == nil)
        }
        /// Limits somebody has switched on since are a newer choice.
        @Test func anOlderOffDoesNotEndLimitsSwitchedOnElsewhere() async {
            let (h, m) = await app()
            await limitsOn(m)
            h.silent = true; m.setEnabled(false); await wait(0.1)
            h.relaunchAndResume(); h.silent = false
            var c = h.stored; h.beginSession(minutes: 2) { _ in }; c.session = h.token?.generation; h.apply(c) { _ in }
            await settle(m); await settle(m)
            #expect(m.config.enabled && h.held.contains("gpu.cap"), "\(h.log)")
            m.restoreEverything(); await wait()
        }
        /// It would end by putting the settings from before it back, over the newer choice.
        @Test(arguments: 0..<5) func aNewChoiceEndsACalibration(which: Int) async {
            let (_, m) = await app()
            m.calibrating = true
            m.setCPU(m.config.cpuLevel); m.setLinked(m.config.linked); #expect(m.calibrating, "only reported again")
            switch which {
            case 0: m.setEnabled(true)
            case 1: m.setCPU(40)
            case 2: m.setGPU(40)
            case 3: m.setLinked(!m.config.linked)
            default: m.update { $0.gpuFloorWatts = 3 }
            }
            #expect(!m.calibrating)
            await settle(m)
            #expect(which != 0 || m.config.enabled)
            m.restoreEverything(); await wait()
        }
        /// The other controls send the whole request too, so the same holds for them.
        @Test(arguments: ["fans", "memory", "sustained on", "sustained off", "optimize"]) func anyOtherControlEndsACalibrationToo(which: String) async {
            let (h, m) = await app()
            if which == "sustained off" { m.startOverclock(fullFans: false, moreGPUMemory: false) } else { await limitsOn(m) }
            await settle(m)
            m.calibrating = true; h.apply(m.config.calibrationProbe()) { _ in }
            m.setFanRPM(nil); m.setGPUMemory(nil); #expect(m.calibrating, "only reported again")
            switch which {
            case "fans": m.setFanRPM(3000)
            case "memory": m.setGPUMemory(40_960)
            case "sustained on": m.startOverclock(fullFans: false, moreGPUMemory: false)
            case "sustained off": m.stopOverclock()
            default: m.optimizeSettings.allowed = [.gpuCap]; m.startOptimize()
            }
            #expect(!m.calibrating)
            await settle(m); await settle(m)
            switch which {
            case "fans": #expect(h.held.isSuperset(of: ["fans", "gpu.cap"]) && m.config.gpuLevel == 50)
            case "memory": #expect(h.held.isSuperset(of: ["gpu.memory", "gpu.cap"]) && m.config.gpuLevel == 50)
            case "sustained on": #expect(m.overclockOn && h.held == ["sustained"])
            case "sustained off": #expect(!m.overclockOn && h.held.isEmpty)
            default: #expect(m.optimizeOn)
            }
            m.restoreEverything(); await wait()
        }
        /// Then nothing may be removed, so it must not be told as silence alone.
        @Test func aDisplayThatIsNotBackIsToldAlsoWhenTheHelperIsSilent() async {
            let (h, m) = await app()
            await limitsOn(m)
            m.userFields = [FieldStatus(key: FieldKey("display.brightness"), title: "Display brightness", unit: "", capability: .experimental, method: "", original: nil, requested: nil, applied: nil, state: .restorePending, note: "", lastCheck: nil)]
            h.silent = true
            var told: RestoreResult?
            m.restoreEverything { told = $0 }; await wait(0.1)
            #expect(told == .pending(["Display brightness"]) && m.stops.owed != nil)
            m.userFields = []; h.silent = false; await settle(m); await settle(m)
            #expect(h.held.isEmpty)
        }
        /// A value the person changed themselves is not put back, so that is not claimed.
        @Test func retryClaimsOnlyThatNothingWaits() async {
            let (_, m) = await app()
            m.retryRestore(); await wait(0.1)
            #expect(m.restoreNote == "Nothing is waiting to be given back any more. A setting you changed yourself stays as you set it.")
        }
        @Test func removingTheHelperEndsWhatTheAppHolds() async {
            let (_, m) = await app()
            m.setCPU(70); m.setGPU(60); await wait(0.1)
            m.optimizeSettings.allowed = [.gpuCap]; m.startOptimize(); await settle(m)
            m.uninstallEnded(ok: false, output: "error -128", installed: true)
            #expect(m.config.enabled && m.optimizeOn, "cancelled: it still holds")
            m.uninstallEnded(ok: true, output: "", installed: false)
            #expect(!m.config.enabled && m.config.session == nil && !m.optimizeOn && m.config.cpuLevel == 70 && m.config.gpuLevel == 60)
        }
        /// The same from Command K. With fans and GPU memory held its row says that they go back too; without, the Off
        /// arrives and only the answer is lost. What is said about the missing answer goes when the helper confirms the Off.
        @Test(arguments: [false, true]) func limitsOffFromThePaletteDuringSilence(held: Bool) async throws {
            let (h, m) = await app()
            let own: Set<String> = held ? ["fans", "gpu.memory"] : []
            if held { m.setFanRPM(3000); m.setGPUMemory(40_960); await wait() }
            await limitsOn(m)
            #expect(m.paletteItems.contains(PaletteItems.limitsOff) && h.held.isSuperset(of: own))
            h.silent = true; m.helperReachable = false
            let row = try #require(m.paletteItems.first { $0.id == "action.limitsOff" })
            #expect(row.place == PaletteItems.limitsOffUnanswered.place && row.place != PaletteItems.limitsOff.place)
            #expect(Set(m.stopPreview(.limits).givesBack.map(\.id)).isSuperset(of: own))
            m.run(row); await wait()
            #expect(!m.config.enabled && m.restoreNote == OffWords.answer(stillOn: nil))
            h.silent = false
            if !held { h.releaseAll { _ in } }                        // it did arrive
            await settle(m); await settle(m)
            #expect(h.held.isEmpty && !m.config.wantsFixedFans && m.config.gpuMemoryMB == nil, "\(h.log)")
            #expect(m.restoreNote == nil && m.stops.owed == nil)
        }
        @Test func onAfterAnUnansweredOffStays() async {
            let (h, m) = await app()
            await limitsOn(m)
            h.silent = true; m.setEnabled(false); await wait()
            h.silent = false; m.setEnabled(true); await settle(m); await settle(m)
            #expect(m.config.enabled && h.held.contains("gpu.cap"))
            m.restoreEverything(); await wait()
        }
        /// Permission denied on the way back: it stays above everything else until a reading confirms it.
        @Test func aRestoreThatFailsIsShownUntilItIsBack() async {
            let (h, m) = await app()
            await limitsOn(m)
            h.gpu.failRelease = true
            m.restoreEverything(); await settle(m)
            #expect(m.pendingNotice?.items.map(\.title) == ["GPU power cap"] && m.pendingNotice?.canRetry == true)
            #expect(m.restoreNote?.hasPrefix("Not everything is restored yet") == true && m.shownRestoreNote == nil)
            #expect(m.stopPreview(.everything).stays.map(\.id) == ["pending.gpu.cap"])
            #expect(StopPreview.switchLine(m.recoveryFacts) == "Limits are off. Something is not given back yet")
            await wait(0.1)
            #expect(m.menuBar.content.symbol == "exclamationmark.triangle.fill" && m.menuBar.content.described.contains("Not given back yet"))
            m.retryRestore()
            #expect(m.stops.retrying)
            await wait()
            #expect(m.pendingNotice != nil && !m.stops.retrying && m.stops.retryNote?.hasPrefix("Tried again at") == true)
            h.silent = true; m.retryRestore(); await wait(0.1); h.silent = false
            #expect(m.stops.retryNote?.hasPrefix("The helper did not answer") == true)
            h.gpu.failRelease = false
            _ = h.core.retryPending()                                  // the helper finishes by itself
            m.restoreNote = RestoreResult.pending(["GPU power cap"]).line
            await settle(m)
            #expect(m.pendingNotice == nil && m.restoreNote == RestoreResult.restored.line && m.stops.retryNote == nil)
        }
        @Test func leaveItAsItIsClosesTheCard() async {
            let (h, m) = await app()
            await limitsOn(m)
            h.gpu.failRelease = true
            m.setEnabled(false); await settle(m)
            m.giveUpRestore(FieldKey("gpu.cap")); await settle(m)
            #expect(m.pendingNotice == nil && h.core.ownedCount == 0)
        }
        /// One control is refused, the other one works: only what was read back counts.
        @Test func aLimitThatIsRefusedIsOnlyAskedFor() async {
            let (h, m) = await app()
            h.gpu.failApply = true
            await limitsOn(m)
            let r = Recovery.plan(m.recoveryFacts)
            #expect(r.items.first { $0.title == "GPU power cap" }?.stage == .requested)
            #expect(r.items.first { $0.id == "power.mode[ac]" }?.stage == .verified)
            #expect(!m.stopPreview(.limits).givesBack.contains { $0.id == "gpu.cap" })
            m.setEnabled(false); await settle(m)
            #expect(h.held.isEmpty)
        }
        @Test func aHelperThatStartsAgainSaysWhyTheLimitsAreOff() async {
            let (h, m) = await app()
            await limitsOn(m)
            m.helper.onDisconnect?()
            #expect(m.stateUnknown && Recovery.plan(m.recoveryFacts).items.allSatisfy { $0.stage == .unknown })
            h.relaunch(); await settle(m)
            #expect(!m.config.enabled && h.held.isEmpty && m.helperReachable)
            #expect(Recovery.plan(m.recoveryFacts).items.map(\.stage) == [.expired])
            m.setEnabled(true); await settle(m)
            #expect(!Recovery.plan(m.recoveryFacts).items.contains { $0.stage == .expired })
            m.restoreEverything(); await wait()
        }
        /// After a long sleep nobody had checked in: the authorization is over.
        @Test func anExpiredAuthorizationIsSaid() async {
            let (h, m) = await app()
            await limitsOn(m)
            h.expire(); await settle(m)
            #expect(!m.config.enabled && Recovery.plan(m.recoveryFacts).items.first?.detail.contains("authorization ran out") == true)
        }
        @Test func aChangeFromOutsideStaysThroughEveryStop() async {
            let (h, m) = await app()
            await limitsOn(m)
            h.gpu.hardware = .number(20_000); await settle(m)
            #expect(Recovery.plan(m.recoveryFacts).items.contains { $0.id == "gpu.cap" && $0.stage == .changedOutside })
            #expect(m.stopPreview(.everything).stays.map(\.id) == ["yours.gpu.cap"])
            m.restoreEverything(); await settle(m)
            #expect(h.gpu.hardware == .number(20_000) && h.ac.hardware == .number(0))
        }
        /// Off while the limits are still being switched on.
        @Test func offDuringTheStartLeavesNothing() async {
            let (h, m) = await app()
            m.setCPU(40); m.setGPU(50); m.setEnabled(true)
            m.setEnabled(false)
            await settle(m)
            #expect(h.held.isEmpty && !m.config.enabled && !m.applying)
            var raced = false
            h.gpu.duringApply = { raced = true; DispatchQueue.main.async { m.setEnabled(false) } }
            m.setEnabled(true); await settle(m); await settle(m)
            #expect(raced && h.held.isEmpty && !m.config.enabled)
        }
        /// It used to answer "a measurement is running", and the calibration then put the limits back on.
        @Test(arguments: [false, true]) func aCalibrationDoesNotHoldStopUp(everything: Bool) async {
            let (h, m) = await app()
            await limitsOn(m)
            m.calibrating = true
            #expect(m.stopPreview(.everything).notes.contains { $0.contains("stops first") })
            if everything { m.restoreEverything() } else { m.setEnabled(false) }
            #expect(!m.calibrating)
            await settle(m)
            #expect(h.held.isEmpty && !m.config.enabled)
        }
        @Test func aCheckOfThisMacDoesNotHoldRestoreUp() async {
            let (h, m) = await app()
            await limitsOn(m)
            m.checking = true
            var told: RestoreResult?
            m.restoreEverything { told = $0 }
            await wait(); m.checking = false
            #expect(told == .restored && h.held.isEmpty)
        }
        /// The answer to a fan change is lost: nobody pressed Off, so Sustained performance goes on.
        @Test func aLostAnswerThatWasNoOffSwitchesNothingOff() async {
            let (h, m) = await app()
            m.startOverclock(fullFans: false, moreGPUMemory: false); await settle(m)
            m.setFanRPM(3000); await wait(0.6); await m.hasSent(answered: false)
            h.silent = true; m.setFanRPM(nil); await wait(0.6); await m.hasSent(answered: false)
            h.silent = false; await settle(m); await settle(m)
            #expect(m.overclockOn && h.held.contains("sustained") && !h.log.contains("releaseAll"), "\(h.log)")
            m.restoreEverything(); await wait()
        }
        /// Off for Sustained performance, for custom fans alone and for limits beside custom fans, each lost once.
        @Test func everyOffThatWasLostIsSentAgain() async {
            let (h, m) = await app()
            m.startOverclock(fullFans: false, moreGPUMemory: false); await settle(m)
            h.silent = true; m.stopOverclock(); await wait(0.1)
            h.silent = false; await settle(m); await settle(m)
            #expect(!m.overclockOn && h.held.isEmpty, "\(h.log)")
            m.setFanRPM(3000); await wait(0.6); await m.hasSent(answered: false); m.startOverclock(fullFans: false, moreGPUMemory: false); await settle(m)
            h.silent = true; m.stopOverclock(); await wait(0.1)
            h.silent = false; await settle(m); await settle(m)
            #expect(!m.overclockOn && h.held == ["fans"], "\(h.log)")
            await limitsOn(m)
            h.silent = true; m.setEnabled(false); await wait(0.1)
            h.silent = false; await settle(m); await settle(m)
            #expect(!m.config.enabled && m.fanCustom && h.held == ["fans"], "\(h.log)")
            h.silent = true; m.setFanRPM(nil); await wait(0.6); await m.hasSent(answered: false)
            h.silent = false; await settle(m); await settle(m)
            #expect(!m.fanCustom && h.held.isEmpty, "\(h.log)")
        }
        /// The helper is known to be silent and a GPU memory size is held as well: this Off was neither sent nor remembered.
        @Test func sustainedPerformanceSwitchedOffInSilenceStaysOff() async {
            let (h, m) = await app()
            m.setGPUMemory(40_960); await wait(0.6); await m.hasSent(answered: false); m.startOverclock(fullFans: false, moreGPUMemory: false); await settle(m)
            #expect(m.overclockOn && h.held.isSuperset(of: ["sustained", "gpu.memory"]), "\(h.held)")
            h.silent = true; await settle(m); await settle(m)
            #expect(!m.helperReachable && m.overclockOn)
            m.stopOverclock(); await wait(0.1)
            #expect(!m.overclockOn && m.stops.owed != nil)
            h.silent = false; await settle(m); await settle(m)
            #expect(!m.overclockOn && !h.held.contains("sustained"), "\(h.log)")
            m.restoreEverything(); await wait()
        }
        /// `arrived`: the helper did it, and only its answer was lost.
        @Test(arguments: [false, true], [false, true]) func thePersonsSlidersSurviveAStopInSilence(everything: Bool, arrived: Bool) async {
            let (h, m) = await app()
            m.setCPU(70); m.setGPU(60); await wait(0.1)
            m.optimizeSettings.allowed = [.gpuCap]
            m.startOptimize(); await settle(m)
            #expect(m.optimizeOn)
            h.silent = true
            if everything { m.restoreEverything() } else { m.setEnabled(false) }
            await wait(0.1)
            #expect(m.config.cpuLevel == 70 && m.config.gpuLevel == 60)
            h.silent = false
            if arrived { h.releaseAll { _ in } }
            await settle(m); await settle(m)
            #expect(m.config.cpuLevel == 70 && m.config.gpuLevel == 60 && h.stored.cpuLevel == 70 && h.stored.gpuLevel == 60)
            #expect(!m.config.enabled && h.held.isEmpty)
        }
        @Test func offInSilenceDuringACalibrationKeepsTheSettings() async {
            let (h, m) = await app()
            m.setCPU(40); m.setGPU(50); m.update { $0.lowPowerModeAtOrBelow = 50 }; m.setEnabled(true); await settle(m)
            m.calibrating = true; h.apply(m.config.calibrationProbe()) { _ in }
            h.silent = true; m.setEnabled(false); await wait(0.1)
            h.silent = false; await settle(m); await settle(m)
            #expect(m.config.cpuLevel == 40 && m.config.gpuLevel == 50 && m.config.lowPowerModeAtOrBelow == 50 && h.stored.cpuLevel == 40 && h.held.isEmpty)
        }
        /// Budgets only the helper knows of: Restore everything means them too, also when it is told a second time.
        @Test(arguments: [false, true]) func restoreEverythingInSilenceEndsTheBudgetsToo(limits: Bool) async {
            let (h, m) = await app()
            if limits { await limitsOn(m) }
            h.budgets = 2; await settle(m)
            h.silent = true; m.restoreEverything(); await wait(0.1)
            h.silent = false; await settle(m); await settle(m)
            #expect(h.budgets == 0 && h.held.isEmpty && h.log.contains("releaseAll"), "\(h.log)")
            #expect(m.restoreNote == RestoreResult.restored.line)
        }
        @Test func noAllClearWhileBudgetsAreLeft() async {
            let (_, m) = await app()
            m.stops.result = .helperSilent; m.restoreNote = RestoreResult.helperSilent.line
            var s = HelperStatus(); s.fields = []; s.appBudgetCount = 2
            m.followRestore(s)
            #expect(m.restoreNote == RestoreResult.helperSilent.line)
        }
        @Test func anAutomaticOffSentAgainKeepsWhatThePersonSwitchedOff() async {
            let (h, m) = await app()
            await limitsOn(m)
            h.core.setSwitch(h.ac.descriptor.key, on: false)
            h.silent = true; m.setEnabled(false, byItself: true); await wait(0.1)
            h.silent = false; await settle(m); await settle(m)
            #expect(h.held.isEmpty && h.core.status().contains { $0.switchedOff == true }, "\(h.log)")
            m.restoreEverything(); await wait()
        }
        /// A helper of a far-apart version: heartbeats come, its status cannot be read.
        @Test func aHelperThatCannotBeReadIsNotAskedForEver() async {
            let (h, m) = await app()
            m.helperStatus = nil; m.helperUnreadable = 0; m.helperReachable = true; m.stops.tried = false
            #expect(m.managerLine.hasPrefix("Asking"))
            h.silent = true
            for _ in 0..<3 { m.refreshStatus(); await wait(0.05) }
            #expect(!m.helperReachable && !m.askingFirst && !m.managerLine.hasPrefix("Asking"))
            #expect(Recovery.plan(m.recoveryFacts).headline == "What is changed now is not fully known" && StopPreview.switchLine(m.recoveryFacts).hasPrefix("Not known"))
        }
        /// Expired once, then on and off again by hand beside custom GPU memory: the old event no longer counts.
        @Test func offByHandIsNotCalledExpired() async {
            let (h, m) = await app()
            await limitsOn(m); h.expire(); await settle(m)
            m.setGPUMemory(40_960); await wait(0.6); await m.hasSent(answered: false)
            m.setEnabled(true); await settle(m); m.setEnabled(false); await settle(m)
            #expect(h.event.hasPrefix("No PerfLimiter client") && !Recovery.plan(m.recoveryFacts).items.contains { $0.stage == .expired })
            m.restoreEverything(); await wait()
        }
        @Test func sustainedPerformanceThatIsRefusedIsOnlyAskedFor() async {
            let (h, m) = await app()
            h.ac.failApply = true
            m.startOverclock(fullFans: false, moreGPUMemory: false); await settle(m)
            let items = Recovery.plan(m.recoveryFacts).items
            #expect(items.map(\.id) == ["sustained"] && items.map(\.stage) == [.requested] && items[0].detail.contains("High Power Mode"))
            h.ac.failApply = false
            m.stopOverclock(); await settle(m); m.startOverclock(fullFans: false, moreGPUMemory: false); await settle(m)
            #expect(Recovery.plan(m.recoveryFacts).items.first { $0.id == "sustained" }?.stage == .verified)
            m.restoreEverything(); await wait()
        }
        /// The end of a check of this Mac must not switch off what was switched on since.
        @Test func theEndOfACheckLeavesANewerChoiceAlone() async {
            let (h, m) = await app()
            let own = m.config
            m.checking = true; await limitsOn(m)
            let left = await m.deviceCheck.giveBack(m, own)
            #expect(!left && m.config.enabled && h.held.contains("gpu.cap") && !h.log.contains("releaseAll"))
            m.checking = false; m.restoreEverything(); await wait(0.1)
            let done = await m.deviceCheck.giveBack(m, own)
            #expect(done && h.held.isEmpty)
        }
        @Test func restoreEverythingEndsTheTestLoadAtOnce() async {
            let (_, m) = await app()
            var ended = false
            m.deviceCheck.holdsLoad { ended = true }
            m.restoreEverything()
            #expect(ended)
            await wait(0.1)
        }
        @Test func beforeTheFirstAnswerThePanelDoesNotSayAuto() async {
            let (_, m) = await app()
            m.helperStatus = nil; m.helperReachable = false; m.stops.tried = false
            #expect(m.stateUnknown && m.managerLine.hasPrefix("Asking") && Recovery.plan(m.recoveryFacts).headline == "Asking the helper…")
            m.helperMissed()
            #expect(m.managerLine.contains("not answering"))
            m.helperInstalled = false
            #expect(!m.stateUnknown && m.managerLine == "Managed by macOS")
        }
    }
}
