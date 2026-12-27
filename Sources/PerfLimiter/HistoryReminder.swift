// HistoryReminder.swift — connects the history store and the charge reminder to the app.
import Foundation
import AppKit
import UserNotifications
import PerfLimiterCore
import PerfLimiterShared

extension AppModel {
    /// History is read-only in snapshot and developer test runs, so nothing simulated is ever saved
    /// and two copies of the app never write the same file.
    static let historyWritable = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] == nil && !devMode && !measureMode

    // MARK: history

    func loadHistory() {
        history.retentionDays = historyRetentionDays
        if historyFiles.load(into: history, now: Date()) { historyClock.doubt() }
        eventsSeen = EventsSeen()
    }
    /// Appends what is new. About once an hour what is older than "Keep history for" leaves the memory, and once a
    /// day the file, if it really begins with something that old: that writes all of it anew.
    /// Not while the date has just made a jump: everything would look old (ClockTrust).
    func flushHistory(now: Date = Date(), steady: Double = ClockTrust.steadyNow(), quitting: Bool = false) {
        if historyDeleted { return }          // deleted on the way out: write none again
        if historyClock.trusts(now, steady: steady), !quitting, now.timeIntervalSince(historyPrunedAt) >= 3600 {
            historyPrunedAt = now
            history.prune(now: now)
            if Self.historyWritable, now.timeIntervalSince(historyTrimmedAt) >= 86400, historyFiles.beginsBefore(now.addingTimeInterval(-Double(historyRetentionDays) * 86400)) { trimHistory(now: now); return }
        }
        if Self.historyWritable { historyFiles.flush(history) }
    }
    private func trimHistory(now: Date = Date()) {
        if historyDeleted { return }
        historyTrimmedAt = now; historyPrunedAt = now
        if Self.historyWritable { historyFiles.trim(history, now: now) } else { history.prune(now: now) }
    }

    func record(_ s: TelemetrySample, keepCPUPower: Bool = true) {
        var v: [HistoryMetric: Double] = [.cpuUsage: s.cpuUsage * 100, .gpuUsage: s.gpuUsage * 100]
        if s.quality(of: .gpu) != .unavailable { v[.gpuPower] = s.gpuPowerW }
        if keepCPUPower, let w = s.cpuPowerReading { v[.cpuPower] = w }
        // 0 means "this Mac did not report it" for these three — leave them out instead of storing a false zero.
        if s.systemPowerW > 0 { v[.systemPower] = s.systemPowerW }
        if s.memTotalGB > 0 { v[.memoryUsed] = s.memUsedGB }
        if s.socTempC > 0 { v[.temperature] = s.socTempC }
        if battery.facts.hasBattery, !battery.simulated, !battery.isStale(now: Date()), let p = battery.facts.chargePercent { v[.batteryCharge] = p }
        let limits = config.enabled && !config.wantsOverclock
        v.merge(HistoryMetric.gpuLimit(level: limits ? config.effectiveGPU : nil, capWatts: s.gpuCapW)) { a, _ in a }
        v.merge(HistoryMetric.alsoHeld(cpuLevel: limits ? config.effectiveCPU : nil, appBudgets: apps.budgetCount, fans: s.fanRPM, memoryPressure: s.memTotalGB > 0 ? s.memPressure : nil)) { a, _ in a }
        history.add(HistorySample(time: Date(), values: v, every: readingInterval, estimated: s.cpuPowerEstimated && v[.cpuPower] != nil ? [.cpuPower] : []))
    }

    func logEvent(_ kind: HistoryEvent.Kind, _ text: String, at time: Date = Date()) {
        history.log(HistoryEvent(time: time, kind: kind, text: text))
    }

    /// One note per slider adjustment (not one per step), so "What changed?" shows who moved a limit.
    func noteSliderChange() {
        sliderNoteWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.logEvent(.mode, "Sliders moved in PerfLimiter: CPU \(self.config.cpuLevel) %, GPU \(self.config.effectiveGPU) %" + (self.config.enabled ? "." : " (limits are off, so nothing was applied)."))
            }
        }
        sliderNoteWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    /// Called after every battery reading (about every 15 s): events, the daily health record, the reminder.
    func batteryChanged() {
        let b = battery
        if !b.simulated, b.facts.hasBattery {
            if let was = lastOnAC, was != b.onAC {
                let p = b.facts.chargePercent.map { " at \(Int($0.rounded())) %" } ?? ""
                logEvent(.charger, b.onAC ? "Power adapter connected\(p)." : "Running on battery\(p).")
            }
            lastOnAC = b.onAC
            if officialHealth != nil {
                if let note = history.recordBatteryDay(day: BatteryDay.key(for: Date()), cycles: b.facts.cycleCount, maxCapacityPercent: b.facts.maxCapacityPercent) {
                    batteryNote = note; logEvent(.note, note)
                }
            }
        }
        let th = thermal
        if let was = lastThermal, was != th {
            logEvent(.thermal, th == .nominal ? "macOS reports normal thermal conditions again." : "macOS reports thermal pressure (\(th)). macOS manages cooling; PerfLimiter added no limit for it.")
        }
        lastThermal = th
        // What the writers reported since last time (applied, restored, "you changed …").
        let fresh = eventsSeen.fresh(in: (helperStatus?.events ?? []) + userCoreEvents, now: Date())
        // "Off (…)" from the writers repeats what the app or the helper already noted in plain words.
        for e in fresh where !e.text.hasPrefix("Off (") { logEvent(e.text.hasPrefix("You changed") ? .userOverride : .change, e.text, at: e.time) }
        evaluateReminder()
        evaluatePowerAlerts()
    }

    func setHistoryRetention(_ days: Int) {
        historyRetentionDays = days
        history.retentionDays = days
        trimHistory()                                       // at once: what is no longer wanted goes now
        // Written on its own queue; the size on disk is shown again when that is done.
        historyFiles.whenDone { [weak self] in self?.historyRevision += 1 }
        historyRevision += 1
        replay.forget()                                     // also while its page is not on screen
        frozenHistory = nil
    }
    func purgeHistory() {
        if Self.historyWritable { historyFiles.purge(history) } else { history.purge() }
        historyRevision += 1
        replay.forget()
        frozenHistory = nil                                 // a copy of what was deleted
    }
    func exportHistory() { export("PerfLimiter-history.csv") { [history] in Data(history.exportCSV().utf8) } }
    func exportHistoryJSON() { export("PerfLimiter-history.json") { [history] in history.exportJSON() } }
    private func export(_ name: String, _ data: () -> Data) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        history.prune(now: Date())                          // nothing older than "Keep history for" leaves
        do { try data().write(to: url, options: .atomic); exportNote = "Saved \(url.lastPathComponent)." }
        catch { exportNote = "Could not save the file: \(error.localizedDescription)" }
    }
    var historyStorageLine: String {
        let kb = Double(historyFiles.bytesOnDisk) / 1024
        let size = kb < 1 ? "nothing" : kb < 1024 ? String.localizedStringWithFormat("%.0f KB", kb) : String.localizedStringWithFormat("%.1f MB", kb / 1024)
        return "\(history.storedMinutes) minutes kept · \(size) on disk"
    }

    // MARK: hardware

    /// Its own driver, used only on the probe's queue (a driver keeps state between calls).
    private static let fanReader = FanDriver(bus: SMCFanBus())
    func refreshFans(then: (() -> Void)? = nil) {
        if HelperClient.pictures { refreshFansNow(); then?(); return }
        let started = fanProbe.run({ Self.fanReader.all }) { [weak self] r in
            MainActor.assumeIsolated {
                if case .value(let f) = r, let self { self.fansReadAt = Date(); if f != self.fans { self.fans = f }; self.lookForForeignFans() }
                then?()
            }
        }
        if !started { then?() }
    }
    /// For the self-checks, which compare what they asked for with what is read straight after.
    func refreshFansNow() {
        let f = Fans.driver.all; fansReadAt = Date()
        if f != fans { fans = f }
    }
    func refreshHardware() {
        refreshFans { [weak self] in
            guard let self else { return }
            let screens = HardwareInventory.screens(), chip = self.chip, fans = self.fans
            if HelperClient.pictures { self.hardware = HardwareInventory.scan(chip: chip, fans: fans, screens: screens); return }
            self.hardwareProbe.run({ HardwareInventory.scan(chip: chip, fans: fans, screens: screens) }) { [weak self] r in
                MainActor.assumeIsolated { if case .value(let h) = r { self?.hardware = h } }
            }
        }
    }
    // MARK: fan speed
    //
    // Auto = macOS manages the fans (nothing is sent). Custom = a fixed speed, either one for
    // every fan (`config.fanRPM`) or one per fan (`config.fanRPMs`). The fans are their own
    // control: Custom holds the speed with or without "Limit performance". The helper checks the
    // temperature first and hands the fans back by itself; none of that depends on this code.

    var fanCustom: Bool { config.wantsFixedFans }
    /// The installed helper holds a fixed fan speed also while the CPU and GPU limits are off.
    /// (An older helper holds it only while "Limit performance" is on.)
    var fansAloneAvailable: Bool { helperStatus?.fansAlone == true }
    var fanPerFan: Bool { !(config.fanRPMs ?? []).isEmpty }
    /// The installed helper can hold a different speed on each fan.
    var fanPerFanAvailable: Bool { fans.count > 1 && helperStatus?.perFanSpeeds == true }
    /// The range every fan can do (highest minimum … lowest maximum).
    var fanCommonRange: ClosedRange<Double>? {
        guard let lo = fans.map(\.minRPM).max(), let hi = fans.map(\.maxRPM).min(), hi > lo else { return nil }
        return lo.rounded(.up)...hi.rounded(.down)
    }
    private static func step50(_ v: Double, in r: ClosedRange<Double>) -> Int {
        Int(min(r.upperBound, max(r.lowerBound, (v / 50).rounded() * 50)))
    }
    private var fanMiddle: Int { fanCommonRange.map { Self.step50(($0.lowerBound + $0.upperBound) / 2, in: $0) } ?? 0 }

    /// What each fan is called, in the Mac's fan order, and whether that naming is certain.
    var fanNaming: (names: [String], confirmed: Bool) {
        let reported = fanControllerNames
        var n = FanNames.names(controller: fans.indices.map { $0 < reported.count ? reported[$0] : nil }, laptop: battery.facts.hasBattery)
        if fanSidesSwapped, !n.confirmed, n.names.count == 2 { n.names.reverse() }
        return n
    }
    /// The fans in the order they are shown: left before right, also when the sides are swapped.
    var fansInDisplayOrder: [FanInfo] {
        fanSidesSwapped && !fanNaming.confirmed && fans.count == 2 ? fans.reversed() : fans
    }
    func fanName(_ index: Int) -> String {
        let n = fanNaming.names
        return index < n.count ? n[index] : "Fan \(index + 1)"
    }

    /// The speed asked for fan `index` (nil while macOS manages the fans).
    func fanRequested(_ index: Int) -> Int? {
        if let each = config.fanRPMs, index < each.count { return each[index] }
        return config.fanRPM
    }

    /// Auto ⇄ Custom. Custom starts from the speeds used last, or the middle of the range.
    func setFanCustom(_ on: Bool) {
        guard on != fanCustom else { return }
        guard on else { commitFans(one: nil, each: nil); return }
        let last = (UserDefaults.standard.array(forKey: "fan.lastSpeeds") as? [Int]) ?? []
        if last.count == fans.count, last.count > 1, Set(last).count > 1, fanPerFanAvailable { setFanSpeeds(last) }
        else { setFanRPM(last.first ?? fanMiddle) }
    }

    /// One speed for every fan; nil = macOS manages the fans.
    func setFanRPM(_ requested: Int?) {
        guard let r = requested else { commitFans(one: nil, each: nil); return }
        guard mayUse(.fans) else { return }
        // Never ask for more or less than every fan can do.
        commitFans(one: fanCommonRange.map { Self.step50(Double(r), in: $0) } ?? r, each: nil)
    }

    /// One speed per fan, each kept inside that fan's own range.
    func setFanSpeeds(_ requested: [Int]) {
        guard requested.count == fans.count, fanPerFanAvailable, mayUse(.fans) else { return }
        let each = zip(requested, fans).map { r, f in Self.step50(Double(r), in: f.minRPM.rounded(.up)...f.maxRPM.rounded(.down)) }
        commitFans(one: nil, each: each)
    }
    func setFanSpeed(_ index: Int, _ rpm: Int) {
        var each = fans.indices.map { fanRequested($0) ?? fanMiddle }
        guard index < each.count else { return }
        each[index] = rpm
        setFanSpeeds(each)
    }
    /// "Set each fan separately" on or off, keeping the speed that is set now.
    func setFanPerFan(_ on: Bool) {
        guard fanCustom, on != fanPerFan else { return }
        if on { setFanSpeeds(fans.indices.map { _ in config.fanRPM ?? fanMiddle }) }
        else { setFanRPM(config.fanRPMs?.max() ?? fanMiddle) }       // the faster of the two: never less cooling than before
    }

    private func commitFans(one: Int?, each: [Int]?) {
        guard one != config.fanRPM || each != config.fanRPMs else { return }
        let wasCustom = fanCustom
        calibrationGivesWay()
        byHand()
        config.fanRPM = one; config.fanRPMs = each
        // The newest choice made by hand is the one that stays after Sustained performance.
        if overclockOn { fansBeforeOverclock = (one, each) }
        if !overclockOn, let keep = each ?? one.map({ [$0] }) { UserDefaults.standard.set(keep, forKey: "fan.lastSpeeds") }
        if !config.enabled, !overclockOn, !fansAloneAvailable { pushConfigQuietly() }         // older helper: stored until the limits are on
        else { sendHeld(alreadyHeld: wasCustom || gpuMemoryCustom) }
        // One note per adjustment, not one per slider step.
        sliderNoteWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let tail = self.config.enabled || self.fansAloneAvailable ? "." : " (saved; applies when Limit performance is on)."
                if let each = self.config.fanRPMs, !each.isEmpty {
                    self.logEvent(.mode, "Fan speeds set to " + each.enumerated().map { "\(self.fanName($0.offset)) \($0.element) rpm" }.joined(separator: ", ") + tail)
                } else if let one = self.config.fanRPM {
                    self.logEvent(.mode, "Fixed fan speed set to \(one) rpm" + tail)
                } else {
                    self.logEvent(.mode, "Fans handed back to macOS.")
                }
            }
        }
        sliderNoteWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    /// Something is held by itself, without the limits: the fans, the GPU memory, or both.
    var heldAlone: Bool { fanCustom && fansAloneAvailable || gpuMemoryCustom }

    /// Sends a change of the fans or the GPU memory by the shortest way that fits.
    func sendHeld(alreadyHeld: Bool) {
        if config.enabled || overclockOn { scheduleApply() }        // that session carries them too
        else if !heldAlone { releaseHeldAlone() }                   // nothing left to hold
        else if alreadyHeld, config.session != nil, !fanSessionStarting { scheduleApply() }
        else { startHeldAlone() }
    }

    /// Custom chosen while "Limit performance" is off: the fans or the GPU memory get a session of their own.
    private func startHeldAlone() {
        guard helperReachable else { config.clearHeldRequests(); return }
        guard !fanSessionStarting else { return }               // the request under way sends the newest speeds
        fanSessionStarting = true
        applying = true
        helper.beginSession(minutes: 2) { [weak self] gen in
            guard let self else { return }
            self.fanSessionStarting = false
            // Auto or "Limit performance" was chosen meanwhile: that choice already did its own work.
            guard gen != 0, self.heldAlone, !self.config.enabled else {
                self.applying = false
                if gen == 0 { self.config.clearHeldRequests() }
                self.refreshStatus(); return
            }
            self.config.session = gen
            self.applyNow()
        }
    }
    /// Auto chosen and nothing else is held: give everything back and end the session.
    private func releaseHeldAlone() {
        applyWork?.cancel(); applyWork = nil
        let session = config.session
        config.session = nil
        guard helperReachable else { stops.owed = OwedStop(session: session); return }
        applying = true
        releaseMacControls { [weak self] s in
            guard let self else { return }
            self.applying = false
            if let s { self.helperStatus = s } else { self.stops.owed = OwedStop(session: session) }
        }
    }
    /// The speed just chosen crossed with the fans going back to macOS, so the helper left it out.
    private var fanChoiceLeftOut: Bool { !fanCustom && !applying && helperReachable && helperStatus?.rejected == LimitConfig.staleFans }
    /// Called with every reading of the fans. Two readings, 3 seconds apart, so that a hand-back that has only just
    /// ended is not taken for another program.
    func lookForForeignFans() {
        let ours = fanCustom || applying || checking || !helperReachable || helperStatus?.config.wantsFixedFans != false || !fanFields.isEmpty
        let n = !ours && fans.contains(where: \.isManual) ? min(foreignFanReads + 1, 2) : 0
        if n != foreignFanReads { foreignFanReads = n }
    }
    /// What the helper holds, or still has to give back.
    private var fanFields: [FieldStatus] { (helperStatus?.fields ?? []).filter { $0.key.field == "fan.speed" && ($0.state == .applied || $0.state == .restorePending) } }

    /// One sentence on what the fans are doing right now. Never "held" unless the helper read it back.
    var fanStateLine: String { fanState.text }
    var fanStateNeedsAttention: Bool { fanState.warn }
    private var fanState: (text: String, warn: Bool) {
        if fanChoiceLeftOut { return (LimitConfig.staleFans, true) }
        // Auto was just chosen: the hand-back takes two or three seconds and is not claimed early.
        if !fanCustom, applying, fans.contains(where: \.isManual) { return ("Handing the fans back to macOS…", false) }
        // Also with Auto chosen: the helper ends the request at once and still owes the hand-back.
        let pending = fanFields.contains { $0.state == .restorePending }
        if pending, !fanCustom { return (Self.fansOwed, true) }
        return fanCustom ? customFanState(pending: pending) : autoFanState
    }
    private static let fansOwed = "The fans have not been handed back yet — see \"What's being applied\" to retry."
    private var autoFanState: (text: String, warn: Bool) {
        if foreignFanReads > 1 { return ("The fans are held at a fixed speed, and not by PerfLimiter.", true) }
        let line = "macOS manages the fans."
        // The helper ends a request it holds back, so the choice is on Auto again when this is read.
        guard let why = helperStatus?.heldBack else { return (line, false) }
        return (line + " A fixed speed is not possible now. " + why, helperStatus?.rejected == why)
    }
    private func customFanState(pending: Bool) -> (text: String, warn: Bool) {
        if !config.enabled, !fansAloneAvailable { return ("Saved, but not applied: with this helper version the fans are held only while \"Limit performance\" is on. Update the helper to use the fans by themselves.", true) }
        let fields = (helperStatus?.fields ?? []).filter { $0.key.field == "fan.speed" }
        if fields.contains(where: { $0.state == .userOverride }) { return ("Something else changed the fans, so PerfLimiter let go of them.", true) }
        if pending { return (Self.fansOwed, true) }
        if !fields.isEmpty, fields.allSatisfy({ $0.state == .applied }) { return (helperReachable ? "Fixed speed is being held." : "A fixed speed was held when the helper last answered.", false) }
        if let why = helperStatus?.heldBack { return (why, true) }
        if applying || fans.contains(where: \.isManual) { return ("Applying… (macOS needs about 10 seconds to let go of the fans)", true) }
        return ("Not held right now: the fixed speed was not accepted (chip too warm, or the fan controller refused). macOS manages the fans.", true)
    }

    // MARK: charge reminder

    var reminderConfig: ChargeReminderConfig { ChargeReminderConfig(enabled: chargeReminderOn, target: chargeReminderTarget) }

    /// Switched by the person in Settings. Turning it on asks macOS for permission to notify.
    func setChargeReminder(_ on: Bool) {
        chargeReminderOn = on
        if on { ReminderNotifier.shared.request { [weak self] s in self?.notificationStatus = s } }
        evaluateReminder()
    }
    func evaluateReminder() {
        var st = reminderState
        let text = ChargeReminder.evaluate(percent: battery.facts.hasBattery ? battery.facts.chargePercent : nil, onAC: battery.onAC,
                                           time: Date().timeIntervalSince1970, config: reminderConfig, state: &st)
        if st != reminderState { reminderState = st }
        if !st.showing, reminderText != nil { reminderText = nil }
        guard var text else { return }
        if battery.simulated { text = "TEST MODE (simulated level) — " + text }
        reminderText = text
        logEvent(.reminder, text)
        if Self.devMode { FileHandle.standardError.write(Data("DEV reminder fired: \(text)\n".utf8)) }
        if !battery.simulated { ReminderNotifier.shared.post(text) }
    }
    func snoozeReminder(_ minutes: Double = 30) {
        ChargeReminder.snooze(minutes: minutes, time: Date().timeIntervalSince1970, state: &reminderState)
        reminderText = nil
        logEvent(.reminder, "Charge reminder snoozed for \(Int(minutes)) minutes.")
    }
    func dismissReminder() {
        ChargeReminder.dismiss(state: &reminderState)
        reminderText = nil
    }
    var reminderStatusLine: String {
        ChargeReminder.status(percent: battery.facts.hasBattery ? battery.facts.chargePercent : nil, onAC: battery.onAC,
                              time: Date().timeIntervalSince1970, config: reminderConfig, state: reminderState)
    }
    func refreshNotificationStatus() { ReminderNotifier.shared.status { [weak self] s in self?.notificationStatus = s } }
}

/// macOS notifications for the reminder. Permission is asked only when the person switches the
/// reminder on. Without permission the reminder still appears inside PerfLimiter's menu-bar panel.
final class ReminderNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderNotifier()
    /// The notification system needs a real app bundle; a bare test binary has none.
    static let available = Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app")
        && ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] == nil && !AppModel.measureMode

    func setUp() {
        guard Self.available else { return }
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        let snooze = UNNotificationAction(identifier: "snooze", title: "Snooze 30 min", options: [])
        c.setNotificationCategories([UNNotificationCategory(identifier: "charge", actions: [snooze], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "memory", actions: [UNNotificationAction(identifier: "view", title: "View app", options: [.foreground]), snooze, UNNotificationAction(identifier: "edit", title: "Edit threshold", options: [.foreground])],
                                   intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: "An app is above its memory alert.", options: [])])
    }
    private static func words(_ s: UNAuthorizationStatus) -> String {
        switch s {
        case .authorized, .provisional: return "allowed"
        case .denied: return "off"
        default: return "notAsked"
        }
    }
    func status(_ done: @escaping @MainActor (String) -> Void) {
        guard Self.available else { DispatchQueue.main.async { MainActor.assumeIsolated { done("unavailable") } }; return }
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let w = Self.words(s.authorizationStatus)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(w) } }
        }
    }
    func request(_ done: @escaping @MainActor (String) -> Void) {
        guard Self.available else { status(done); return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in self.status(done) }
    }
    func post(_ text: String) {
        guard Self.available else { return }
        let c = UNUserNotificationCenter.current()
        c.getNotificationSettings { s in
            guard s.authorizationStatus == .authorized || s.authorizationStatus == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = "Charge reminder"
            content.body = text
            content.categoryIdentifier = "charge"
            c.add(UNNotificationRequest(identifier: "charge-reminder", content: content, trigger: nil))
        }
    }
    /// A battery or memory note. It has no buttons, and a new one of the same kind replaces the old.
    func post(note text: String, title: String, id: String) {
        guard Self.available else { return }
        let c = UNUserNotificationCenter.current(), content = UNMutableNotificationContent()
        content.title = title; content.body = text
        c.getNotificationSettings { s in
            guard s.authorizationStatus == .authorized || s.authorizationStatus == .provisional else { return }
            c.add(UNNotificationRequest(identifier: "note-" + id, content: content, trigger: nil))
        }
    }
    /// One per episode; macOS hides the app's name while previews are hidden.
    func postMemory(_ w: MemoryWarning) {
        guard Self.available else { return }
        let c = UNUserNotificationCenter.current(), content = UNMutableNotificationContent()
        content.title = "Memory alert"; content.body = "\(w.name) is above \(AppText.megabytes(w.limit)). macOS still manages its memory."; content.categoryIdentifier = "memory"
        content.userInfo = ["app": w.id.description]
        c.getNotificationSettings { s in
            guard s.authorizationStatus == .authorized || s.authorizationStatus == .provisional else { return }
            c.add(UNNotificationRequest(identifier: "memory-\(w.id)", content: content, trigger: nil))
        }
    }
    // Show the banner even while PerfLimiter's own panel is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.identifier.hasPrefix("note-") { completionHandler(); return }
        let snooze = response.actionIdentifier == "snooze"
        if let key = response.notification.request.content.userInfo["app"] as? String {
            let action = response.actionIdentifier
            DispatchQueue.main.async { MainActor.assumeIsolated {
                let apps = Shared.model.apps; guard action != UNNotificationDismissActionIdentifier, let id = apps.warnedID(key) else { return }
                if snooze { apps.snooze(id) } else { apps.openWindow(id) }
            } }
            completionHandler(); return
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { if snooze { Shared.model.snoozeReminder() } else { Shared.model.dismissReminder() } } }
        completionHandler()
    }
}
