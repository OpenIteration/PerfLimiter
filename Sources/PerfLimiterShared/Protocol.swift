// Protocol.swift — the contract between PerfLimiter.app / plctl and the root helper.
import Foundation
@_exported import PerfLimiterCore

public enum PL {
    public static let helperLabel = "com.perflimiter.helper"
    public static let machService = "com.perflimiter.helper"
    public static let appBundleID = "com.perflimiter.app"
    public static let ctlIdentifier = "com.perflimiter.plctl"
    public static let helperVersion = "2.8.0"
    public static let helperPath = "/Library/PrivilegedHelperTools/com.perflimiter.helper"
    public static let daemonPlistPath = "/Library/LaunchDaemons/com.perflimiter.helper.plist"
    public static let stateDir = "/Library/Application Support/PerfLimiter"
    public static let statePath = stateDir + "/state.json"
    /// Write-ahead record of every system change the helper owns (root only).
    public static let journalPath = stateDir + "/journal.json"
    public static let logPath = "/Library/Logs/PerfLimiter-helper.log"
    /// The allowed levels: 0, 10, … 100.
    public static let levels = Array(stride(from: 0, through: 100, by: 10))
}

/// What happens to active limits when the app goes away.
public enum AppExitPolicy: String, Codable, Sendable, CaseIterable {
    case keep       // limits stay (and come back after a reboot)
    case release    // limits are removed
}

/// The user's requested limits. Stored by the helper at PL.statePath so it survives reboot.
public struct LimitConfig: Codable, Sendable, Equatable {
    /// false = "Let macOS manage": nothing is applied, everything restored.
    public var enabled: Bool = false
    public var linked: Bool = false
    public var cpuLevel: Int = 100      // 0...100 step 10
    public var gpuLevel: Int = 100
    /// GPU power that counts as "100 %". Starts as an estimate from the GPU core count
    /// (≈ 68 W on a 40-core M4 Max); Calibrate measures the real value.
    public var gpuReferenceWatts: Double = ChipInfo.current.estimatedGPUPeakWatts
    /// Lowest GPU cap the helper will ever set (keeps the desktop responsive at 0 %).
    public var gpuFloorWatts: Double = 1
    /// Also switch macOS Low Power Mode on when the CPU level is ≤ this value (nil = never).
    public var lowPowerModeAtOrBelow: Int? = 50
    /// Duty-cycle (pause/resume) heavy apps so their CPU time matches the level.
    public var dutyCycleEnabled: Bool = true
    /// Throttled apps are also confined to the efficiency cores when CPU ≤ this level.
    public var efficiencyCoresAtOrBelow: Int = 30
    /// Extra process names that must never be paused.
    public var excludedApps: [String] = []
    public var onAppQuit: AppExitPolicy = .keep
    /// On an app crash (connection lost without a goodbye) limits are always released
    /// unless this is true.
    public var keepOnAppCrash: Bool = false
    /// The management session this request belongs to (from `beginSession`). A request with an
    /// old number is ignored: Off ends the session, so nothing sent before Off can apply after it.
    public var session: UInt64? = nil
    /// "Resume after a normal restart". Off unless the person switches it on.
    public var resumeAfterRestart: Bool? = nil
    /// True when Optimize (not a person's hand) sent this request. An automatic request never
    /// takes back a control the person changed themselves.
    public var automatic: Bool? = nil
    /// Set by Settings → Check: "running" while it measures (nothing is held back from the check
    /// itself), "passed" once it did, which records this macOS build in the helper (OSGate).
    public var check: String? = nil
    /// How many times the helper had taken the fans back (sleep, heat) when this request was made.
    /// The helper reports the number and a client echoes it; a fan speed asked for with an older
    /// number is left out. nil from a client that has not read a status.
    public var fanHandBacks: Int? = nil
    /// True when an automatic request only puts the person's own setting back, so that it still
    /// counts as theirs for "Resume limits after a normal restart".
    public var ownLevels: Bool? = nil
    /// Fixed fan speed in RPM for every fan (nil = macOS manages the fans).
    /// A helper that reports `fansAlone` holds it also while `enabled` is false: the fans are
    /// their own control. Such a request needs a session like any other, and the helper removes
    /// it whenever it gives the fans back, so a stored config never starts the fans by itself.
    public var fanRPM: Int? = nil
    /// One fixed speed per fan, in the Mac's fan order. Used instead of `fanRPM` when set.
    /// Needs a helper that reports `perFanSpeeds`; an older helper ignores it.
    public var fanRPMs: [Int]? = nil
    /// "Overclock": High Power Mode where macOS offers it, otherwise Low Power Mode off. The CPU and
    /// GPU limits are ignored while it is on. The full fan speed is asked for with `fanRPM(s)`.
    /// It is not a real overclock: clocks and power stay inside Apple's own limits. Like a fixed
    /// fan speed it needs a session and is never started from a stored setting.
    public var overclock: Bool? = nil
    /// How much memory the GPU may use, in MB (nil = macOS decides). Its own control: it is held with
    /// or without the limits and Overclock by a helper that reports `gpuMemoryRange`, and always kept
    /// inside that range. Like the fans it needs a session and never comes back from a stored setting.
    public var gpuMemoryMB: Int? = nil
    public init() {}

    public var wantsOverclock: Bool { overclock == true }
    /// Levels of a moment (Optimize, a profile), which a restart does not bring back.
    public var temporaryLevels: Bool { automatic == true && ownLevels != true }
    /// What the person is told when that happened to their request.
    public static let staleFans = "The fans had just gone back to macOS. Choose the speed again."
    /// Drops a fan speed that was asked for before the latest hand-back: it comes back only when a
    /// person chooses it again. Everything else stays asked for. True when something was dropped.
    public mutating func dropStaleFans(handBacks: Int) -> Bool {
        guard wantsFixedFans, let seen = fanHandBacks, seen != handBacks else { return false }
        clearFanRequest()
        return true
    }
    /// What to ask for while the GPU's full power is measured: nothing that holds the GPU back,
    /// Low Power Mode included, which lowers GPU clocks.
    public func calibrationProbe() -> LimitConfig {
        var p = self
        p.linked = false; p.gpuLevel = 100; p.cpuLevel = 100; p.lowPowerModeAtOrBelow = nil
        return p
    }
    /// The helper took a fixed fan speed back (sleep, heat) while Sustained performance stayed on.
    /// The speed remembered for its end has then ended too: it comes back only by hand.
    public static func fansWereTakenBack(app: LimitConfig, helper: LimitConfig) -> Bool {
        app.wantsOverclock && helper.wantsOverclock && app.wantsFixedFans && !helper.wantsFixedFans
    }
    /// Everything that is only ever held on request and must never come back by itself.
    public mutating func clearHeldRequests() { clearFanRequest(); overclock = nil; gpuMemoryMB = nil }
    /// Without Sustained performance and what came with it. The helper does not record where a GPU
    /// memory size came from, so only the size Sustained performance offers counts as its own.
    public mutating func endPerformance(offerMB: Int?) {
        overclock = nil; clearFanRequest()
        if gpuMemoryMB == offerMB { gpuMemoryMB = nil }
    }

    /// `plctl fan`, before the new speeds are filled in: the fans on their own end Sustained performance
    /// together with what came with it.
    public mutating func beginFansAlone(offerMB: Int?) {
        if wantsOverclock { endPerformance(offerMB: offerMB) }
        overclock = nil; clearFanRequest()
    }

    /// True when a fixed fan speed is asked for, in either form.
    public var wantsFixedFans: Bool { fanRPM != nil || !(fanRPMs ?? []).isEmpty }
    /// What to hold on a Mac with `count` fans: the per-fan speeds when given, else `fanRPM`
    /// for every fan, else nil (macOS manages the fans).
    public func fanSpeeds(count: Int) -> [Int]? {
        if let each = fanRPMs, !each.isEmpty { return each }
        return fanRPM.map { Array(repeating: $0, count: count) }
    }
    public mutating func clearFanRequest() { fanRPM = nil; fanRPMs = nil }
    /// After sleep the fans stay with macOS until a person chooses a speed again. Everything else that is
    /// held stays asked for. True when there was a fixed speed to end.
    public mutating func endFixedFansAfterSleep(held: Bool) -> Bool {
        let had = held || wantsFixedFans
        clearFanRequest()
        return had
    }
    /// PerfLimiter has something to hold: the CPU and GPU limits, a fixed fan speed, the GPU memory, or Overclock.
    public var wantsManaging: Bool { enabled || wantsFixedFans || wantsOverclock || gpuMemoryMB != nil }

    public var effectiveCPU: Int { cpuLevel }
    public var effectiveGPU: Int { linked ? cpuLevel : gpuLevel }

    /// What a CPU level leads to with these thresholds.
    public func cpuRule(level: Int) -> CPULevelRule {
        CPULevelRule(level: level, timeBudgetOn: dutyCycleEnabled, lowPowerAtOrBelow: lowPowerModeAtOrBelow,
                     backgroundAtOrBelow: efficiencyCoresAtOrBelow)
    }

    /// Limited before it is rounded: a huge number must not overflow in the root helper.
    public static func clampLevel(_ v: Int) -> Int { Int((Double(min(100, max(0, v))) / 10).rounded()) * 10 }
}

/// One mechanism's live state, reported back to the UI so it can show exactly what is applied.
public struct MechanismStatus: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var kind: Kind
    public var available: Bool
    public var active: Bool
    public var detail: String
    public enum Kind: String, Codable, Sendable { case real, approximate, readOnly }
    public init(id: String, title: String, kind: Kind, available: Bool, active: Bool, detail: String) {
        self.id = id; self.title = title; self.kind = kind; self.available = available; self.active = active; self.detail = detail
    }
}

public struct HelperStatus: Codable, Sendable, Equatable {
    /// The helper has a switch and Reset for single controls (`controlAction`).
    public var perControlSwitch: Bool? = nil
    public var version: String = PL.helperVersion
    public var config = LimitConfig()
    public var applied: Bool = false
    public var mechanisms: [MechanismStatus] = []
    public var onlineCores: Int = 0
    public var totalCores: Int = 0
    public var gpuCapW: Double? = nil
    public var lowPowerMode: Bool = false
    public var throttledProcesses: [String] = []
    public var lastEvent: String = ""
    public var safeMode: Bool = false
    /// Per-control truth: original, requested, applied, method (nil from helpers before 2.0).
    public var fields: [FieldStatus]? = nil
    /// monitoring / managing / restoring / recoveryPending / disabled.
    public var coreMode: String? = nil
    public var session: UInt64? = nil
    public var events: [CoreEvent]? = nil
    /// Why the last request was ignored, if it was.
    public var rejected: String? = nil
    /// Seconds until the helper turns everything off unless a client checks in again.
    public var leaseSeconds: Double? = nil
    /// True from helpers that can hold a different speed on each fan (nil from older ones).
    public var perFanSpeeds: Bool? = nil
    /// True from helpers that hold a fixed fan speed also while the CPU and GPU limits are off
    /// (nil from older ones, which hold it only while `config.enabled` is true).
    public var fansAlone: Bool? = nil
    /// True from helpers that know `LimitConfig.overclock` (nil from older ones).
    public var overclockAvailable: Bool? = nil
    /// macOS offers High Power Mode on this Mac.
    public var highPowerSupported: Bool? = nil
    /// macOS is set to High Power Mode right now, for either power source (whoever set it).
    public var highPowerMode: Bool? = nil
    /// The GPU memory choices on this Mac (nil from older helpers, or when macOS has no such setting).
    public var gpuMemoryRange: GPUMemoryRange? = nil
    /// The setting right now: 0 = macOS decides.
    public var gpuMemoryLimitMB: Int? = nil
    /// The comfortable maximum where it is more than macOS allows, in MB (nil = not offered with Overclock).
    public var gpuMemoryOfferMB: Int? = nil
    /// Version of the app-budget interface (nil from older helpers, which do not have it).
    public var appBudgets: Int? = nil
    /// How many app budgets are live. Which apps they are is told only to the app that set them.
    public var appBudgetCount: Int? = nil
    /// macOS says the Mac is too hot, so PerfLimiter's own test load and sampling are paused
    /// (nil from older helpers).
    public var ownWorkPaused: Bool? = nil
    /// True while the helper holds back the undocumented controls until Settings → Check passes again
    /// (nil from older helpers).
    public var undocumentedHeld: Bool? = nil
    /// True from helpers that know `appWillPowerOff` (nil from older ones).
    public var restartNotice: Bool? = nil
    /// The helper's record of its changes cannot be read, so a setting may still be changed without
    /// being listed in `fields` (nil when it can be read, and from older helpers).
    public var recordUnreadable: Bool? = nil
    /// Why the limits last ended without anyone pressing Off (EndReason), and when. Plain text, so that
    /// a reason an older app does not know breaks nothing. "none" after the next start or Off, nil from older helpers.
    public var endedBecause: String? = nil
    public var endedAt: Date? = nil
    /// True while the session is one the helper took up by itself at its start (nil otherwise, and from older helpers).
    public var resumed: Bool? = nil
    public init() {}
    public var restorePending: [FieldStatus] { (fields ?? []).filter { $0.state == .restorePending } }
}

/// XPC interface exported by the helper. Payloads are JSON (LimitConfig / HelperStatus).
@objc public protocol PerfLimiterHelperProtocol {
    func status(reply: @escaping (Data) -> Void)
    /// Applies (or, with enabled = false, fully releases) a configuration and persists it.
    func apply(config: Data, reply: @escaping (Data) -> Void)
    /// Starts a management session and returns its number (0 = refused). Every `apply` that
    /// switches limits on must carry this number. `minutes` is how long the helper may keep
    /// managing if no client checks in again (the app renews it by heartbeat).
    func beginSession(minutes: Int, reply: @escaping (UInt64) -> Void)
    /// Tries unfinished restores again.
    func retryRestore(reply: @escaping (Data) -> Void)
    /// Gives up one unfinished restore without writing anything (field, scope).
    func giveUpRestore(field: String, scope: String, reply: @escaping (Data) -> Void)
    /// One control's own switch and Reset: "off", "on" or "reset" (give the original back once).
    func controlAction(field: String, scope: String, action: String, reply: @escaping (Data) -> Void)
    /// Removes every limit, restores power settings, persists enabled = false.
    func releaseAll(reply: @escaping (Data) -> Void)
    /// The app calls this every few seconds; lets the helper detect crashes.
    func heartbeat(reply: @escaping (Bool) -> Void)
    /// Sent by the app on a normal quit, so the helper can tell a quit from a crash.
    func appWillQuit(reply: @escaping (Bool) -> Void)
    /// Sent when macOS announces a restart, shutdown or logout, before the app quits, so that
    /// "Resume limits after a normal restart" holds. Ask only when `HelperStatus.restartNotice` is set.
    func appWillPowerOff(reply: @escaping (Bool) -> Void)
    /// Opens a session for app budgets: 0 and a reason when refused. Older helpers do not have
    /// these three calls; ask for them only when `HelperStatus.appBudgets` is set.
    /// `automatic` is true when no person acted just now; it never ends the crash-loop safe mode.
    func beginAppRules(automatic: Bool, reply: @escaping (UInt64, String) -> Void)
    /// Replaces the caller's whole list (AppRulesRequest) and answers with AppRulesStatus.
    func setAppRules(request: Data, reply: @escaping (Data) -> Void)
    func appRules(reply: @escaping (Data) -> Void)
    /// A one-shot `powermetrics` sample (CPU/GPU/ANE power and clocks), root only.
    func powermetricsSnapshot(reply: @escaping (String) -> Void)
    /// A telemetry sample taken as root (CPU energy counters need root on recent macOS).
    func telemetry(reply: @escaping (Data) -> Void)
    /// Stops the daemon after releasing everything (used by the uninstaller).
    func shutdown(reply: @escaping (Bool) -> Void)
    /// Stops and lets launchd start the helper again, exactly as after a reboot (limits stay on).
    func restart(reply: @escaping (Bool) -> Void)
}

public extension LimitConfig {
    func json() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }
    static func from(_ d: Data) -> LimitConfig? { try? JSONDecoder().decode(LimitConfig.self, from: d) }
}
public extension HelperStatus {
    func json() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }
    static func from(_ d: Data) -> HelperStatus? { try? JSONDecoder().decode(HelperStatus.self, from: d) }
}
