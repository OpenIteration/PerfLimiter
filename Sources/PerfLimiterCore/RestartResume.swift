// RestartResume.swift: "Resume limits after a normal restart" when the app is running.
//
// At a restart macOS quits the person's apps first and stops the helper afterwards, and a quit
// gives every limit back. So the app says that the Mac is going down, and the helper notes that
// the limits were on before it releases them.

/// The app said macOS announced a restart, shutdown or logout.
public struct PowerOffNotice: Sendable {
    /// Seconds of uptime the announcement counts. A cancelled restart must not turn a later,
    /// ordinary quit into one.
    public static let holdsFor = 120.0
    private var at: Double?
    public init() {}
    public mutating func announce(_ now: Double) { at = now }
    public func holds(_ now: Double) -> Bool { at.map { now >= $0 && now - $0 < Self.holdsFor } ?? false }
}

public enum RestartResume {
    /// The app is gone and the limits are about to be given back: remember that they were on?
    public static func remember(poweringOff: Bool, limitsOn: Bool, resumeAfterRestart: Bool) -> Bool {
        poweringOff && limitsOn && resumeAfterRestart
    }
    /// At helper start. `cleanStop` = the previous helper was stopped normally.
    public static func resume(limitsOn: Bool, remembered: Bool, cleanStop: Bool, resumeAfterRestart: Bool, safeMode: Bool) -> Bool {
        (limitsOn || remembered) && cleanStop && resumeAfterRestart && !safeMode
    }
}

/// "Resume Optimize after a normal restart": off unless chosen. Optimize runs in the app, so the
/// app keeps the mark itself and uses it once, at its next start.
public enum OptimizeResume {
    /// The app is quitting. Only a restart, shutdown or logout that macOS announced counts, so a
    /// crash, a plain Quit and a manual Off (Optimize already ended) leave no mark.
    public static func remember(poweringOff: Bool, optimizeOn: Bool, optedIn: Bool) -> Bool {
        poweringOff && optimizeOn && optedIn
    }
    public static func resume(remembered: Bool, optedIn: Bool, disabled: Bool, helperReady: Bool, restorePending: Bool, manualLimitsOn: Bool) -> Bool {
        remembered && optedIn && !disabled && helperReady && !restorePending && !manualLimitsOn
    }
}
