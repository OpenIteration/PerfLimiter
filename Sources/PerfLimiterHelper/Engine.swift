// Engine.swift — owns the requested configuration and turns it into applied limits.
import Foundation
import Darwin
import PerfLimiterShared

struct PersistedState: Codable {
    var config = LimitConfig()
    // Legacy (helper 1.x) bookkeeping. Read once on upgrade, then cleared; the journal replaced it.
    var savedPowerMode: PowerMode.Values?
    var lpmApplied = false
    var gpuApplied = false
    /// True only when the previous helper stopped normally (system shutdown, restart command).
    var cleanStop: Bool? = nil
    var recentStarts: [Date] = []
    /// A restart that is under way (PerfLimiterCore/Lifecycle.swift).
    var restart: RestartMark? = nil
    var safeMode = false
    var lastEvent = ""
    /// The macOS build on which Settings → Check last passed.
    var checkedBuild: String? = nil
    /// Who was at the screen when the limits were last switched on: resumed limits stay theirs.
    var ownerUID: UInt32? = nil
}

final class Engine {
    static let shared = Engine()
    let q = DispatchQueue(label: "engine")
    var st = PersistedState()
    /// The one scheduler for the Mac-wide CPU limit and the app budgets.
    let limiter = ProcessLimiter()
    /// App budgets: whose they are and when they end. In memory only (Engine+Apps.swift).
    var book = AppRuleBook()
    var appJobs: [UUID: ProcessLimiter.App] = [:], appExcluded: [String] = []
    var appTimer: DispatchSourceTimer?
    let gate = AppGate()
    private var appSessions = AppSessions()
    /// Raised whenever the fans are taken back without being asked to. It starts at the time, so a
    /// number from before a helper restart never matches.
    private var fanHandBacks = Int(Date().timeIntervalSince1970)
    private var timer: DispatchSourceTimer?
    private let gpu = GPUCapAdapter()
    private let fans = HelperAdapters.fans()
    private let tempSensor = TemperatureProbe()
    /// All fans as one decision, with the temperature rules (PerfLimiterCore/FanGroup.swift).
    private lazy var fanGroup = FanGroup(coordinator: core, adapters: fans, driver: Fans.driver, safety: Fans.safety,
                                         sensors: { [tempSensor] in FanSensors(celsius: tempSensor.maxCelsius(), pressure: Engine.thermalPressure()) })
    /// The speeds last confirmed on the fans (nil = macOS manages them); only for the event text.
    private var fanSpeedsHeld: [Int]? = nil
    /// Off, Quit, sleep or shutdown waiting for the queue: a fan wait in progress gives up at once.
    let urgentGate = UrgentGate()

    static func thermalPressure() -> ThermalPressure {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }

    /// Runs `body` on the engine queue and tells a fan wait that is in the way to stop.
    func urgent<T>(_ body: () -> T) -> T { urgentGate.run { q.sync(execute: body) } }
    /// The one writer for every persistent system change this helper makes.
    private lazy var core = ControlCoordinator(
        adapters: [gpu, PowerModeAdapter(.ac), PowerModeAdapter(.battery), GPUMemoryAdapter()] + fans,
        store: FileJournalStore(path: PL.journalPath, mode: 0o600),
        log: { Log.write("core: \($0)") })
    private var token: SessionToken?
    /// The session taken up at this start, if any: nobody has asked for it since.
    private var resumedSession: UInt64?
    private var consoleOwner = ConsoleOwner()     // used on `q` only
    /// Managing stops by itself when this runs out (PerfLimiterCore/SessionLease.swift).
    private var lease = SessionLease()
    private var sleepNotice = SleepNotice()
    private var rejected: String?
    /// Why the limits last ended without anyone pressing Off. Gone with the next start or Off.
    private var ended: (why: EndReason, at: Date)?
    private var sleepGate = SleepGate()

    // MARK: lifecycle

    private var lifecycle: LifecycleState {
        LifecycleState(limitsOn: st.config.enabled, resumeChosen: st.config.resumeAfterRestart == true, safeMode: st.safeMode,
                       cleanStop: st.cleanStop == true, restart: st.restart ?? RestartMark())
    }
    private func adopt(_ s: LifecycleState) {
        st.config.enabled = s.limitsOn
        st.cleanStop = s.cleanStop
        st.restart = s.restart
    }

    private static var build: String { ProcessInfo.processInfo.operatingSystemVersionString }

    /// Sets whether undocumented controls may be written, from the build the check last passed on.
    @discardableResult
    private func holdUndocumentedLocked(checking: Bool) -> Bool {
        let held = !checking && OSGate.holds(checked: st.checkedBuild, current: Self.build)
        core.holdBack = { OSGate.refusal($0, held: held) }
        return held
    }

    func start() {
        Fans.driver.shouldAbort = { [weak self] in self?.urgentGate.isWaiting ?? false }
        q.sync {
            try? FileManager.default.createDirectory(atPath: PL.stateDir, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o755])
            load()
            // Anything a previous instance paused is resumed before we do anything else.
            HoldFile.recover(reason: "helper start")
            // Crash-loop guard: 4 starts within 2 minutes → safe mode (everything released).
            let now = Date()
            st.recentStarts = st.recentStarts.filter { now.timeIntervalSince($0) < 120 } + [now]
            if st.recentStarts.count >= 4 {
                st.safeMode = true
                st.config.enabled = false
                st.config.clearHeldRequests()
                event("Helper restarted \(st.recentStarts.count) times in 2 minutes — all limits removed for safety.")
            }
            migrateLegacyLocked()
            // A macOS update comes with a restart, so limits resumed below are held back here too (OSGate).
            holdUndocumentedLocked(checking: false)
            if OSGate.holds(checked: st.checkedBuild, current: Self.build) { event(OSGate.reason) }
            // A fixed fan speed never starts by itself: not after a restart, not after a crash.
            // It comes back only when a person chooses it again.
            st.config.clearHeldRequests()
            // Old changes are reconciled before any new baseline can be taken. Limits come back
            // only after a normal stop, and only if "resume after restart" was switched on.
            HelperLifecycle.handBackInterruptedFans(FileJournalStore(path: PL.journalPath, mode: 0o600)) { Fans.driver.requestAutomaticAll() }
            HelperLifecycle.liftUnrecordedGPULimit(FileJournalStore(path: PL.journalPath, mode: 0o600)) {
                guard AGX.isCapSupported else { return }
                do { try gpu.release(to: .systemManaged) } catch { event("A GPU limit from earlier may still be set, and it could not be lifted (\(error)).") }
            }
            var life = lifecycle
            let wasEnabled = life.limitsOn || life.restart.quitAt != nil
            let owner = HelperLifecycle.resumeOwner(&life, saved: st.ownerUID)
            let started = HelperLifecycle.start(&life, core: core)
            adopt(life)
            if let t = started.token, let owner {
                consoleOwner = ConsoleOwner(uid: owner)
                token = t; resumedSession = t.generation
                st.config.session = t.generation
                lease.grant(600, at: .now())
                applyLocked(reason: "resume after restart")
            } else {
                st.config.session = nil
                st.config.clearHeldRequests()             // a fixed fan speed never starts by itself
                if wasEnabled && !st.safeMode {
                    ended = (.notResumed, Date())
                    event(started.report.clean ? "Limits were not resumed after the restart — macOS manages performance. Turn them on again when you want them."
                                               : "From the previous session: \(started.report.remaining). Limits stay off.")
                }
            }
            save()
        }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 5, repeating: 5)
        t.setEventHandler { [weak self] in self?.periodic() }
        t.resume()
        timer = t
        // After 90 s of stable running, forget recent starts.
        q.asyncAfter(deadline: .now() + 90) { [weak self] in
            guard let self else { return }
            self.st.recentStarts = []; self.save()
        }
    }

    /// Stop of the helper process. With `persistDisabled` (uninstall) everything is restored and
    /// stays off. Otherwise (system shutdown, restart command): process throttles are always
    /// released; persistent settings are restored too unless "resume after restart" is on, in
    /// which case they stay journaled so the next start can verify and adopt or undo them.
    func shutdown(persistDisabled: Bool) {
        urgent {
            endAppsLocked(); limiter.releaseEverything()
            if fanGroup.ownsAny { Fans.driver.requestAutomaticAll() }   // fans start going back at once
            var life = lifecycle
            let off = HelperLifecycle.stop(&life, core: core, persistDisabled: persistDisabled, now: Date()) {
                try? gpu.release(to: .systemManaged)        // a GPU cap never outlives the helper
                fanGroup.releaseAll()                       // neither does a fixed fan speed
                st.config.clearHeldRequests()
            }
            adopt(life)
            if let off {
                token = nil
                st.config.session = nil
                st.config.clearHeldRequests()
                if !off.clean { Log.write("shutdown: \(off.remaining)") }
            }
            event(persistDisabled ? "Helper stopped by uninstaller." : "Helper stopping; live limits released.")
            save()
        }
    }

    // MARK: API

    func status() -> HelperStatus { q.sync { statusLocked() } }

    /// The GPU cap the helper is holding, in W (nil = none).
    var heldGPUCapW: Double? { core.records.first { $0.key == Keys.gpu && $0.phase == .applied }?.applied?.number.map { $0 / 1000 } }

    /// An app whose user is not at the screen (fast user switching) may not switch anything on:
    /// a profile or Optimize still running there must not limit the person who is. `app` is that
    /// user, nil for plctl.
    private func refusesAwayLocked(_ app: uid_t?) -> Bool {
        guard let app, !ConsoleOwner.maySwitchOn(user: app, console: consoleUser()) else { return false }
        Log.write("Ignored a request to switch on from uid \(app), who is not at the screen")
        return true
    }

    /// The same for switching off, while the limits or app budgets are somebody else's.
    private func refusesAwayOffLocked(_ app: uid_t?) -> Bool {
        guard let app else { return false }
        let owners = [core.mode == .managing ? consoleOwner.uid : nil, book.live.isEmpty ? nil : book.owner?.uid].compactMap { $0 }
        guard owners.contains(where: { !ConsoleOwner.maySwitchOff(user: app, console: consoleUser(), owner: $0) }) else { return false }
        Log.write("Ignored a request to switch off from uid \(app), who is not at the screen")
        return true
    }

    /// A person (app or CLI) explicitly starts managing. Returns the session number, 0 if refused.
    func begin(minutes: Int, app: uid_t? = nil) -> UInt64 {
        q.sync {
            if refusesAwayLocked(app) { return 0 }
            st.safeMode = false
            forgetRestartQuit()
            releaseForAnotherPersonLocked()           // the person now at the screen starts from nothing
            guard let t = core.beginSession() else {
                event("Cannot start: the change journal is unreadable. Nothing will be written.")
                return 0
            }
            token = t; ended = nil
            lease.grant(Double(min(max(minutes, 1), 720)) * 60, at: .now())
            return t.generation
        }
    }

    /// `valid` is asked on the queue: a request whose sender has left meanwhile changes nothing.
    func apply(_ c: LimitConfig, app: uid_t? = nil, valid: @escaping () -> Bool = { true }) -> HelperStatus {
        // Switching off (everything, or just the fans) must not wait behind a fan that is still being set.
        let work: () -> HelperStatus = { [self] in
            guard !c.wantsManaging || valid() else { return statusLocked() }      // switching off always counts
            if c.wantsManaging, refusesAwayLocked(app) {
                rejected = "Ignored a request from an app whose user is not at the screen."
                return statusLocked()
            }
            if !c.wantsManaging, refusesAwayOffLocked(app) { return statusLocked() }
            forgetRestartQuit()
            var c = c
            if c.check == "passed" { st.checkedBuild = Self.build; save() }
            let held = holdUndocumentedLocked(checking: c.check == "running")
            c.check = nil                                   // never stored with the settings
            let staleFans = c.dropStaleFans(handBacks: fanHandBacks)
            c.cpuLevel = LimitConfig.clampLevel(c.cpuLevel)
            c.gpuLevel = LimitConfig.clampLevel(c.gpuLevel)
            c.gpuReferenceWatts = min(max(c.gpuReferenceWatts, 5), 200)
            let askedReference = c.gpuReferenceWatts
            c.gpuReferenceWatts = OwnWork.referenceWatts(requested: askedReference, stored: st.config.gpuReferenceWatts,
                                                         thermal: ProcessInfo.processInfo.thermalState)
            c.gpuFloorWatts = min(max(c.gpuFloorWatts, 0.5), 20)
            rejected = staleFans ? LimitConfig.staleFans : nil          // never drop part of a request in silence
            if staleFans { event(LimitConfig.staleFans) }
            // The fans are their own control: a fixed speed is held with or without the CPU and
            // GPU limits. Either one needs a live session.
            if c.wantsManaging {
                // The fence: only the current session may switch anything on. A request that was
                // queued, delayed or retried from before Off carries an old number and is ignored.
                guard let t = token, core.isCurrent(t), c.session == t.generation else {
                    rejected = "Ignored a request from an ended session (limits were turned off after it was made)."
                    Log.write(rejected!)
                    return statusLocked()
                }
                st.config = c
                consoleOwner.claim(console: consoleUser())
                st.ownerUID = consoleOwner.uid
                // An explicit new request is the person's latest word: fields they had taken back
                // may be managed again. A request nobody made just now looks first, so that a change
                // by hand since the last periodic look is left alone too.
                if c.automatic != true { for k in Keys.all { core.resume(k) } }
                else {
                    // Also in a short wake that macOS does not announce, before the periodic look.
                    if sleepNotice.hasSlept(at: .now()) { gpu.wokeRecently = true }
                    reportOverrides(core.observe())
                }
                applyLocked(reason: "request")
            } else {
                let wasManaging = core.mode == .managing || core.mode == .restoring
                st.config = c
                st.config.session = nil
                if wasManaging { releaseLocked(reason: "requested", keepingChoices: c.automatic == true) }
            }
            if held, c.wantsManaging, c.enabled && c.effectiveGPU < 100 || c.wantsFixedFans || c.gpuMemoryMB != nil {
                rejected = OSGate.reason
                event(OSGate.reason)
            }
            if c.gpuReferenceWatts > askedReference {      // never drop part of a request in silence
                event(String(format: "The Mac is too hot: 100 %% GPU power stays at %.0f W and was not lowered to %.0f W.",
                             c.gpuReferenceWatts, askedReference))
            }
            save()
            return statusLocked()
        }
        return !c.wantsFixedFans ? urgent(work) : q.sync(execute: work)
    }

    func releaseAll(reason: String, app: uid_t? = nil) -> HelperStatus {
        urgent {
            if refusesAwayOffLocked(app) { return statusLocked() }
            // Everything means everything: the app budgets go first, and their session ends.
            endAppsLocked(); limiter.releaseEverything()
            st.config.enabled = false
            st.config.session = nil
            ended = nil; rejected = nil
            let r = releaseLocked(reason: reason)
            event(r.clean ? "Limits off (\(reason)) — macOS manages performance."
                          : "Limits off (\(reason)) — \(r.remaining).")
            save()
            return statusLocked()
        }
    }

    /// One control's switch or Reset. The two power-source energy modes go together.
    func controlAction(_ key: FieldKey, _ action: String) -> HelperStatus {
        q.sync {
            let keys = key.field == Keys.lpmAC.field ? [Keys.lpmAC, Keys.lpmBattery] : [key]
            switch action {
            case "off": keys.forEach { core.setSwitch($0, on: false) }
            case "on":
                keys.forEach { core.setSwitch($0, on: true) }
                if core.mode == .managing { applyLocked(reason: "control switched on") }
            case "reset": keys.forEach { core.releaseField($0) }
            default: return statusLocked()
            }
            save()
            return statusLocked()
        }
    }

    func retryRestore() -> HelperStatus {
        q.sync {
            let r = core.retryPending()
            if !r.items.isEmpty || !r.clean { event(r.clean ? "All settings restored." : "Not finished: \(r.remaining).") }
            return statusLocked()
        }
    }
    func giveUp(_ key: FieldKey) -> HelperStatus { q.sync { core.giveUp(key); return statusLocked() } }

    func appConnected(_ uid: uid_t) { q.async { [self] in appSessions.connected(uid); forgetRestartQuit() } }
    /// macOS is about to restart or shut down, or called it off (main.swift listens).
    func restartAnnounced() {
        q.async { [self] in
            var m = st.restart ?? RestartMark()
            HelperLifecycle.restartAnnounced(&m, now: Date())
            st.restart = m; save()
            Log.write("macOS announced a restart or shutdown")
        }
    }
    func restartCancelled() {
        q.async { [self] in
            guard st.restart != nil else { return }
            st.restart = nil; save()
            Log.write("The restart or shutdown was called off")
        }
    }
    private func forgetRestartQuit() {
        guard st.restart?.quitAt != nil else { return }
        HelperLifecycle.forgetQuit(&st.restart!)
        save()
    }
    /// The app is alive: keep the authorization fresh. Another person's app does not count.
    func heartbeat(_ uid: uid_t) {
        q.async { [self] in
            guard core.mode == .managing, AppSessions.mayExtend(uid, owner: consoleOwner.uid) else { return }
            lease.checkedIn(at: .now())
        }
    }

    /// An app session ended. Quitting the app always gives the Mac back ("Quit & restore"), even
    /// while another person's app is open; so does a crash. Limits never outlive the app silently. At a restart they are given back the
    /// same way, and only remembered for the next start (RestartResume).
    func appDisconnected(_ uid: uid_t, clean: Bool, poweringOff: Bool = false) {
        urgent {
            let ends = appSessions.disconnected(uid, owner: consoleOwner.uid)
            guard HelperLifecycle.quitMatters(ends: ends, clean: clean, mode: core.mode) else { return }
            var life = lifecycle
            let limitsEnd = core.mode == .managing          // otherwise only an unfinished restore is tried again
            let report = HelperLifecycle.appQuit(&life, core: core, clean: clean, automatic: st.config.temporaryLevels,
                                                 poweringOff: poweringOff, now: Date()) {
                st.config.enabled = false; st.config.session = nil
                return releaseLocked(reason: clean ? "app quit" : "app stopped unexpectedly")
            }
            guard let report else { return }
            adopt(life)
            if !clean, limitsEnd { ended = (.appStopped, Date()) }
            let what = clean ? "PerfLimiter quit" : "PerfLimiter stopped unexpectedly"
            event(report.clean ? (clean || !limitsEnd ? "\(what) — everything restored." : "\(what) — limits removed (failsafe).")
                               : "\(what) — \(report.remaining).")
            save()
        }
    }

    func willSleep() {
        urgent {
            sleepGate.willSleep(Self.uptime())
            limiter.pauseForSleep(true)
            fanGroup.prepareForSleep()                      // instant: the fans sleep with macOS in charge
        }
    }
    func didWake() {
        q.async { [self] in
            limiter.pauseForSleep(false)
            book.holdUntilNextHeartbeat(now: Self.uptime())
            _ = sleepNotice.look(at: .now())
            sleptLocked()
            defer { sleepGate.didWake() }
            guard core.mode == .managing else { return }
            reportOverrides(core.observe())
        }
    }

    // MARK: internals

    /// The Mac slept. Off stays off across sleep: only a live session re-checks its own writes.
    private func sleptLocked() {
        // Fans first, whatever the mode: the hand-back from before sleep is confirmed. A fixed
        // speed ends with sleep, as after every other safety hand-back: it comes back only
        // when a person chooses Custom again.
        let held = fanGroup.afterWake()
        if st.config.endFixedFansAfterSleep(held: held) {
            fanSpeedsHeld = nil
            fanHandBacks += 1
            event("The Mac slept, so the fans are back with macOS. Choose Custom again for a fixed speed.")
            endIfNothingLeftLocked(); save()
        }
        // The driver may have forgotten the cap: that is no change by hand.
        if core.mode == .managing { gpu.wokeRecently = true }
    }

    private func applyLocked(reason: String) {
        let c = st.config
        guard c.wantsManaging, !st.safeMode, let t = token, core.isCurrent(t) else { releaseLocked(reason: "not enabled"); return }
        // With the limits switched off (fans only) the CPU and GPU are left to macOS: every
        // limit below is released, exactly as at 100 %.
        // Overclock wins over the limits: the two contradict each other.
        let limits = c.enabled && !c.wantsOverclock
        let cpu = limits ? c.effectiveCPU : 100, gpuLevel = limits ? c.effectiveGPU : 100
        let rule = c.cpuRule(level: cpu)                // the same rules the app previews

        // GPU power, energy mode and GPU memory are one ordered group: if a write does not take,
        // what this request wrote before it is given back, newest first.
        let held = core.heldValues()
        var failed: String?
        // An automatic request that does not need a control leaves it to the person who took it back.
        let byItself = c.automatic == true

        // GPU — firmware power target.
        if gpuLevel >= 100 || !AGX.isCapSupported {
            core.releaseField(Keys.gpu, keepingChoice: byItself)
        } else {
            let watts = max(c.gpuFloorWatts, c.gpuReferenceWatts * Double(gpuLevel) / 100)
            let out = core.apply(Keys.gpu, .number((watts * 1000).rounded()), token: t)
            if case .failed = out { failed = "The GPU limit" }
            Log.write("GPU cap \(gpuLevel)% → \(Int(watts * 1000)) mW: \(out) [\(reason)]")
        }

        // CPU — energy mode, per power source, each with its own original value: High Power for
        // Overclock, Low Power for a low CPU level.
        let modes = [Keys.lpmAC, Keys.lpmBattery]
        // Nothing later in the group is written once one has failed; what is no longer asked for is
        // still given back.
        switch EnergyModeStep.next(overclock: c.wantsOverclock, asksForLowPowerMode: rule.asksForLowPowerMode,
                                   earlierWriteFailed: failed != nil) {
        case .fastest: for k in modes where !applyFastestMode(k, t) { failed = "The energy mode" }
        case .lowPower: if !applyLowPowerMode(modes, t) { failed = "Low Power Mode" }
        case .release: for k in modes { core.releaseField(k, keepingChoice: byItself) }
        case .leave: for k in modes where EnergyModeStep.isOver(held: held[k], overclock: c.wantsOverclock) { core.releaseField(k, keepingChoice: byItself) }
        }

        // GPU memory — its own control, with or without the limits.
        if let want = c.gpuMemoryMB, let range = GPUMemory.range {
            if failed == nil {
                let out = core.apply(Keys.gpuMemory, .number(Double(range.clamp(want))), token: t)
                if case .failed = out { failed = "The GPU memory size" }
                Log.write("GPU memory limit: \(out)")
            }
        } else {
            core.releaseField(Keys.gpuMemory, keepingChoice: byItself)
        }

        if let failed {
            let back = core.undo([Keys.gpu] + modes + [Keys.gpuMemory], changedSince: held)
            let pending = back.filter { $0.outcome.isPending }.count
            event("\(failed) could not be set, so what this request had already changed was given back."
                  + (pending > 0 ? " \(pending) setting(s) still need restoring." : ""))
        }

        // CPU — duty cycling + efficiency-core confinement (approximate budget, self-expiring:
        // a watchdog process resumes everything if the helper dies).
        if rule.pausesApps {
            limiter.configure(level: cpu, confineToEfficiencyCores: rule.usesBackgroundPriority, extraExcluded: c.excludedApps)
        } else {
            limiter.stop()                              // ends the Mac-wide limit; app budgets stay
        }
        Log.write(c.wantsOverclock ? "Sustained performance: energy modes set [\(reason)]"
                  : c.enabled ? "Applied CPU \(cpu)% GPU \(gpuLevel)% [\(reason)]" : "Limits off, fans only [\(reason)]")

        // Fans last: the first time, macOS needs about 8 s to let go of them, and nothing
        // else should wait for that.
        applyFansLocked(t)
    }

    /// Low Power Mode for both power sources or for neither: with only one set, plugging in or out
    /// would silently change what the CPU level means.
    private func applyLowPowerMode(_ modes: [FieldKey], _ t: SessionToken) -> Bool {
        let group = core.applyGroup(modes, .number(1), token: t)
        for k in modes {
            guard let out = group.outcomes[k] else { continue }
            if case .applied = out {} else { Log.write("\(k): \(out)") }
        }
        guard group.failed != nil else { return true }
        let pending = group.rolledBack.filter { $0.outcome.isPending }.count
        event("Low Power Mode could not be set for both power sources, so it was left off for both."
              + (pending > 0 ? " \(pending) setting(s) still need restoring." : ""))
        return false
    }

    /// High Power Mode where macOS offers it for this power source. Where it does not, or does not
    /// take it, at least Low Power Mode is off.
    private func applyFastestMode(_ k: FieldKey, _ t: SessionToken) -> Bool {
        guard PowerMode.isSupported else { return true }
        if PowerModes.highPowerSupported {
            switch core.apply(k, .number(2), token: t) {
            case .applied, .skipped, .stale: return true
            case .refused(let why), .failed(let why): Log.write("\(k): High Power Mode not taken (\(why)); using Automatic")
            }
        }
        let out = core.apply(k, .number(0), token: t)
        Log.write("\(k): Low Power Mode off: \(out)")
        if case .failed = out { return false }
        return true
    }

    /// A fixed speed on every fan (one for all, or one each), or none. Anything short of success switches the fan
    /// request off and says why, so it is never retried blindly and never looks applied.
    private func applyFansLocked(_ t: SessionToken) {
        switch fanGroup.apply(speeds: st.config.fanSpeeds(count: fans.count), token: t) {
        case .applied(let speeds):
            let text = Set(speeds).count == 1 ? "\(speeds[0])" : speeds.map(String.init).joined(separator: " / ")
            if speeds != fanSpeedsHeld { event("Fans held at \(text) RPM.") }
            fanSpeedsHeld = speeds
            st.config.recordFans(held: speeds)             // a request outside the fans' range is not what is held
        case .released(let pending):
            if fanSpeedsHeld != nil, pending == 0 { event("Fans handed back to macOS.") }
            fanSpeedsHeld = nil
            if pending > 0 { event("The fans were asked to go back to macOS; \(pending) hand-back(s) not confirmed yet. PerfLimiter keeps trying.") }
        case .refused(let why):
            st.config.clearFanRequest(); fanSpeedsHeld = nil
            event("Fixed fan speed not started: \(why)")
            endIfNothingLeftLocked()
        case .failed(let why, let pending):
            st.config.clearFanRequest(); fanSpeedsHeld = nil
            event("Fixed fan speed failed: \(why)" + (pending > 0 ? " \(pending) hand-back(s) not confirmed yet; PerfLimiter keeps trying." : ""))
            endIfNothingLeftLocked()
        }
    }

    /// The fans were the only thing held and they are gone (refused, failed or handed back for
    /// safety): nothing is left to manage, so the session ends instead of idling.
    private func endIfNothingLeftLocked() {
        guard !st.config.wantsManaging, core.mode == .managing else { return }
        st.config.session = nil
        releaseLocked(reason: "nothing left to hold")
    }

    @discardableResult
    private func releaseLocked(reason: String, keepingChoices: Bool = false) -> RestoreReport {
        limiter.stop()                                  // temporary throttles go first, immediately; app budgets are their own control
        forgetRestartQuit()                             // switched off: a restart brings nothing back
        if fanGroup.ownsAny { Fans.driver.requestAutomaticAll() }   // fans start going back now; confirmed last
        // Giving everything back ends a fixed fan speed for good: it comes back only when a
        // person chooses it again, never from a stored setting.
        st.config.clearHeldRequests(); fanSpeedsHeld = nil
        consoleOwner.clear()
        let r = core.turnOff(reason: reason, keepingChoices: keepingChoices)
        token = nil
        for i in r.items { Log.write("restore \(i.key): \(i.outcome)") }
        return r
    }

    /// One-time upgrade from helper 1.x, which kept flags instead of a journal. Its changes are
    /// undone only where the current value still shows them.
    private func migrateLegacyLocked() {
        guard st.lpmApplied || st.gpuApplied else { return }
        if st.gpuApplied { GPUCap.remove() }
        if st.lpmApplied, let saved = st.savedPowerMode {
            let cur = PowerMode.read()
            PowerMode.set(.init(ac: cur.ac == 1 ? saved.ac : nil, battery: cur.battery == 1 ? saved.battery : nil))
        }
        st.lpmApplied = false; st.gpuApplied = false; st.savedPowerMode = nil
        st.config.enabled = false
        Log.write("Migrated helper 1.x state: its leftover limits were released.")
    }

    /// While a fixed fan speed is held: hand back on a hot chip, on macOS thermal pressure, or
    /// when the temperature can no longer be read (FanGroup.guardTick).
    private func fanGuard() {
        guard let why = fanGroup.guardTick() else { return }
        st.config.clearFanRequest(); fanSpeedsHeld = nil
        fanHandBacks += 1
        event(why)
        endIfNothingLeftLocked()
        save()
    }

    private func reportOverrides(_ events: [CoreEvent]) {
        guard let last = events.last else { return }
        event(last.text)
        // A fan changed from outside ends the fixed speed for every fan, as heat and sleep do: a later
        // request about something else must not take the fans again.
        if fanGroup.letGo(after: events) {
            st.config.clearFanRequest(); fanSpeedsHeld = nil
            fanHandBacks += 1
            event("Something else changed the fans, so PerfLimiter let go of them. Choose Custom again for a fixed speed.")
            endIfNothingLeftLocked()
        }
        save()
    }

    /// Fast user switching: the Mac-wide limits end with the person who switched them on.
    private func releaseForAnotherPersonLocked() {
        guard core.mode == .managing else { return }
        let changed = consoleOwner.changed(console: consoleUser())
        // Limits switched on from a login window get their owner when somebody arrives.
        if !changed, st.ownerUID != consoleOwner.uid, consoleOwner.uid != nil { st.ownerUID = consoleOwner.uid; save() }
        guard changed else { return }
        if fanGroup.ownsAny { fanHandBacks += 1 }
        st.config.enabled = false; st.config.session = nil
        let r = releaseLocked(reason: "another person is at the Mac")
        ended = (.anotherPerson, Date())
        event(r.clean ? "A different person is at the Mac — limits removed and settings restored."
                      : "A different person is at the Mac — \(r.remaining).")
        save()
    }

    private func periodic() {
        if sleepGate.holds(Self.uptime()) { return }
        // In a longer sleep the Mac wakes shortly now and then, and no wake is announced.
        if sleepNotice.look(at: .now()) { sleptLocked() }
        releaseForAnotherPersonLocked()
        switch core.mode {
        case .managing:
            // Time-limited authorization, independent of the UI.
            if lease.expired(at: .now()) {
                if fanGroup.ownsAny { fanHandBacks += 1 }
                st.config.enabled = false; st.config.session = nil
                let r = releaseLocked(reason: "authorization expired")
                ended = (.expired, Date())
                event(r.clean ? "No PerfLimiter client checked in — limits removed and settings restored."
                              : "No PerfLimiter client checked in — \(r.remaining).")
                save()
                return
            }
            // A manual change wins at once; only the firmware's own drift is re-asserted.
            reportOverrides(core.observe())
            fanGuard()
            // The one point where Overclock gives up by itself: macOS says the Mac is critically hot.
            if st.config.wantsOverclock, Self.thermalPressure() == .critical {
                if fanGroup.ownsAny { fanHandBacks += 1 }
                let r = releaseLocked(reason: "critical thermal pressure")
                ended = (.heat, Date())
                event("Sustained performance switched off: macOS reports critical thermal pressure. " + (r.clean ? "Everything is back with macOS." : "\(r.remaining)."))
                save()
                return
            }
            // A hand-back that could not be confirmed is tried again while the other controls stay on.
            let r = core.retryPending(automatic: true)
            if r.clean, !r.items.isEmpty { event("A pending hand-back was completed."); save() }
        case .recoveryPending:
            let r = core.retryPending(automatic: true)
            if r.clean, !r.items.isEmpty { event("All settings restored."); save() }
        default: break
        }
    }

    private func statusLocked() -> HelperStatus {
        var s = HelperStatus()
        s.config = st.config
        s.config.fanHandBacks = fanHandBacks
        s.applied = st.config.enabled && !st.safeMode && core.mode == .managing
        s.safeMode = st.safeMode
        s.lastEvent = st.lastEvent
        s.totalCores = ProcessInfo.processInfo.processorCount
        s.onlineCores = ProcessInfo.processInfo.activeProcessorCount
        // Report the cap we hold, not the driver's value: with no cap set the firmware's own
        // budget in MaxGPUAbsolutePower moves around and would look like a cap.
        let recs = core.records
        func owned(_ k: FieldKey) -> Bool { recs.contains { $0.key == k && $0.phase == .applied } }
        func low(_ k: FieldKey) -> Bool { recs.contains { $0.key == k && $0.phase == .applied && $0.applied == .number(1) } }
        let gpuApplied = owned(Keys.gpu), lpmApplied = !st.config.wantsOverclock && (low(Keys.lpmAC) || low(Keys.lpmBattery))
        s.gpuCapW = recs.first { $0.key == Keys.gpu && $0.phase == .applied }?.applied?.number.map { $0 / 1000 }
        s.fields = core.status()
        s.perControlSwitch = true
        s.coreMode = core.mode.rawValue
        s.session = token?.generation
        if let r = resumedSession, r == token?.generation { s.resumed = true }
        s.events = Array(core.events.suffix(20))
        s.rejected = rejected
        s.leaseSeconds = core.mode == .managing ? lease.secondsLeft(at: .now()) : nil
        s.perFanSpeeds = true
        s.fansAlone = true
        s.overclockAvailable = true
        s.gpuMemoryRange = GPUMemory.range
        s.gpuMemoryLimitMB = GPUMemory.limitMB
        s.gpuMemoryOfferMB = s.gpuMemoryRange.flatMap { $0.recommendedMB > $0.defaultMB ? $0.recommendedMB : nil }
        s.highPowerSupported = PowerModes.highPowerSupported
        let pm = PowerMode.readCached(); s.lowPowerMode = pm.ac == 1 || pm.battery == 1
        s.highPowerMode = pm.ac == 2 || pm.battery == 2
        s.ownWorkPaused = !OwnWork.allowed(ProcessInfo.processInfo.thermalState)
        s.appBudgets = 1
        s.restartNotice = true
        s.recordUnreadable = core.journalIsHealthy ? nil : true
        s.endedBecause = ended?.why.rawValue ?? HelperStatus.nothingEnded; s.endedAt = ended?.at
        s.undocumentedHeld = OSGate.holds(checked: st.checkedBuild, current: Self.build)
        s.appBudgetCount = book.live.count
        let snap = limiter.snapshot()
        s.throttledProcesses = snap.names
        let c = st.config, cpu = c.effectiveCPU, gpu = c.effectiveGPU
        let on = s.applied

        let gpuDetail: String
        if !AGX.isCapSupported { gpuDetail = "This GPU driver has no power-target control." }
        else if let w = s.gpuCapW { gpuDetail = String(format: "Firmware holds GPU power at %.1f W (%d%% of %.0f W).", w, gpu, c.gpuReferenceWatts) }
        else { gpuDetail = "No GPU power cap — macOS decides." }
        s.mechanisms.append(.init(id: "gpu.cap", title: "GPU power cap", kind: .real, available: AGX.isCapSupported,
                                  active: on && gpuApplied, detail: gpuDetail))

        s.mechanisms.append(.init(id: "cpu.lpm", title: "Low Power Mode", kind: .real, available: PowerMode.isSupported,
                                  active: on && lpmApplied,
                                  detail: lpmApplied ? "On — macOS lowers CPU/GPU clocks system-wide."
                                  : c.lowPowerModeAtOrBelow.map { "Switches on at CPU ≤ \($0)%." } ?? "Not used."))

        let dutyDetail: String
        if snap.names.isEmpty { dutyDetail = on && cpu < 100 ? "Watching — no app is over budget." : "Idle." }
        else {
            dutyDetail = String(format: "Running %@ %.0f%% of the time.", snap.names.prefix(4).joined(separator: ", "), snap.fraction * 100)
        }
        s.mechanisms.append(.init(id: "cpu.duty", title: "App pause/resume budget", kind: .approximate,
                                  available: true, active: on && cpu < 100 && c.dutyCycleEnabled, detail: dutyDetail))
        s.mechanisms.append(.init(id: "cpu.ecore", title: "Background priority (efficiency cores)", kind: .approximate, available: true,
                                  active: on && snap.inBackground,
                                  detail: CPULevelPreview.backgroundDetail(wanted: snap.confined, threshold: c.efficiencyCoresAtOrBelow)))
        s.mechanisms.append(.init(id: "cpu.clock", title: "CPU clock / power cap", kind: .readOnly, available: false, active: false,
                                  detail: "Not possible on Apple Silicon: core offlining and the CLPC power target are refused by macOS."))
        s.mechanisms.append(.init(id: "ane", title: "Neural Engine limit", kind: .readOnly, available: false, active: false,
                                  detail: "macOS offers no limit for the Neural Engine. Usage is shown read-only."))
        return s
    }

    func event(_ s: String) { st.lastEvent = s; Log.write(s) }

    private func load() {
        guard let d = FileManager.default.contents(atPath: PL.statePath),
              let s = try? JSONDecoder().decode(PersistedState.self, from: d) else { return }
        st = s
    }
    func save() {
        guard let d = try? JSONEncoder().encode(st) else { return }
        try? d.write(to: URL(fileURLWithPath: PL.statePath), options: .atomic)
        chmod(PL.statePath, 0o644)
    }
}
