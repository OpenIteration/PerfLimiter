// Optimize.swift — connects the pure policy (PerfLimiterCore.Policy) to the app.
//
// Rules:
//   • Optimize starts only when the person presses Start, with the controls they ticked.
//     It never starts by itself, not even at launch.
//   • It writes through the same session and the same writers as Manual, so Off ends it too.
//   • Its requests are marked automatic: they never take back a control the person changed.
//   • Moving a PerfLimiter slider while Optimize runs is a manual choice: Optimize stops and
//     the manual limits apply.
import Foundation
import AppKit
import PerfLimiterShared

/// What Optimize currently wants from the three controls (nil / false = released).
struct OptimizeTarget: Equatable {
    var gpuLevel: Int?
    var lowPower = false
    var brightness: Double?

    /// The levels asked for now are still the ones this target set.
    func isSet(in c: LimitConfig) -> Bool {
        !c.linked && c.cpuLevel == 100 && c.gpuLevel == LimitConfig.clampLevel(gpuLevel ?? 100) && c.lowPowerModeAtOrBelow == (lowPower ? 100 : nil)
    }
}

extension AppModel {
    // MARK: battery

    /// Reads the battery off the main thread. `then` runs afterwards, also when no new reading came.
    func refreshBattery(then: (() -> Void)? = nil) {
        if HelperClient.pictures { apply(reading: BatteryReader.read()); then?(); return }
        let started = batteryProbe.run({ BatteryReader.read() }) { [weak self] r in
            MainActor.assumeIsolated {
                if case .value(let b) = r { self?.apply(reading: b) }
                then?()
            }
        }
        if !started { then?() }
    }

    private func apply(reading: BatteryReading) {
        var b = reading
        // macOS's own verdict: asked rarely (one short Apple tool), off the main thread.
        if b.facts.hasBattery, Date().timeIntervalSince(officialHealthAt) > 6 * 3600 {
            officialHealthAt = Date()
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let h = BatteryReader.officialHealth()
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.officialHealth = h; self?.refreshBattery() } }
            }
        }
        // Developer test mode (app started with PERFLIMITER_DEV=1): the battery level and source can
        // be overridden so Optimize's real controls can be exercised without draining the battery.
        // Always shown as a test in the UI. Never active in a normal launch.
        if Self.devMode, let sim = UserDefaults.standard.string(forKey: "devSimulatedBattery")?.split(separator: ","), sim.count == 2, let p = Double(sim[0]) {
            b.facts.chargePercent = p; b.onAC = sim[1] == "ac"; b.isCharging = false; b.simulated = true
        }
        if let h = officialHealth {
            b.facts.condition = h.condition
            if let c = h.maxCapacityPercent { b.facts.maxCapacityPercent = c; b.capacitySource = "macOS System Information" }
        }
        let wasOnAC = battery.onAC
        battery = b
        if b.onAC != wasOnAC { followPowerSource() }
        batteryChanged()
    }

    var thermal: Thermal {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        default: return .critical
        }
    }

    // MARK: saved choices

    func loadOptimizeSettings() {
        let loaded = optimizeStore.load()
        optimizeSettings = loaded.settings; optimizeProblem = loaded.problem
        // 2.5.0 and earlier keep the ticked controls in the preferences, and only those. This version writes
        // them there as well, so where the two differ an earlier version was the last to change them.
        if loaded.problem == nil, let ticks = OptimizeTicks.read(.standard) { optimizeSettings.allowed = ticks }
    }

    /// Every change goes through here: kept in order, and saved at once.
    func changeOptimizeSettings(_ change: (inout OptimizeSettings) -> Void) {
        var s = optimizeSettings
        change(&s)
        s.thresholds = s.thresholds.validated()
        guard s != optimizeSettings else { return }
        optimizeSettings = s
        saveOptimizeSettings()
        if optimizeOn { optimizeTick(force: true) }
    }
    private func saveOptimizeSettings() {
        if HelperClient.readOnly || settingsRemoved { return }
        OptimizeTicks.write(optimizeSettings.allowed, .standard)
        do { try optimizeStore.save(optimizeSettings); optimizeProblem = nil }
        catch { optimizeProblem = "Could not save the Optimize settings: \(error.localizedDescription)" }
    }

    /// The three-way choice. "Disabled" is saved before anything is given back, so a restore that
    /// is interrupted can never be followed by Optimize starting again.
    func setOptimizeActivation(_ a: OptimizeActivation) {
        switch a {
        case .on: if !config.enabled { startOptimize() }        // manual limits are turned off first
        case .preview, .disabled:
            optimizeSettings.activation = a
            saveOptimizeSettings()
            if optimizeOn { setEnabled(false) }
        }
    }

    func undoOptimizeDecision() {
        guard optimizeOn else { return }
        policyState.undo()
        note("You took back what Optimize had changed. It stays back until the battery level or power source moves to another band.")
        optimizeTick(force: true)
    }

    /// The wall-clock time the current changes end by themselves.
    var optimizeEnds: Date? {
        optimizeDecision?.expiresAt.map { Date().addingTimeInterval($0 - ProcessInfo.processInfo.systemUptime) }
    }

    // MARK: resume after a restart

    private static let resumeMark = "optimize.resumeMark"
    /// As the app quits.
    func rememberOptimizeForRestart() {
        if HelperClient.readOnly || settingsRemoved { return }
        if OptimizeResume.remember(poweringOff: powerOff.holds(ProcessInfo.processInfo.systemUptime), optimizeOn: optimizeOn, optedIn: resumeOptimizeAfterRestart) {
            UserDefaults.standard.set(true, forKey: Self.resumeMark)
        }
    }
    /// Once, after the helper has first answered. The mark is used up either way.
    func resumeOptimizeIfDue() {
        if HelperClient.readOnly { return }
        let remembered = UserDefaults.standard.bool(forKey: Self.resumeMark)
        UserDefaults.standard.removeObject(forKey: Self.resumeMark)
        guard OptimizeResume.resume(remembered: remembered, optedIn: resumeOptimizeAfterRestart, disabled: optimizeSettings.activation == .disabled,
                                    helperReady: helperAccess.controls,
                                    restorePending: !(helperStatus?.restorePending ?? []).isEmpty || userFields.contains { $0.state == .restorePending },
                                    manualLimitsOn: config.enabled && config.automatic != true) else { return }
        note("Resuming Optimize after the restart, as you chose.")
        startOptimize()
    }

    // MARK: preview

    /// What else was true at this moment. Read without any permission; nothing typed is seen.
    var policyContext: PolicyContext {
        PolicyContext(cpuLoad: sample.cpuUsage, memoryPressure: sample.memPressure,
                      idleSeconds: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!),
                      displayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0, excludedApps: config.excludedApps.count)
    }

    private func input(allowed: Set<OptimizeControl>) -> PolicyInput {
        PolicyInput(time: ProcessInfo.processInfo.systemUptime,
                    batteryPercent: battery.facts.hasBattery && !battery.isStale(now: Date()) ? battery.facts.chargePercent : nil,
                    onAC: battery.onAC || (battery.hasArrived && !battery.facts.hasBattery), thermal: thermal, gpuSustained: gpuBusySeconds >= 15,
                    allowed: consent.allows(.gpuPower) && !gpuLimitHeldBack ? allowed : allowed.subtracting([.gpuCap]))
    }
    /// macOS has changed since the check passed, so the helper sets no GPU limit.
    var gpuLimitHeldBack: Bool { helperStatus?.undocumentedHeld == true }

    /// What Optimize would do right now with the ticked controls. Changes nothing.
    var optimizePreview: Decision {
        var scratch = PolicyState()
        return Policy.evaluate(input(allowed: optimizeAllowed), state: &scratch, config: optimizeSettings.thresholds)
    }

    func setOptimizeAllowed(_ c: OptimizeControl, _ on: Bool) {
        if on, c == .gpuCap, !mayUse(.gpuPower) { return }
        if optimizeOn { optimizeDropped.remove(c) }
        changeOptimizeSettings { if on { $0.allowed.insert(c) } else { $0.allowed.remove(c) } }
    }

    // MARK: start / stop

    func startOptimize() {
        guard helperReachable, !optimizeAllowed.isEmpty, !optimizeOn else { return }
        // Ticked and not allowed on this Mac yet: the question comes up instead of leaving it out in silence.
        var used = optimizeAllowed
        if used.contains(.gpuCap), !mayUse(.gpuPower) { used.remove(.gpuCap) }
        guard !used.isEmpty else { return }
        calibrationGivesWay()
        trials.abandon()                  // first, so that the sliders remembered below are the person's own
        goals.limitsTaken()
        optimizeSettings.activation = .on; saveOptimizeSettings()
        // Remember the manual slider positions; they come back when Optimize ends.
        SliderMemory().remember(config)
        optimizeOn = true; optimizeResuming = []
        optimizeDropped = []; optimizeApplied = nil; optimizeBrightness = nil
        policyState = PolicyState(); pauseUntil = nil; pauseUntilUnplugged = false; optimizePause = nil
        note("Optimize started with: \(used.map(Self.name).sorted().joined(separator: ", ")).")
        if used != optimizeAllowed { note("The GPU limit waits until you have allowed it.") }
        else if used.contains(.gpuCap), gpuLimitHeldBack { note("GPU limit: " + OSGate.reason) }
        // Start from "no limits": the manual sliders must not apply for even a moment.
        config.linked = false; config.cpuLevel = 100; config.gpuLevel = 100; config.lowPowerModeAtOrBelow = nil; config.automatic = true; config.ownLevels = nil
        if config.enabled { applyNow(); optimizeTick(force: true) } else { setEnabled(true) }
    }

    /// Ends Optimize bookkeeping. Releasing and restoring is done by the caller (Off / take-over).
    func endOptimize() {
        guard optimizeOn else { return }
        optimizeOn = false; optimizePause = nil; pauseUntil = nil; pauseUntilUnplugged = false
        optimizeApplied = nil; optimizeBrightness = nil; optimizeDecision = nil
        if optimizeSettings.activation == .on { optimizeSettings.activation = .preview; saveOptimizeSettings() }
        note("Optimize stopped.")
    }

    /// The same without telling the helper: done at once when switching off, so that switching on again
    /// before the helper has answered starts from the person's own sliders.
    func takeSlidersBack() {
        if !config.enabled, !optimizeOn, SliderMemory().giveBack(to: &config) { config.automatic = nil }
    }

    /// Puts the manual slider positions back after Optimize (also after a crash during Optimize).
    @discardableResult
    func restoreManualSlidersIfNeeded() -> Bool {
        guard !config.enabled, !optimizeOn, SliderMemory().giveBack(to: &config) else { return false }
        config.automatic = nil
        pushConfigQuietly()
        return true
    }

    /// The person set something: the next request is theirs, not an automatic one. While Optimize
    /// runs its requests stay automatic.
    func byHand() { if !optimizeOn { config.automatic = nil } }

    /// The person's own Low Power Mode threshold, also while Optimize is setting the live one.
    var lowPowerThreshold: Int? { optimizeOn ? SliderMemory().saved?.lowPowerModeAtOrBelow : config.lowPowerModeAtOrBelow }
    func setLowPowerThreshold(_ value: Int?) {
        guard value != lowPowerThreshold else { return }
        guard optimizeOn else { update { $0.lowPowerModeAtOrBelow = value }; return }
        objectWillChange.send()
        SliderMemory().change { $0.lowPowerModeAtOrBelow = value }
    }

    /// A slider was moved by hand while Optimize was running: the person takes over. Their own
    /// sliders come back first, and the moved one then changes only its own value.
    func takeOverFromOptimize() {
        config.automatic = nil
        guard optimizeOn else { return }
        endOptimize()
        SliderMemory().giveBack(to: &config)
        syncUserControls()
        note("You moved a limit yourself — Optimize is off and your manual limits apply.")
    }

    // MARK: pause

    enum PauseKind { case fifteenMinutes, untilUnplugged, untilResumed }
    func pauseOptimize(_ kind: PauseKind) {
        guard optimizeOn else { return }
        switch kind {
        case .fifteenMinutes: pauseUntil = Date().addingTimeInterval(15 * 60); optimizePause = "Paused for 15 minutes"
        case .untilUnplugged: pauseUntilUnplugged = true; optimizePause = "Paused until the charger is unplugged"
        case .untilResumed: optimizePause = "Paused until you resume"
        }
        note("\(optimizePause!). Optimize's temporary changes were released.")
        apply(OptimizeTarget(), reasons: [])
    }
    func resumeOptimize() {
        guard optimizeOn, optimizePause != nil else { return }
        optimizePause = nil; pauseUntil = nil; pauseUntilUnplugged = false
        note("Optimize resumed.")
        optimizeTick(force: true)
    }
    /// The person lets Optimize manage a control again after taking it back.
    func resumeControl(_ c: OptimizeControl) {
        optimizeDropped.remove(c)
        optimizeResuming.insert(c)                  // until the helper has answered with this request
        if c == .brightness { resumeBrightnessField() }
        optimizeApplied = nil
        optimizeTick(force: true, byHand: true)    // this one request is the person's own word
    }

    static let devMode = ProcessInfo.processInfo.environment["PERFLIMITER_DEV"] == "1"
    /// Developer test mode only: lets a test script press Start / Off.
    private func runDevCommand() {
        guard Self.devMode, let cmd = UserDefaults.standard.string(forKey: "devOptimizeCommand") else { return }
        UserDefaults.standard.removeObject(forKey: "devOptimizeCommand")
        switch cmd {
        case "start": startOptimize()
        case "off": setEnabled(false)
        case "pause": pauseOptimize(.untilResumed)
        case "resume": resumeOptimize()
        default: break
        }
    }

    // MARK: the loop

    func optimizeTick(force: Bool = false, byHand: Bool = false) {
        runDevCommand()
        guard optimizeOn, config.enabled, helperReachable else { return }
        if let until = pauseUntil, Date() >= until { resumeOptimize(); return }
        if pauseUntilUnplugged, !battery.onAC { resumeOptimize(); return }

        // A control the person changed by hand leaves Optimize until they resume it.
        for c in Policy.newlyTakenBack((helperStatus?.fields ?? []) + userFields, allowed: optimizeAllowed, dropped: optimizeDropped, resumed: optimizeResuming) {
            optimizeDropped.insert(c)
            note("\(Self.name(c)): you changed it yourself, so Optimize let go of it. Resume it on the Optimize page when you want.")
        }

        var reading = input(allowed: optimizeAllowed.subtracting(optimizeDropped))
        reading.context = policyContext
        let d = policyRecord.evaluate(reading, state: &policyState, config: optimizeSettings.thresholds)
        optimizeDecision = d
        if let a = d.announce { note(a) }
        guard optimizePause == nil else { return }

        var t = OptimizeTarget()
        var reasons: [String] = []
        for a in d.actions {
            guard let v = a.value else { continue }
            switch a.control {
            case .gpuCap: t.gpuLevel = Int(v); reasons.append("GPU limited to \(Int(v)) % (\(a.reason)). Trade-off: \(a.tradeoff)")
            case .lowPowerMode: t.lowPower = true; reasons.append("Low Power Mode on (\(a.reason)). Trade-off: \(a.tradeoff)")
            case .brightness: t.brightness = v; reasons.append("Brightness at most \(Int(v)) % (\(a.reason)). Trade-off: \(a.tradeoff)")
            }
        }
        // Levels that are no longer this target's are set again, except where a person asked for them (plctl).
        if force || t != optimizeApplied || config.automatic == true && !t.isSet(in: config) { apply(t, reasons: reasons, byHand: byHand) }
    }

    private func apply(_ t: OptimizeTarget, reasons: [String], byHand: Bool = false) {
        let was = optimizeApplied
        optimizeApplied = t
        var c = config
        c.linked = false; c.cpuLevel = 100
        c.gpuLevel = t.gpuLevel ?? 100
        c.lowPowerModeAtOrBelow = t.lowPower ? 100 : nil
        // Automatic requests never take back a control the person changed; a Resume click may.
        c.automatic = byHand ? nil : true
        c.ownLevels = nil
        let helperChanged = c != config || was == nil
        config = c
        if helperChanged { applyNow() }
        optimizeBrightness = t.brightness
        syncUserControls()
        if t != was {
            if reasons.isEmpty { if was != nil, was != OptimizeTarget() { note("Optimize released its changes: \(optimizeDecision?.why ?? "")") } }
            else { for r in reasons { note(r) } }
        }
    }

    // MARK: helpers

    static func name(_ c: OptimizeControl) -> String {
        switch c {
        case .gpuCap: return "GPU limit"
        case .brightness: return "Display brightness"
        case .lowPowerMode: return "Low Power Mode"
        }
    }
    func note(_ text: String) {
        optimizeLog.append(CoreEvent(time: Date(), key: nil, text: text))
        logEvent(.mode, (battery.simulated ? "TEST MODE — " : "") + text)
        if optimizeLog.count > 60 { optimizeLog.removeFirst(optimizeLog.count - 60) }
    }
    func openBatterySettings() {
        SystemPage.battery.open()
    }
}
