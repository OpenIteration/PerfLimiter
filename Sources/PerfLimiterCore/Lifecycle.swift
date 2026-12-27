// Lifecycle.swift: what the helper does with the limits when it starts, stops and loses the app.
// Engine.swift calls these, and the tests drive the same code with pretend hardware.
import Foundation

/// What is remembered about a restart that is under way.
public struct RestartMark: Codable, Equatable, Sendable {
    /// macOS said a restart or shutdown is under way.
    public var announcedAt: Date?
    /// The app was quit as part of it while limits were on: they come back at the next start.
    public var quitAt: Date?
    /// Controls the person had switched off or taken back when the limits were kept for the next start.
    public var choices: ControlChoices?
    public init() {}
}

/// The part of the helper's saved state that decides whether limits come back.
public struct LifecycleState: Equatable, Sendable {
    public var limitsOn: Bool
    /// "Resume limits after a normal restart".
    public var resumeChosen: Bool
    public var safeMode: Bool
    /// The previous helper stopped normally.
    public var cleanStop: Bool
    public var restart: RestartMark
    public init(limitsOn: Bool = false, resumeChosen: Bool = false, safeMode: Bool = false, cleanStop: Bool = false,
                restart: RestartMark = RestartMark()) {
        self.limitsOn = limitsOn; self.resumeChosen = resumeChosen; self.safeMode = safeMode
        self.cleanStop = cleanStop; self.restart = restart
    }
}

public enum HelperLifecycle {
    /// Names macOS's loginwindow holds for a restart and a shutdown. That they arrive before it
    /// quits apps is expected, not yet seen: it takes a real restart. Names under
    /// `com.apple.system.` are reserved for root processes (notify(3)). A log out is not listed:
    /// the helper keeps running then, so there is nothing to resume.
    public static let restartNotifications = ["com.apple.system.loginwindow.restartinitiated",
                                              "com.apple.system.loginwindow.shutdownInitiated"]
    public static let cancelNotifications = ["com.apple.system.loginwindow.logoutcancelled"]
    /// How long an announcement covers an app quit, and such a quit a helper stop. A restart that
    /// was called off without a cancel notice runs out after this.
    public static let restartWindow: TimeInterval = 180

    private static func recent(_ d: Date?, _ now: Date) -> Bool {
        guard let d else { return false }
        return (0...restartWindow).contains(now.timeIntervalSince(d))
    }
    public static func restartAnnounced(_ m: inout RestartMark, now: Date) { m.announcedAt = now }
    public static func restartCancelled(_ m: inout RestartMark) { m = RestartMark() }
    /// Someone is using PerfLimiter again (a request, Off, a new app connection): an earlier
    /// restart quit no longer says anything.
    public static func forgetQuit(_ m: inout RestartMark) { m.quitAt = nil; m.choices = nil }

    /// Helper start. Old changes are reconciled first; `token` is set when the limits come back.
    public static func start(_ s: inout LifecycleState, core: ControlCoordinator) -> (report: RestoreReport, token: SessionToken?) {
        let resume = RestartResume.resume(limitsOn: s.limitsOn, remembered: s.restart.quitAt != nil, cleanStop: s.cleanStop,
                                          resumeAfterRestart: s.resumeChosen, safeMode: s.safeMode)
        let choices = s.restart.choices
        s.restart = RestartMark()                    // whatever was said before this start is over
        s.cleanStop = false
        let report = core.start(adopt: resume)
        let token = resume && report.clean ? core.beginSession(automatic: true) : nil
        if token != nil, let choices { core.adopt(choices) }
        s.limitsOn = token != nil
        return (report, token)
    }

    /// Resumed limits belong to the person who switched them on. Without a saved owner nothing is
    /// resumed, or whoever logged in first after the restart would get them. Call before `start`.
    public static func resumeOwner(_ s: inout LifecycleState, saved: UInt32?) -> UInt32? {
        if saved == nil { s.limitsOn = false; forgetQuit(&s.restart) }
        return saved
    }

    /// A helper that died while it was taking the fans may have left the controller's unlock open
    /// with no fan forced yet. Reconciling the journal then finds nothing to give back, so any fan
    /// record, an intent too, has the fans handed back first. Call before `start` and `recover`.
    public static func handBackInterruptedFans(_ store: JournalStore, handBack: () -> Void) {
        // A record that cannot be read may name a fan as well, and a fan is never left forced on a guess.
        do { if let file = try store.load(), file.records.contains(where: { $0.key.field == "fan.speed" }) { handBack() } }
        catch { handBack() }
    }

    /// A record that cannot be read may name a GPU limit too. Lifting it needs no saved value, so it is
    /// done at once instead of leaving a slow GPU that nothing explains. Call it with the one above.
    public static func liftUnrecordedGPULimit(_ store: JournalStore, lift: () -> Void) {
        do { _ = try store.load() } catch { lift() }
    }

    /// Whether an app that left is dealt with by `appQuit`. `ends`: the limits end with it (AppSessions).
    /// With the limits off nobody owns them, and an unfinished restore is tried again whoever quits:
    /// that only gives settings back.
    public static func quitMatters(ends: Bool, clean: Bool, mode: ControlCoordinator.Mode) -> Bool {
        ends || (clean && mode == .recoveryPending)
    }

    /// The last app connection ended. `release` gives everything back. nil = nothing was held.
    /// With the limits off already, a quit tries once more what could not be given back then.
    /// `poweringOff` is the app's own notice (RestartResume.swift); the loginwindow notices
    /// recorded in the mark count as well.
    public static func appQuit(_ s: inout LifecycleState, core: ControlCoordinator, clean: Bool, automatic: Bool,
                               poweringOff: Bool = false, now: Date,
                               release: () -> RestoreReport) -> RestoreReport? {
        guard core.mode == .managing else { return core.mode == .recoveryPending ? core.retryPending() : nil }
        // Quitting by hand ends the limits for good. A quit that macOS asked for keeps them for a
        // helper start that follows soon (the app's notice also comes at a log out, so a restart
        // right after one counts): never after a crash, never Optimize's temporary levels, and
        // never when something could not be restored.
        let forRestart = RestartResume.remember(poweringOff: poweringOff || recent(s.restart.announcedAt, now),
                                                limitsOn: s.limitsOn, resumeAfterRestart: s.resumeChosen)
            && clean && !automatic && !s.safeMode
        s.limitsOn = false
        let choices = core.choices                   // giving everything back forgets them
        let report = release()
        s.restart.quitAt = forRestart && report.clean ? now : nil
        s.restart.choices = s.restart.quitAt != nil ? choices : nil
        return report
    }

    /// The helper process is stopping: shutdown, update, restart command or uninstall
    /// (`persistDisabled`). Returns the report when everything was turned off, nil when the
    /// persistent settings stay journaled for the next start (then `releaseLive` ran).
    public static func stop(_ s: inout LifecycleState, core: ControlCoordinator, persistDisabled: Bool, now: Date,
                            releaseLive: () -> Void) -> RestoreReport? {
        let keep = !persistDisabled && s.limitsOn && s.resumeChosen && core.mode == .managing
        if persistDisabled || !s.resumeChosen || !recent(s.restart.quitAt, now) { forgetQuit(&s.restart) }
        var report: RestoreReport?
        if keep {
            s.restart.choices = core.choices
            releaseLive()
        } else {
            report = core.turnOff(reason: persistDisabled ? "uninstall" : "helper stopping", to: persistDisabled ? .disabled : .monitoring)
            s.limitsOn = false
        }
        s.cleanStop = !persistDisabled
        return report
    }

    /// The uninstaller's `--recover`: undo every journaled change that is still ours.
    public static func recover(core: ControlCoordinator) -> RestoreReport {
        core.start()
        return core.turnOff(reason: "--recover", to: .disabled)
    }

    /// Exit status of `--recover`. The uninstaller removes files only on `done`.
    public enum RecoverStatus: Int32, Sendable {
        case done = 0
        /// Something is still changed or still paused, and it is on record: Retry can finish it.
        case notRestored = 3
        /// A record cannot be read, so what may still be changed is not known. Retry cannot repair it.
        case unreadableRecord = 4
    }
    public static func recoverStatus(owned: Int, journalReadable: Bool, stuckProcesses: Int, processRecordReadable: Bool) -> RecoverStatus {
        if owned > 0 || stuckProcesses > 0 { return .notRestored }
        return journalReadable && processRecordReadable ? .done : .unreadableRecord
    }
}
