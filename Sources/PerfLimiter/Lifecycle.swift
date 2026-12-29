// Lifecycle.swift — the login item, "Restore everything", and Disable or Uninstall.
import AppKit
import PerfLimiterShared

extension AppModel {
    // MARK: open at login

    var loginItem: LoginItem { LoginItem(service: loginService, defaults: .standard) }

    /// The person may change it in System Settings, so it is read again whenever a window opens.
    func refreshLoginStatus() {
        let s = loginService.status
        if s != loginStatus { loginStatus = s }
        // Allowed in System Settings meanwhile: the question is answered.
        if askAboutLogin, s.registered { loginAnswered() }
    }

    /// The first-run card asks no longer, wherever the answer was given.
    func loginAnswered() {
        askAboutLogin = false
        if onboarding == .login { onboarding = .controls }
    }

    /// The first-run card and the switch in Settings.
    func setLaunchAtLogin(_ on: Bool) {
        if HelperClient.readOnly { return }       // a picture or measuring run changes nothing
        do { try loginItem.set(open: on); loginNote = nil; loginAnswered() }
        catch { loginNote = "macOS did not accept this: \(error.localizedDescription)" }
        loginStatus = loginService.status
    }

    func skipLoginChoice() {
        if HelperClient.readOnly { return }
        loginItem.skip(); askAboutLogin = false; loginNote = nil
    }

    // MARK: restore

    /// Hands back everything PerfLimiter holds and keeps it running. Preferences stay.
    func restoreEverything(_ done: ((RestoreResult) -> Void)? = nil) {
        func finish(_ r: RestoreResult) { stops.result = r; restoreNote = r.line; done?(r) }
        // A measurement never comes first. The check of this Mac ends its load now and itself a moment
        // later; what it still sends belongs to the session that is over by then.
        deviceCheck.stop()
        dropCalibration()
        let session = config.session
        applyWork?.cancel(); applyWork = nil
        trials.abandon()
        goals.abandon(.released)
        profiles.abandon()
        overclockAsking = false; activationAsking = false; extraBrightness.asking = false; extraBrightness.stop()
        if UserDefaults.standard.bool(forKey: "assistant.on") { assistant.everythingRestored() }
        endOptimize()
        endKeepAwake(.released)
        forgetOverclock()
        apps.releaseAllBudgets()
        config.enabled = false; config.session = nil; config.automatic = nil
        config.clearHeldRequests()
        takeSlidersBack()
        restoreUserControls(reason: "restore")
        logEvent(.mode, "Restore everything was pressed.")
        let mine = userFields.filter { $0.state == .restorePending }.map(\.title)
        guard helperInstalled else { finish(mine.isEmpty ? .noHelper : .pending(mine)); return }
        applying = true
        switchings += 1
        let asked = switchings
        restoreNote = "Restoring…"
        helper.releaseAll { [weak self] s in
            guard let self else { return }
            // Switched on again meanwhile: only the result is told, and the newer choice stays.
            let newest = self.switchings == asked
            if newest { self.applying = false }
            guard let s else { if newest { self.stops.owed = OwedStop(session: session, everything: true) }; finish(mine.isEmpty ? .helperSilent : .pending(mine)); return }
            self.helperStatus = s
            if newest, !self.restoreManualSlidersIfNeeded() { self.pushConfigQuietly() }
            let pending = s.restorePending.map(\.title) + mine
            finish(!pending.isEmpty ? .pending(pending) : s.recordUnreadable == true ? .recordUnreadable : .restored)
        }
    }

    // MARK: disable and uninstall

    func performRemoval() {
        guard let choices = removal, !removalBusy else { return }
        if checking || calibrating || installing { removalNote = "Wait until the running task is finished."; return }
        if HelperClient.readOnly { return }
        removalBusy = true
        removalNote = "Restoring…"
        setOptimizeActivation(.disabled)        // saved before anything is restored or removed
        let steps = RemovalSteps(
            restore: { [weak self] done in self?.restoreEverything { done($0) } },
            helperInstalled: { HelperInstaller.isInstalled },
            removeHelper: { [weak self] done in
                self?.removalNote = "Waiting for administrator approval…"
                self?.installing = true
                HelperInstaller.uninstall { ok, out in
                    self?.installing = false
                    self?.helperInstalled = HelperInstaller.isInstalled
                    if ok { self?.helperReachable = false; self?.helperStatus = nil }
                    done(ok, out)
                }
            },
            removeLogin: { [weak self] in try self?.loginItem.set(open: false) },
            deleteHistory: { [weak self] in self?.deleteHistoryForGood() },
            removeSettings: { [weak self] in self?.removeSettingsForGood() })
        steps.run(choices) { [weak self] result in
            guard let self else { return }
            self.removalBusy = false
            self.loginStatus = self.loginService.status
            guard result == .done else { self.removalNote = result.line; return }
            // Monitoring, alerts and reminders live in this process: they end with it.
            self.stopMonitoring()
            if choices.uninstall { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
            NSApp.terminate(nil)
        }
    }

    /// Remove the saved settings now, and once more as the last thing before the app quits, so
    /// that nothing written on the way out stays behind.
    func removeSettingsForGood() {
        settingsRemoved = true
        removeSavedSettings()
    }
    func removeSavedSettings() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PerfLimiter")
        let domain = Bundle.main.bundleIdentifier
        let days = historyDeleted ? nil : historyRetentionDays
        SettingsRemoval(directory: support, removePreferences: {
            if let domain { SettingsRemoval.clear(.standard, domain: domain, keepingHistoryFor: days) }
        }).run()
    }

    /// Delete the history and write none again before the app quits.
    func deleteHistoryForGood() {
        purgeHistory()
        historyDeleted = true
    }
}
