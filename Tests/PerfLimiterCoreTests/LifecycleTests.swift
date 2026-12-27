// The helper's life around a restart, an update and an uninstall, on pretend hardware.
import Testing
import Foundation
@testable import PerfLimiterCore

/// The helper as Engine.swift runs it: the same HelperLifecycle calls, with a GPU cap and the AC
/// energy mode as its limits. The journal and the saved state survive `boot`.
final class SimulatedHelper {
    let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged, title: "GPU power cap")
    let ac = mode("ac", 0)
    let store = MemoryJournalStore()
    var state = LifecycleState()
    var automatic = false
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    private(set) var core: ControlCoordinator!
    private(set) var token: SessionToken?

    init(resume: Bool) { state.resumeChosen = resume; boot() }

    @discardableResult
    func boot() -> RestoreReport {
        core = ControlCoordinator(adapters: [gpu, ac], store: store, clock: VirtualClock())
        let started = HelperLifecycle.start(&state, core: core)
        token = started.token
        if token != nil { applyLimits() }
        return started.report
    }
    func limitsOn() {
        token = core.beginSession()
        state.limitsOn = true
        applyLimits()
    }
    private func applyLimits() {
        _ = core.apply(gpuKey, .number(35), token: token!)
        _ = core.apply(acKey, .number(1), token: token!)
    }
    @discardableResult
    func appQuit(clean: Bool = true, poweringOff: Bool = false) -> RestoreReport? {
        HelperLifecycle.appQuit(&state, core: core, clean: clean, automatic: automatic, poweringOff: poweringOff, now: now) {
            core.turnOff(reason: "app quit")
        }
    }
    @discardableResult
    func stop(persistDisabled: Bool = false) -> RestoreReport? {
        HelperLifecycle.stop(&state, core: core, persistDisabled: persistDisabled, now: now) {
            try? gpu.release(to: .systemManaged)
        }
    }
    func announceRestart() { HelperLifecycle.restartAnnounced(&state.restart, now: now) }
    var limited: Bool { gpu.hardware == .number(35) && ac.hardware == .number(1) }
    var untouched: Bool { gpu.hardware == .systemManaged && ac.hardware == .number(0) }
}

@Suite struct ResumeAfterRestart {
    /// At a real restart macOS quits the app first and stops the helper afterwards.
    @Test func appQuitThenHelperStopInARestartResumes() {
        let h = SimulatedHelper(resume: true)
        h.limitsOn()
        h.announceRestart()
        h.now += 2
        h.appQuit()
        #expect(h.untouched)                        // the quit still gives the Mac back at once
        h.now += 5
        h.stop()
        h.boot()
        #expect(h.limited)
        #expect(h.core.mode == .managing)
        h.core.turnOff(reason: "test")
        #expect(h.untouched)                        // with the original values, not the limited ones
    }

    /// The app's own notice is enough, without one from loginwindow.
    @Test func theAppsNoticeAloneAlsoResumes() {
        let h = SimulatedHelper(resume: true)
        h.limitsOn()
        h.appQuit(poweringOff: true)
        h.stop()
        h.boot()
        #expect(h.limited)
    }

    /// A restart with one thing different each time: none of these may bring limits back.
    enum Spoiler: String, CaseIterable {
        case userQuit, resumeOff, appCrashed, optimize, announcedLongAgo, calledOff, restartNeverCame,
             switchedOffAfterwards, restorePending, helperCrashed, safeMode, uninstall
    }
    @Test(arguments: Spoiler.allCases)
    func nothingElseBringsLimitsBack(_ why: Spoiler) {
        let h = SimulatedHelper(resume: why != .resumeOff)
        h.limitsOn()
        h.automatic = why == .optimize
        if why != .userQuit { h.announceRestart() }
        if why == .announcedLongAgo { h.now += 600 }
        if why == .calledOff { HelperLifecycle.restartCancelled(&h.state.restart) }
        if why == .restorePending { h.gpu.failRelease = true }
        h.appQuit(clean: why != .appCrashed)
        if why == .restartNeverCame { h.now += 3600 }
        if why == .switchedOffAfterwards { HelperLifecycle.forgetQuit(&h.state.restart) }
        h.gpu.failRelease = false
        if why != .helperCrashed { h.stop(persistDisabled: why == .uninstall) }
        if why == .safeMode { h.state.safeMode = true }
        h.boot()
        #expect(h.untouched, "\(why.rawValue)")
        #expect(h.token == nil && !h.state.limitsOn)
        #expect(h.state.restart == RestartMark())           // nothing carries over to a later restart
    }

    /// The limits come back once; a later restart without them being on brings nothing.
    @Test func theMarkIsUsedOnlyOnce() {
        let h = SimulatedHelper(resume: true)
        h.limitsOn(); h.announceRestart(); h.appQuit(); h.stop(); h.boot()
        #expect(h.limited)
        h.core.turnOff(reason: "off"); h.state.limitsOn = false
        h.stop(); h.boot()
        #expect(h.untouched)
    }

    @Test func theRestartNoticesAreRootOnlyNames() {
        for n in HelperLifecycle.restartNotifications + HelperLifecycle.cancelNotifications { #expect(n.hasPrefix("com.apple.system.")) }
        #expect(!HelperLifecycle.restartNotifications.contains { $0.lowercased().contains("logout") })
    }
}

@Suite struct QuitWithAnUnfinishedRestore {
    @Test func quittingTriesItAgain() {
        let h = SimulatedHelper(resume: false)
        h.limitsOn()
        h.ac.failRelease = true
        h.core.turnOff(reason: "test")
        for _ in 0..<20 { h.core.retryPending(automatic: true) }         // its own tries are used up
        #expect(h.core.mode == .recoveryPending && h.ac.hardware == .number(1))
        #expect(h.appQuit()?.clean == false)                             // still refused: said, and kept on record
        h.ac.failRelease = false
        #expect(h.appQuit()?.clean == true)
        #expect(h.untouched && h.core.mode == .monitoring)
        #expect(h.appQuit() == nil)                                      // nothing left to do
    }
    /// The way Engine.appDisconnected asks, with a second person's app open and no owner any more.
    @Test func itIsTriedAgainWhileAnotherPersonsAppIsOpen() {
        let h = SimulatedHelper(resume: false)
        var apps = AppSessions()
        apps.connected(501); apps.connected(502)
        h.limitsOn()
        h.ac.failRelease = true
        h.core.turnOff(reason: "test")
        h.ac.failRelease = false
        let ends = apps.disconnected(501, owner: nil)
        #expect(!ends && h.core.mode == .recoveryPending)
        #expect(!HelperLifecycle.quitMatters(ends: ends, clean: false, mode: h.core.mode))
        #expect(HelperLifecycle.quitMatters(ends: ends, clean: true, mode: h.core.mode))
        #expect(h.appQuit()?.clean == true && h.untouched)
    }
    @Test func anotherPersonsQuitStillLeavesRunningLimitsAlone() {
        #expect(!HelperLifecycle.quitMatters(ends: false, clean: true, mode: .managing))
        #expect(!HelperLifecycle.quitMatters(ends: false, clean: true, mode: .monitoring))
        #expect(HelperLifecycle.quitMatters(ends: true, clean: false, mode: .managing))
    }
}
