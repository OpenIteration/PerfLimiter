// AppModel.swift — state shared by the menu-bar popover and the settings window.
import Foundation
import SwiftUI
import Combine
import PerfLimiterCore
import PerfLimiterShared

/// What the menu-bar item shows. Kept apart from AppModel so the item is redrawn only when
/// this actually changes: redrawing it once a second cost more than everything else the idle
/// app did (profiled: over half of its CPU time with all windows closed).
struct MenuBarContent: Equatable {
    var symbol = "gauge.with.dots.needle.67percent"
    var text: String?
    /// The second line of the stacked style.
    var second: String?
    /// Extra readings beside the two stacked lines.
    var trailing = ""
    var described = ""
    var bold = false
}
@MainActor final class MenuBarState: ObservableObject {
    @Published var content = MenuBarContent()
}

struct History {
    var values: [Double] = []
    let capacity = 90
    /// `times` one-second points: a reading taken after a longer wait stands for all of it.
    mutating func push(_ v: Double, times: Int = 1) {
        values.append(contentsOf: repeatElement(v, count: max(times, 1)))
        if values.count > capacity { values.removeFirst(values.count - capacity) }
    }
    var last: Double { values.last ?? 0 }
}

@MainActor
final class AppModel: ObservableObject {
    // Live telemetry
    @Published var sample = TelemetrySample()
    @Published var cpuHistory = History()
    @Published var gpuHistory = History()
    @Published var aneHistory = History()
    @Published var cpuPowerHistory = History()
    @Published var gpuPowerHistory = History()
    @Published var tempHistory = History()
    @Published var memHistory = History()
    @Published var systemPowerHistory = History()
    var chip = ChipInfo.current                        // only a picture with made-up data puts another one here

    // Helper
    /// How tall the menu-bar panel may get. A first guess; the panel itself reports the real value of its screen.
    @Published var panelRoom: CGFloat = (NSScreen.main?.visibleFrame.height ?? 900) - 12
    @Published var helperInstalled = HelperInstaller.isInstalled
    @Published var helperReachable = false { didSet { if !helperReachable { helperRead = false } } }
    /// Since it answers, the helper's setting was read and is the one shown.
    var helperRead = false
    @Published var helperStatus: HelperStatus? { didSet { stops.heard = helperStatus == nil ? nil : Date() } }
    @Published var installing = false
    @Published var installMessage = ""
    @Published var helperOutdated = false
    /// Statuses in a row that a living helper sent and this app could not read.
    @Published var helperUnreadable = 0
    /// "Not now" for one version of the helper. The next version asks again.
    @Published var helperUpdateLater = UserDefaults.standard.string(forKey: "helperUpdateLater") == HelperInstaller.bundledUpdateMark {
        didSet { if !HelperClient.readOnly { UserDefaults.standard.set(helperUpdateLater ? HelperInstaller.bundledUpdateMark : "", forKey: "helperUpdateLater") } }
    }
    var helperAccess: HelperAccess { .now(installed: helperInstalled, answering: helperReachable, unreadable: helperUnreadable, current: !helperOutdated) }

    // Editable configuration (mirrors the helper's once connected)
    @Published var config = LimitConfig() {
        didSet {     // something is held again: the last "Restore everything" no longer describes this Mac
            if restoreNote != nil, config.enabled || config.wantsFixedFans || config.gpuMemoryMB != nil || config.wantsOverclock { restoreNote = nil }
        }
    }
    @Published var applying = false
    @Published var calibrating = false
    @Published var calibrationMessage = ""
    @Published var calibrationRecord: GPUCalibration? = UserDefaults.standard.data(forKey: "gpuCalibration").flatMap { try? JSONDecoder().decode(GPUCalibration.self, from: $0) } {
        didSet { if !HelperClient.readOnly { UserDefaults.standard.set(calibrationRecord.flatMap { try? JSONEncoder().encode($0) }, forKey: "gpuCalibration") } }
    }
    private var calibrationRun = 0
    private var calibrationRestore: LimitConfig?
    private var calibrationTimer: Timer?
    /// The settings from before a calibration are on their way back to the helper.
    private(set) var restoringCalibration = false
    private var burner: GPUBurner?
    // UI state (kept here: the Command Line Tools SDK lacks the @State macro plugin)
    @Published var showDetails = false
    /// True while the menu-bar panel is on screen. A hidden panel draws nothing.
    @Published var panelVisible = false { didSet { if panelVisible != oldValue { visibilityChanged() } } }
    /// True while the settings window is on screen. Hidden, it draws nothing either.
    /// Read with each sample while the Monitor page is on screen.
    @Published var memory: MemoryBreakdown?
    @Published var pageRates: PageRates?
    /// The most memory in use in any reading since PerfLimiter started.
    private(set) var memoryPeakGB = 0.0
    @Published var settingsVisible = false { didSet { if settingsVisible != oldValue { if !settingsVisible { expert.gone() }; visibilityChanged() } } }
    let menuBar = MenuBarState()
    /// Asks the always-present menu-bar item to open the settings window (it owns the SwiftUI action).
    let openSettingsRequests = PassthroughSubject<Void, Never>()
    private var menuBarSink: AnyCancellable?
    /// PERFLIMITER_MEASURE=1: a second, passive copy for overhead measurements. It reads like
    /// the real app but changes nothing: no helper commands, no history file, no notifications.
    nonisolated static let measureMode = ProcessInfo.processInfo.environment["PERFLIMITER_MEASURE"] == "1"
    /// Last measured height of the menu-bar panel, so the empty stand-in has the same size.
    var panelHeight: CGFloat = 620
    var panelDrawn = CGSize.zero          // what the panel really draws; only read by PanelCheck
    /// Picture-rendering runs draw into off-screen windows: always draw there.
    let alwaysDraw = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] != nil
    @Published var pm = ""
    @Published var loadingPM = false
    /// Open at login: what macOS reports, and the first-run question (Lifecycle.swift).
    let loginService: LoginService = HelperClient.readOnly ? PictureLoginService.fromEnvironment() : SystemLoginService()
    @Published var loginStatus = LoginStatus.off
    @Published var askAboutLogin = false
    /// Which of the first-run questions is open; nil = none.
    @Published var onboarding: OnboardingStep?
    /// A login item keeps working only while the app stays where it is.
    let inApplications = HelperClient.readOnly ? ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_LOGIN"] != "ask-away"
        : LoginItem.preselect(bundlePath: Bundle.main.bundlePath, home: NSHomeDirectory())
    /// The box on the first-run card: ticked from the start when the app is in Applications.
    @Published var loginWanted = false
    @Published var loginNote: String?
    @Published var restoreNote: String?
    /// Non-nil while "Disable" or "Uninstall" is being confirmed or carried out.
    @Published var removal: RemovalChoices?
    @Published var removalBusy = false
    @Published var removalNote: String?
    var historyDeleted = false
    var settingsRemoved = false
    @Published var settingsTab = "general"
    @Published var settingsSearch = ""
    let workspace = Workspace()
    /// Read each time the General page appears.
    @Published var everydaySettings: [PowerSettings.Row]?
    /// Shows one page of the Settings window, opening it if needed.
    func openSettings(tab: String) {
        settingsTab = tab
        NSApp.activate(ignoringOtherApps: true)
        openSettingsRequests.send()
    }
    /// The list of what "Limit performance" will change is open, before its first use.
    @Published var activationAsking = false
    /// The warning in front of Overclock is open.
    @Published var overclockAsking = false
    let extraBrightness = ExtraBrightness()
    let deviceCheck = DeviceCheck()
    let aiPage = AIPage()
    /// The comparison sheets that are open: they outlast the pages, which go while the window is hidden.
    lazy var openSheets = OpenSheets(pagesShown: { [weak self] in self.map { $0.settingsVisible || $0.alwaysDraw } ?? false })
    private var boostSink: AnyCancellable?, checkSink: AnyCancellable?, trialSink: AnyCancellable?
    /// The fan choice to go back to when Overclock ends.
    var fansBeforeOverclock: (one: Int?, each: [Int]?) = (nil, nil)
    var gpuMemoryBeforeOverclock: Int?
    /// When the GPU memory setting last changed: programs older than this still see the old value.
    @Published var gpuMemoryChangedAt: Date?
    var gpuMemoryNote: DispatchWorkItem?
    /// The hardware check is running: it drives the helper by itself, so nothing here interferes.
    @Published var checking = false
    /// What the menu bar shows while limits are off: "icon", "cpu" or "cpugpu".
    /// The "Buy me a beer" button in the menu-bar window. Turning it off is permanent until turned back on.
    @Published var showSupportButton = UserDefaults.standard.object(forKey: "showSupportButton") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showSupportButton, forKey: "showSupportButton") }
    }
    /// PerfLimiter's own text size and appearance. They change nothing else on the Mac.
    @Published var textSize = TextSize(rawValue: UserDefaults.standard.string(forKey: "textSize") ?? "") ?? .standard {
        didSet { if !HelperClient.readOnly { UserDefaults.standard.set(textSize.rawValue, forKey: "textSize") } }
    }
    @Published var appearance = AppAppearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system {
        didSet {
            if !HelperClient.readOnly { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance") }
            NSApp?.appearance = appearance.look
        }
    }
    /// Readings half as often while on battery. Off unless chosen.
    @Published var slowOnBattery = UserDefaults.standard.bool(forKey: "slowOnBattery") {
        didSet { if !HelperClient.readOnly { UserDefaults.standard.set(slowOnBattery, forKey: "slowOnBattery") }; activityChanged() }
    }
    /// The panel's meters and small readings. CPU and GPU keep this order in the menu bar too.
    @Published var panelChoice = UserDefaults.standard.data(forKey: "panelChoice").flatMap { try? JSONDecoder().decode(PanelChoice.self, from: $0) } ?? PanelChoice() {
        didSet { if !HelperClient.readOnly { UserDefaults.standard.set(try? JSONEncoder().encode(panelChoice), forKey: "panelChoice") }; updateMenuBar() }
    }
    @Published var menuBarExtras = Set((UserDefaults.standard.stringArray(forKey: "menuBarExtras") ?? []).compactMap(MenuBarReading.init)) {
        didSet { if !HelperClient.readOnly { UserDefaults.standard.set(menuBarExtras.map(\.rawValue).sorted(), forKey: "menuBarExtras") }; updateMenuBar(); activityChanged() }
    }
    lazy var keepAwake = KeepAwake(assertion: IOKitSleepAssertion())
    @Published var keepAwakeEnds: Date?
    @Published var keepAwakeEnded: String?
    private var keepAwakeTimer: Timer?
    let powerSource = PowerSourceWatcher()
    /// Off unless chosen.
    @Published var chargingSound = UserDefaults.standard.bool(forKey: "chargingSound") {
        didSet { if !HelperClient.readOnly { UserDefaults.standard.set(chargingSound, forKey: "chargingSound"); powerSource.set(chargingSound) } }
    }
    @Published var menuBarStyle = UserDefaults.standard.string(forKey: "menuBarStyle") ?? "icon" {
        didSet { UserDefaults.standard.set(menuBarStyle, forKey: "menuBarStyle"); activityChanged() }
    }
    /// Optional brightness ceiling (percent) while PerfLimiter is on. Off unless chosen.
    @Published var brightnessCeilingOn = UserDefaults.standard.bool(forKey: "brightnessCeilingOn") {
        didSet { UserDefaults.standard.set(brightnessCeilingOn, forKey: "brightnessCeilingOn"); syncUserControls() }
    }
    /// On battery. The one saved before there were two, so it carries over.
    @Published var brightnessCeiling = UserDefaults.standard.object(forKey: "brightnessCeiling") as? Double ?? 55 {
        didSet {
            // Until it was moved, the adapter's ceiling is read from this same key: keep it where it is.
            if UserDefaults.standard.object(forKey: "brightnessCeilingAdapter") == nil { UserDefaults.standard.set(brightnessCeilingAdapter, forKey: "brightnessCeilingAdapter") }
            UserDefaults.standard.set(brightnessCeiling, forKey: "brightnessCeiling"); syncUserControls()
        }
    }
    @Published var userFields: [FieldStatus] = []

    // Battery (read-only)
    /// Read off the main thread (refreshBattery). A picture-rendering run reads it at once.
    @Published var battery = HelperClient.pictures ? BatteryReader.read() : BatteryReading.notYet
    var officialHealth: (condition: BatteryCondition, maxCapacityPercent: Double?)?
    var officialHealthAt = Date.distantPast

    // Optimize — off until started by hand; never resumes by itself at launch.
    @Published var optimizeOn = false
    /// Disabled, Preview or On, the approved controls (none on a clean install) and the thresholds.
    let optimizeStore = OptimizeSettingsStore(path: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PerfLimiter/optimize.json").path)
    @Published var optimizeSettings = OptimizeSettings()
    @Published var optimizeProblem: String?
    var optimizeAllowed: Set<OptimizeControl> { optimizeSettings.allowed }
    /// Set when macOS announced a restart, for "Resume Optimize after a normal restart".
    var powerOff = PowerOffNotice()
    @Published var resumeOptimizeAfterRestart = UserDefaults.standard.bool(forKey: "optimize.resumeAfterRestart") {
        didSet { if !HelperClient.readOnly { UserDefaults.standard.set(resumeOptimizeAfterRestart, forKey: "optimize.resumeAfterRestart") } }
    }
    @Published var optimizeDecision: Decision?
    @Published var optimizeLog: [CoreEvent] = []
    /// Non-nil while paused: what the pause is waiting for, in words.
    @Published var optimizePause: String?
    var pauseUntil: Date?
    var pauseUntilUnplugged = false
    var policyState = PolicyState()
    var gpuBusySeconds = 0
    /// Controls the person took back while Optimize was running.
    @Published var optimizeDropped: Set<OptimizeControl> = []
    var optimizeApplied: OptimizeTarget?
    /// Controls the person gave back to Optimize that no answer from the helper covers yet.
    var optimizeResuming: Set<OptimizeControl> = []
    var optimizeBrightness: Double?

    // History — numbers only, on this Mac only.
    let history = HistoryStore()
    /// Replay reads the history and has no way back into the app.
    private(set) lazy var replay = ReplayDesk(source: ReplaySource(history))
    /// From a reading to its part of the Mac and back (InsideLink.swift).
    private(set) lazy var inside = InsideLink(replay, pages: $settingsTab.eraseToAnyPublisher())
    /// Expert Mode: off until it is entered from the panel.
    private(set) lazy var expert = ExpertDesk(app: self)
    /// One for the Battery page and the assistant, so that both show and use the same state.
    lazy var chargeLimit = ChargeLimitModel()
    /// Made when its page, its row or ⌘K is first used. Off, it does nothing.
    private(set) lazy var assistant = AssistantDesk(app: self)
    let historyFiles: HistoryFiles = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PerfLimiter")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var files = HistoryFiles(directory: dir.path)
        files.inBackground = true
        return files
    }()
    @Published var historyRetentionDays = UserDefaults.standard.object(forKey: "historyRetentionDays") as? Int ?? 7 {
        didSet { UserDefaults.standard.set(historyRetentionDays, forKey: "historyRetentionDays") }
    }
    @Published var historyMetric = HistoryMetric.systemPower
    @Published var historyRange = HistoryRange.hour
    @Published var historyRevision = 0
    var historyTrimmedAt = Date(), historyPrunedAt = Date()     // loading at launch has just done both
    @Published var historyHover: Int?
    /// A chart kept still to compare the live one with. Only in memory.
    @Published var frozenHistory: HistoryView?
    /// "Did it help?" (TrialViews.swift), and the settings as they were before it.
    lazy var trials = TrialModel(hands: trialHands())
    var trialControl: TrialControl?
    /// Settings → How it works.
    @Published var controlSearch = ""
    var trialOriginal: LimitConfig?
    lazy var profiles = makeProfiles()
    lazy var goals = makeGoals()
    @Published var confirmPurgeHistory = false
    @Published var exportNote: String?
    @Published var batteryNote: String?
    var lastOnAC: Bool?
    var lastThermal: Thermal?
    var eventsSeen = EventsSeen()
    var historyClock = ClockTrust()
    /// Readings in a row that found a fixed fan speed nobody asked PerfLimiter for (HistoryReminder.swift).
    @Published var foreignFanReads = 0
    var userCoreEvents: [CoreEvent] { userCore.events }
    var sliderNoteWork: DispatchWorkItem?

    // Hardware page
    @Published var fans: [FanInfo] = []
    var fansReadAt: Date?                                   // when the controller last answered; its own redraw is not needed
    /// What the Mac's own controller calls each fan (read once; nil where it gives no name).
    private(set) lazy var fanControllerNames: [String?] = (0..<chip.fanCount).map { Fans.controllerName($0) }
    /// "More settings" under the fan control is open.
    @Published var fanMoreShown = false
    /// Left and right are shown the other way round (the Mac does not say which fan is which).
    @Published var fanSidesSwapped = UserDefaults.standard.bool(forKey: "fan.sidesSwapped") {
        didSet { UserDefaults.standard.set(fanSidesSwapped, forKey: "fan.sidesSwapped") }
    }
    @Published var hardware: [HardwareItem] = []

    // Charge reminder — a reminder, never a charge limit.
    @Published var chargeReminderOn = UserDefaults.standard.bool(forKey: "chargeReminderOn") {
        didSet { UserDefaults.standard.set(chargeReminderOn, forKey: "chargeReminderOn") }
    }
    @Published var chargeReminderTarget = UserDefaults.standard.object(forKey: "chargeReminderTarget") as? Double ?? 70 {
        didSet { UserDefaults.standard.set(chargeReminderTarget, forKey: "chargeReminderTarget"); evaluateReminder() }
    }
    @Published var reminderState = ChargeReminderState()
    @Published var reminderText: String?
    @Published var powerAlerts = AppModel.loadPowerAlerts()
    @Published var powerAlertText: String?
    var powerAlertState = PowerAlertState(), powerAlertSaid: PowerAlert?
    @Published var systemMemoryRule: SystemMemoryRule = AppModel.stored("systemMemory.rule") ?? SystemMemoryRule()
    @Published var memorySpikes: SpikeLog = AppModel.stored("systemMemory.spikes") ?? SpikeLog()
    @Published var systemMemoryText: String?
    var memoryWatch = SystemMemoryWatch()
    @Published var shortcuts: [ShortcutAction: Shortcut] = AppModel.stored("shortcuts") ?? [:]
    @Published var shortcutProblems: [ShortcutAction: String] = [:]
    let hotKeys = SystemHotKeys()
    var hotKeysUsed = false
    let stops = StopState()                                // StopPreviewViews.swift
    @Published var brightnessCeilingAdapter = UserDefaults.standard.object(forKey: "brightnessCeilingAdapter") as? Double
        ?? UserDefaults.standard.object(forKey: "brightnessCeiling") as? Double ?? 55 {
        didSet { UserDefaults.standard.set(brightnessCeilingAdapter, forKey: "brightnessCeilingAdapter"); syncUserControls() }
    }
    @Published var ceilingPreview = CeilingPreview()
    @Published var ceilingPreviewNote: String?
    /// Optimize's last readings and decisions, in memory only.
    var policyRecord = PolicyRecord()
    @Published var consent = AppModel.loadConsent()
    @Published var consentAsked: Set<ExperimentalControl> = []
    /// "allowed", "off", "notAsked" or "unavailable".
    @Published var notificationStatus = "notAsked"
    /// Changes made in the user's own session (display) go through the same kind of writer as the
    /// helper's, with their own journal in the user's Library — never through root.
    private let userCore: ControlCoordinator = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PerfLimiter")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return ControlCoordinator(adapters: [BuiltinBrightnessAdapter()], store: FileJournalStore(path: dir.appendingPathComponent("journal.json").path))
    }()
    private var userToken: SessionToken?
    let donation = DonationModel()
    /// Running apps, their budgets and alerts (AppsModel.swift).
    private(set) lazy var apps = AppsModel(app: self)

    let helper: HelperClient
    private let localMonitor = TelemetryMonitor()
    // One read of each kind at a time, off the main thread: a sensor that hangs stops only itself.
    private var ownMemory = OwnMemory()
    private var memorySource: DispatchSourceMemoryPressure?
    private let startedAt = ProcessInfo.processInfo.systemUptime
    private static var ownFootprint: UInt64? {
        var u = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &u) { p in p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        return ok == 0 ? u.ri_phys_footprint : nil
    }
    private func watchMemoryPressure() {
        let s = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        s.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.relieveMemory() } }
        s.resume()
        memorySource = s
    }
    private var relievedAt = -Double.infinity
    private func relieveMemory() {
        let now = ProcessInfo.processInfo.systemUptime
        history.trimRaw(keeping: 60, now: Date())
        if !panelVisible { apps.dropHistory() }
        // macOS can repeat the warning many times; one note in ten minutes is enough.
        if now - relievedAt > 600 { relievedAt = now; logEvent(.note, ownMemory.report(now: Self.ownFootprint)) }
    }
    private let telemetryProbe = SingleProbe<TelemetrySample>("telemetry")
    let batteryProbe = SingleProbe<BatteryReading>("battery")
    let fanProbe = SingleProbe<[FanInfo]>("fans")
    let hardwareProbe = SingleProbe<[HardwareItem]>("hardware", timeout: 10)
    private var timer: Timer?
    private var heartbeatTimer: Timer?
    private var schedule = Schedule()
    private var lastTick: TimeInterval?
    private var askingHelper = false
    var applyWork: DispatchWorkItem?
    /// Counts switching on, off and giving everything back. An answer to an earlier one may no longer
    /// decide whether the limits are on.
    var switchings = 0
    /// A session for the fans alone is being opened (see `startFansAlone`).
    var fanSessionStarting = false
    private var syncedFromHelper = false

    init(helper: HelperClient = HelperClient()) {
        self.helper = helper
        helper.onDisconnect = { [weak self] in
            self?.reach { $0.disconnected() }
            self?.apps.helperGone()
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.powerOff.announce(ProcessInfo.processInfo.systemUptime)
                if self?.helperStatus?.restartNotice == true { self?.helper.sayPoweringOff() }
            }
        }
        // Nothing is registered at launch. A Mac that never had PerfLimiter is asked, once, in the panel.
        loginStatus = loginService.status
        loginWanted = inApplications
        askAboutLogin = HelperClient.readOnly ? ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_LOGIN"]?.hasPrefix("ask") == true : loginItem.needsAsking
        onboarding = askAboutLogin ? .login : nil
        startTimer(Cadence.live)                   // the first tick decides how often from then on
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.beat() }
        }
        heartbeatTimer?.tolerance = 0.5
        menuBarSink = objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMenuBar() }
        }
        extraBrightness.stopReason = { [weak self] in
            guard let self else { return nil }
            let f = self.battery.facts
            return self.dimmingReason ?? BoostRule.stopReason(thermal: ProcessInfo.processInfo.thermalState, onAC: self.battery.onAC || !f.hasBattery, batteryPercent: f.chargePercent)
        }
        extraBrightness.log = { [weak self] in self?.logEvent(.mode, $0) }
        extraBrightness.recover()
        boostSink = extraBrightness.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        checkSink = deviceCheck.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        // A run of "Did it help?" is read closely from its first second (Cadence).
        trialSink = trials.$trial.receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.activityChanged() } }
        FanCheck.start(self)        // developer self-test; does nothing unless PERFLIMITER_FANCHECK is set
        PanelCheck.start(self)      // the panel's window; needs PERFLIMITER_PANELCHECK in measuring mode
        AppsCheck.start(self)       // the same for app budgets; needs PERFLIMITER_APPSCHECK
        if Self.measureMode, ProcessInfo.processInfo.environment["PERFLIMITER_OPEN"] == "panel" {
            // The real panel only opens for a real click (macOS 27 ignores a simulated one), so the
            // same view, on the same live model, is put in an ordinary window to measure its cost.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let w = NSWindow(contentViewController: NSHostingController(rootView: PopoverView().environmentObject(self)))
                    w.title = "PerfLimiter panel (measuring)"
                    w.isReleasedWhenClosed = false
                    w.setFrameTopLeftPoint(NSPoint(x: 40, y: (NSScreen.main?.visibleFrame.maxY ?? 900) - 40))
                    w.orderFrontRegardless()
                    self.measureWindow = w
                }
            }
        }
        if Self.measureMode, let open = ProcessInfo.processInfo.environment["PERFLIMITER_OPEN"], open.hasPrefix("apps") {
            // "apps" = the list, "apps:first" = with the busiest app chosen. Only counts are printed, no names.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in MainActor.assumeIsolated { self?.apps.openWindow() } }
            if open == "apps:first" { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in MainActor.assumeIsolated { self?.apps.select(self?.apps.windowOrder.first) } } }
        }
        if Self.measureMode, let open = ProcessInfo.processInfo.environment["PERFLIMITER_OPEN"], open.hasPrefix("settings") {
            let tab = open.split(separator: ":").dropFirst().first.map(String.init) ?? "general"
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                MainActor.assumeIsolated { self?.settingsTab = tab; self?.openSettingsRequests.send() }
            }
            // A copy started from a shell is not the active app, so macOS creates the window
            // without showing it. Put it on screen so the measurement is of a visible window.
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                MainActor.assumeIsolated {
                    for w in NSApp.windows where w.styleMask.contains(.titled) { w.orderFrontRegardless() }
                }
            }
            // PERFLIMITER_THEN=minimize|close: what the window costs once it is out of sight.
            if let then = ProcessInfo.processInfo.environment["PERFLIMITER_THEN"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                    MainActor.assumeIsolated {
                        for w in NSApp.windows where w.isVisible && w.styleMask.contains(.titled) {
                            if then == "minimize" { w.miniaturize(nil) } else { w.close() }
                        }
                    }
                }
            }
        }
        loadOptimizeSettings()
        if !HelperClient.readOnly {
            // A profile for the app in front follows at once, not at the next reading.
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self, self.profiles.settings.automatic { self.profiles.tick() } }
            }
            powerSource.set(chargingSound)
            NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkKeepAwake() }
            }
        }
        startUserControls()
        loadHistory()
        refreshHardware()
        watchMemoryPressure()
        registerShortcuts()
        ReminderNotifier.shared.setUp()
        refreshNotificationStatus()
        refreshBattery()
        beat()
        refreshStatus()
        helperOutdated = helperInstalled && !HelperInstaller.bundledHelperVersionMatches
    }

    private func startTimer(_ interval: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = interval / 10           // lets macOS line this timer up with others
    }

    /// How far apart readings are meant to be right now.
    var readingInterval: TimeInterval { timer?.timeInterval ?? Cadence.live }

    private var activity: Activity {
        var a = Activity()
        a.readingsShown = panelVisible || settingsVisible || alwaysDraw
        a.appsWindowShown = apps.windowVisible
        a.menuBarReading = (menuBarStyle != "icon" && !(config.enabled && helperReachable)) || !menuBarExtras.isEmpty
        a.appsBusy = apps.needsTicking
        a.managing = optimizeOn || applying
        a.measuring = checking || calibrating
        a.comparing = trials.timing
        a.holding = config.enabled || heldAlone || overclockOn || extraBrightness.on
        a.savingOnBattery = slowOnBattery && battery.facts.hasBattery && !battery.onAC
        return a
    }

    /// Something started or stopped needing readings: change the pace now, not at the next slow tick.
    func activityChanged() {
        FeelState.shared.set(readingLess: activity.savingOnBattery)
        guard let timer else { return }             // not started yet, or stopped for good
        if let next = Cadence.change(from: timer.timeInterval, to: activity, hasRead: lastTick != nil) { startTimer(next) }
    }

    /// The last step before a Disable or Uninstall quits the app.
    func stopMonitoring() {
        timer?.invalidate(); timer = nil
        heartbeatTimer?.invalidate(); heartbeatTimer = nil
    }

    // MARK: telemetry

    private var measureTicks = 0
    private var measureWindow: NSWindow?
    private var measureSince = Date()

    private func tick() {
        if apps.example { return }                  // example pictures show no reading of this Mac
        if Self.measureMode {
            // Proof that the readings keep coming while nothing is on screen (see Cadence for how often).
            measureTicks += 1
            let dt = Date().timeIntervalSince(measureSince)
            if dt >= 30 {
                FileHandle.standardError.write(Data(String(format: "MEASURE: %d readings in %.1f s, panel %@, settings %@\n", measureTicks, dt,
                                                           panelVisible ? "open" : "closed", settingsVisible ? "open" : "closed").utf8))
                FileHandle.standardError.write(Data(("MEASURE: " + apps.countsForTest + "\n").utf8))
                measureTicks = 0; measureSince = Date()
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = lastTick.map { min(now - $0, 2 * Cadence.idle) } ?? 1
        lastTick = now
        // Measured CPU power comes from the helper, and is asked for only while somebody can see it.
        let ask = helperReachable && Cadence.asksHelper(activity)
        if ask, !askingHelper { cpuPowerHistory = History() }      // the graph starts again: nothing was measured meanwhile
        askingHelper = ask
        if ask {
            helper.telemetry { [weak self] s in
                guard let self else { return }
                if let s { self.ingest(s, elapsed: elapsed) } else { self.sampleHere(elapsed: elapsed) }
            }
        } else {
            // With a helper present but not asked, the local CPU power figure is only an estimate:
            // it is left out, so that the history never mixes it with measured values.
            sampleHere(elapsed: elapsed, keepCPUPower: !helperReachable)
        }
        // Read only what somebody is looking at. Safety does not depend on any of this: the
        // helper checks its own limits, temperature and authorization by itself.
        let watching = panelVisible || settingsVisible
        if schedule.due("own", every: 3, now: now) { observeUserControls() }
        // Allowed or removed in System Settings while a window stays open.
        if watching, schedule.due("login", every: 3, now: now) { refreshLoginStatus() }
        if restoreNote != nil, extraBrightness.on { restoreNote = nil }
        if schedule.due("status", every: (watching || config.enabled || optimizeOn || heldAlone || overclockOn) ? 3 : 12, now: now) { refreshStatus() }
        if ownMemory.settledBytes == nil, now - startedAt >= OwnMemory.settleSeconds, let b = Self.ownFootprint { ownMemory.observe(b, secondsSinceStart: now - startedAt) }
        if fansOnScreen, schedule.due("fans", every: 3, now: now) { refreshFans() }
        // One busy reading is not sustained load, however long it was since the one before.
        gpuBusySeconds = sample.gpuUsage > 0.5 ? min(gpuBusySeconds + min(Cadence.points(elapsed), 5), 600) : 0
        if schedule.due("battery", every: optimizeOn ? 5 : 15, now: now) { refreshBattery { [weak self] in self?.optimizeTick() } }
        if schedule.due("flush", every: 300, now: now) { flushHistory() }
        if schedule.due("profiles", every: 5, now: now) { goals.tick(); profiles.tick() }
        checkKeepAwake()
        apps.tick()
        activityChanged()
    }

    /// The app's own reading. A read that hangs leaves a gap; nothing waits for it.
    private func sampleHere(elapsed: TimeInterval, keepCPUPower: Bool = true) {
        if HelperClient.pictures { ingest(localMonitor.sample(), elapsed: elapsed, keepCPUPower: keepCPUPower); return }
        telemetryProbe.run({ [localMonitor] in localMonitor.sample() }) { [weak self] r in
            MainActor.assumeIsolated { if case .value(let s) = r { self?.ingest(s, elapsed: elapsed, keepCPUPower: keepCPUPower) } }
        }
    }

    /// The fan controls are visible (panel, or the Limits or Hardware page of Settings).
    private var fansOnScreen: Bool {
        chip.fanCount > 0 && (panelVisible || (settingsVisible && (settingsTab == "hardware" || settingsTab == "limits")))
    }

    /// A window opened or closed: bring what it shows up to date at once.
    private func visibilityChanged() {
        if panelVisible || settingsVisible { refreshStatus(); refreshLoginStatus() } else { restoreNote = nil }
        if !panelVisible, !settingsVisible { activationAsking = false }          // a question nobody is looking at is withdrawn
        apps.menuVisible = panelVisible
        if fansOnScreen { refreshFans() }
        // The last window closed: the next local reading averages from here, not from long ago.
        if askingHelper, !Cadence.asksHelper(activity) { telemetryProbe.run({ [localMonitor] in localMonitor.sample() }) { _ in } }
        activityChanged()
        // A window that just opened shows a reading at once, not half a minute later.
        if panelVisible || settingsVisible, let l = lastTick, ProcessInfo.processInfo.systemUptime - l >= 0.5 { tick() }
    }

    private func updateMenuBar() {
        var c = MenuBarContent()
        let stacked = menuBarStyle == "stacked"
        func both(_ cpu: String, _ gpu: String, _ what: String) {
            let l = MenuBarText.lines(stacked: stacked, gpuFirst: panelChoice.gpuFirst, cpu: cpu, gpu: gpu)
            c.text = l.first; c.second = l.second
            c.described = "PerfLimiter, \(what): CPU \(cpu), GPU \(gpu)"
        }
        if config.enabled && helperReachable {
            c.symbol = "gauge.with.dots.needle.33percent"
            if config.linked { c.text = "\(config.cpuLevel)%" } else { both("\(config.cpuLevel)", "\(config.gpuLevel)", "limits") }
            c.bold = true
        } else if menuBarStyle == "cpu" {
            c.text = String.localizedStringWithFormat("%.0f%%", sample.cpuUsage * 100)
        } else if menuBarStyle != "icon" {
            both(String.localizedStringWithFormat("%.0f", sample.cpuUsage * 100), String.localizedStringWithFormat("%.0f", sample.gpuUsage * 100), "use")
        }
        if !menuBarExtras.isEmpty {
            let more = MenuBarText.extras(menuBarExtras, batteryPercent: battery.facts.hasBattery ? battery.facts.chargePercent : nil,
                                          temperatureC: sample.socTempC, fanRPM: sample.fanRPM,
                                          watts: sample.systemPowerW > 0 ? sample.systemPowerW : sample.watts(.chip))
            if c.second != nil { c.trailing = more }
            else if !more.isEmpty { c.text = [c.text, more].compactMap { $0 }.joined(separator: " ") }
            if !more.isEmpty { c.described = [c.described.isEmpty ? "PerfLimiter" : c.described, more].joined(separator: ", ") }
        }
        // A fixed fan speed held with the limits off still shows in the menu bar: PerfLimiter
        // is changing something.
        if !config.enabled, fanCustom, fansAloneAvailable, helperReachable { c.symbol = "fan" }
        else if !config.enabled, gpuMemoryCustom, helperReachable { c.symbol = "memorychip.fill" }
        if overclockOn, helperReachable { c.symbol = "flame.fill" }
        if c.symbol == MenuBarContent().symbol, apps.budgetCount > 0 { c.symbol = "gauge.with.dots.needle.33percent" }
        if !apps.warnings.isEmpty { c.symbol = "exclamationmark.triangle.fill" }
        if let n = pendingNotice { c.symbol = "exclamationmark.triangle.fill"; c.described = [c.described.isEmpty ? "PerfLimiter" : c.described, n.title].joined(separator: ", ") }
        if menuBar.content != c { menuBar.content = c }
    }

    // MARK: keep awake

    func startKeepAwake(minutes: Int) {
        guard !HelperClient.readOnly else { return }
        keepAwake.start(minutes: minutes, now: Date(), thermal: ProcessInfo.processInfo.thermalState)
        keepAwakeChanged()
    }
    func endKeepAwake(_ why: KeepAwake.End) {
        guard keepAwakeEnds != nil else { return }
        keepAwake.end(why)
        keepAwakeChanged()
    }
    func checkKeepAwake() {
        guard keepAwakeEnds != nil else { return }
        keepAwake.check(now: Date(), thermal: ProcessInfo.processInfo.thermalState)
        keepAwakeChanged()
    }
    private func keepAwakeChanged() {
        keepAwakeEnds = keepAwake.endsAt
        keepAwakeEnded = keepAwake.lastEnd?.rawValue
        keepAwakeTimer?.invalidate(); keepAwakeTimer = nil
        if let end = keepAwake.endsAt {
            keepAwakeTimer = Timer.scheduledTimer(withTimeInterval: max(1, end.timeIntervalSinceNow), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkKeepAwake() }
            }
        }
    }

    func readMemory() {
        let next = MemoryBreakdown.read()
        if let a = memory?.counters, let b = next?.counters { pageRates = PageRates(from: a, to: b) }
        memory = next
    }

    func ingest(_ s: TelemetrySample, elapsed: TimeInterval, keepCPUPower: Bool = true) {
        sample = s
        let n = Cadence.points(elapsed)
        cpuHistory.push(s.cpuUsage, times: n)
        gpuHistory.push(s.gpuUsage, times: n)
        // A failed reading draws nothing: a line at zero would claim an idle chip.
        if s.quality(of: .ane) == .unavailable { aneHistory = History() } else { aneHistory.push(s.aneActivity, times: n) }
        if keepCPUPower { if let w = s.cpuPowerReading { cpuPowerHistory.push(w, times: n) } else { cpuPowerHistory = History() } }
        if s.quality(of: .gpu) == .unavailable { gpuPowerHistory = History() } else { gpuPowerHistory.push(s.gpuPowerW, times: n) }
        if s.socTempC > 0 { tempHistory.push(s.socTempC, times: n) } else { tempHistory = History() }
        memHistory.push(s.memTotalGB > 0 ? s.memUsedGB / s.memTotalGB : 0, times: n)
        if s.systemPowerW > 0 { systemPowerHistory.push(s.systemPowerW, times: n) } else { systemPowerHistory = History() }
        memoryPeakGB = max(memoryPeakGB, s.memUsedGB)
        if settingsVisible, settingsTab == "monitor" { readMemory() }
        record(s, keepCPUPower: keepCPUPower)
        watchSystemMemory(s)
    }

    private func beat() {
        if apps.example { return }
        helperInstalled = HelperInstaller.isInstalled
        guard helperInstalled else { helperReachable = false; stops.tried = false; return }
        helper.heartbeat { [weak self] ok in
            guard let self else { return }
            let was = self.helperReachable
            self.reach { $0.heartbeat(ok) }
            if ok { self.apps.helperAnswered() } else { self.helperMissed() }
            if ok && !was { self.refreshStatus() }
        }
    }

    /// A budget or an alert was set, ended or fired.
    func appsChanged() { if apps.budgetCount > 0 { restoreNote = nil }; updateMenuBar(); activityChanged() }

    /// Gives back what the Mac-wide controls changed. App budgets are their own control: while one
    /// is set only the rest is released; otherwise everything is, as always.
    /// `byItself`: a profile or a comparison switching off, which nobody asked for just now. What
    /// the person switched off or took back then stays that way.
    func releaseMacControls(byItself: Bool = false, _ done: @escaping (HelperStatus?) -> Void) {
        guard byItself || max(apps.budgetCount, helperStatus?.appBudgetCount ?? 0) > 0 else { helper.releaseAll(done); return }
        var c = config; c.enabled = false; c.session = nil; c.clearHeldRequests()
        c.automatic = byItself ? true : nil
        helper.apply(c, done)
    }

    /// Publishes only what changed.
    private func reach(_ change: (inout HelperReach) -> Void) {
        var r = HelperReach(reachable: helperReachable, unreadable: helperUnreadable)
        change(&r)
        if helperUnreadable != r.unreadable { helperUnreadable = r.unreadable }
        if helperReachable != r.reachable { helperReachable = r.reachable }
    }

    func refreshStatus() {
        guard helperInstalled, !apps.example else { return }
        helper.status { [weak self] s in
            guard let self else { return }
            guard let s else {
                self.reach { $0.statusMissing() }
                return
            }
            if self.helperStatus != s { self.helperStatus = s } else { self.stops.heard = Date() }
            self.reach { $0.statusRead() }
            self.trials.lookForChangesByHand()
            self.followRestore(s)
            if self.settleOwedStop(s) { return }
            // A check or a calibration drives the helper with settings that are not the person's.
            if self.checking || self.calibrating || self.restoringCalibration { return }
            if !self.syncedFromHelper || !self.applying && self.applyWork == nil {
                // Adopt the helper's truth unless the user is mid-edit.
                if self.syncedFromHelper, self.config.enabled, !s.config.enabled, !s.lastEvent.isEmpty {
                    self.logEvent(.change, "Switched off outside the app: " + s.lastEvent)
                }
                if self.syncedFromHelper, self.fanCustom, !s.config.wantsFixedFans, !s.lastEvent.isEmpty {
                    self.logEvent(.change, "The fans are back with macOS: " + s.lastEvent)
                }
                if self.syncedFromHelper, LimitConfig.fansWereTakenBack(app: self.config, helper: s.config) { self.fansBeforeOverclock = (nil, nil) }
                if self.syncedFromHelper, self.overclockOn, !s.config.wantsOverclock {
                    self.fansBeforeOverclock = (nil, nil); self.gpuMemoryBeforeOverclock = nil
                    self.logEvent(.change, "Sustained performance ended: " + s.lastEvent)
                }
                let wasOn = self.config.enabled
                if !self.syncedFromHelper || self.config != s.config { self.config = s.config }
                // The helper switched off by itself (CLI, expired authorization): the display follows.
                if !self.config.enabled, self.optimizeOn { self.endOptimize() }
                // Limits that were on already (resumed after a restart, or set by plctl) dim the display too.
                if BoostRule.displayMustFollow(firstLook: !self.syncedFromHelper, wasOn: wasOn, isOn: self.config.enabled) { self.syncUserControls() }
                if !self.config.enabled { self.restoreManualSlidersIfNeeded() }
                if !self.helperRead { self.helperRead = true; self.goals.helperBack(); self.profiles.helperBack() }
                if !self.syncedFromHelper { self.syncedFromHelper = true; self.keepControlsInUse(); self.restoreGPUMemoryAtLaunch(); self.resumeOptimizeIfDue() }
            }
        }
    }

    // MARK: editing

    var isLimiting: Bool { config.enabled }

    // Every setter below ignores calls that change nothing. SwiftUI controls (sliders, pickers,
    // number fields) can report their current value again while redrawing; without this guard
    // that echo would push the app's whole config and overwrite newer settings in the helper
    // (seen in testing: a `plctl set` undone 2 s later by the open app).

    /// Who sets the limits, for the history.
    enum SetBy { case hand, profile(String), goal }
    func setEnabled(_ on: Bool, byItself: Bool = false, by who: SetBy = .hand) {
        guard on != config.enabled else { return }
        overclockAsking = false
        switchings += 1
        let preview = on ? nil : stopPreview(.limits)
        if on { calibrationGivesWay() } else { dropCalibration() }
        if on, checking { deviceCheck.stop() }          // it would measure the person's limits, not its own
        if on { forgetOverclock() }                     // the newest choice wins: limits end Overclock
        config.enabled = on
        guard on else {
            endOptimize()
            // The fans are their own control: a fixed speed chosen by hand stays when the CPU and
            // GPU limits are switched off, and the panel keeps showing it. Fans → Auto gives them back.
            let staysHeld = heldAlone && helperReachable && config.session != nil
            logEvent(.mode, OffWords.note(stays: preview?.stillHeld ?? []))
            guard staysHeld else { releaseNow(byItself: byItself); return }
            applyWork?.cancel(); applyWork = nil
            restoreUserControls(reason: "off")
            takeSlidersBack()
            applyNow(stopping: true)
            return
        }
        if !optimizeOn {
            let levels = "(CPU \(config.cpuLevel) %, GPU \(config.gpuLevel) %)."
            switch who {
            case .hand: logEvent(.mode, "Manual limits turned on " + levels)
            case .profile(let name): logEvent(.mode, "Profile “\(name)” switched limits on " + levels)
            case .goal: break                           // its own note has the levels
            }
        }
        // Turning management on is an explicit act: it opens a new session in the helper.
        // Everything sent later carries that session's number; after Off the number is dead,
        // so a late timer or callback cannot switch anything back on.
        guard helperReachable else { config.enabled = false; applying = false; return }     // an earlier Off may still be waiting: its answer no longer counts
        applying = true
        helper.beginSession(minutes: 2) { [weak self] gen in
            guard let self else { return }
            guard gen != 0, self.config.enabled else { self.applying = false; self.config.enabled = false; self.refreshStatus(); return }
            self.config.session = gen
            self.applyNow()
            self.syncUserControls()
            if self.optimizeOn { self.optimizeTick(force: true) }
        }
    }

    /// A GPU level the link should bring up to date. Without the permission there is nothing to bring:
    /// a control that only reports its value again must not end a link set with plctl.
    private var consentCoversLink: Bool { allowedGPULevel(config.cpuLevel) == config.cpuLevel }
    func setCPU(_ v: Int) {
        guard LimitConfig.clampLevel(v) != config.cpuLevel || (config.linked && config.gpuLevel != config.cpuLevel && consentCoversLink) else { return }
        calibrationGivesWay()
        takeOverFromOptimize()
        config.cpuLevel = LimitConfig.clampLevel(v)
        // Linked, the GPU follows, and that needs its limit to be allowed. Until then the CPU moves alone.
        if config.linked {
            if mayUse(.gpuPower, handingBack: config.cpuLevel >= 100) { config.gpuLevel = config.cpuLevel }
            else { config.linked = false; config.gpuLevel = 100 }
        }
        noteSliderChange()
        if config.enabled { scheduleApply() } else { pushConfigQuietly() }
    }
    func setGPU(_ v: Int) {
        guard LimitConfig.clampLevel(v) != config.gpuLevel, mayUse(.gpuPower, handingBack: LimitConfig.clampLevel(v) >= 100) else { return }
        calibrationGivesWay()
        takeOverFromOptimize()
        config.gpuLevel = LimitConfig.clampLevel(v)
        if config.linked { config.cpuLevel = config.gpuLevel }
        noteSliderChange()
        if config.enabled { scheduleApply() } else { pushConfigQuietly() }
    }
    func setLinked(_ on: Bool) {
        // A link makes every CPU level a GPU limit as well, so it waits for that limit to be allowed.
        guard on != config.linked, mayUse(.gpuPower, handingBack: !on) else { return }
        calibrationGivesWay()
        takeOverFromOptimize()
        config.linked = on
        if on { config.gpuLevel = config.cpuLevel }
        if config.enabled { scheduleApply(immediate: true) } else { pushConfigQuietly() }
    }
    func update(_ change: (inout LimitConfig) -> Void) {
        var c = config
        change(&c)
        guard c != config else { return }
        calibrationGivesWay()
        if !optimizeOn { c.automatic = nil }
        let newList = c.excludedApps != config.excludedApps
        config = c
        if config.enabled { scheduleApply() } else { pushConfigQuietly() }
        if newList { apps.exclusionsChanged() }
    }

    /// Store preferences in the helper even while limits are off.
    func pushConfigQuietly() {
        guard helperReachable else { return }
        var c = config; c.enabled = false
        helper.apply(c) { [weak self] s in if let s { self?.helperStatus = s } }
    }

    func scheduleApply(immediate: Bool = false) {
        applyWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.applyNow() }
        }
        applyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediate ? 0 : 0.35), execute: work)
    }

    /// `stopping`: something was switched off and the rest stays held. If no answer comes, it is told again (settleOwedStop).
    func applyNow(stopping: Bool = false) {
        applyWork = nil
        guard helperReachable else { return }
        applying = true
        let resumed = optimizeResuming
        helper.apply(config) { [weak self] s in
            guard let self else { return }
            self.applying = false
            self.optimizeResuming.subtract(resumed)
            if let s { self.helperStatus = s } else if stopping { self.stops.owed = OwedStop(session: self.config.session) }
        }
    }

    func releaseNow(byItself: Bool = false) {
        applyWork?.cancel(); applyWork = nil
        let session = config.session
        config.session = nil
        switchings += 1
        let asked = switchings
        takeSlidersBack()
        restoreUserControls(reason: "off")
        guard helperReachable else {
            // It is told all the same, and once more when it answers (settleOwedStop).
            applying = false; stops.owed = OwedStop(session: session, byItself: byItself)
            if helperInstalled { releaseMacControls(byItself: byItself) { _ in } }
            return
        }
        applying = true
        releaseMacControls(byItself: byItself) { [weak self] s in
            // Switched again meanwhile: the newer choice does its own work.
            guard let self, self.switchings == asked else { return }
            self.applying = false
            if let s { self.helperStatus = s; self.config.enabled = s.config.enabled } else { self.stops.owed = OwedStop(session: session, byItself: byItself) }
            if !self.restoreManualSlidersIfNeeded() { self.pushConfigQuietly() }
        }
    }

    /// Restore actions (also reachable while a chart or the rest of the window fails). The display
    /// is restored from the app's own journal, everything else by the helper.
    func retryRestore() {
        guard !stops.retrying else { return }
        restoreNote = nil; stops.retrying = true; stops.retryNote = nil
        if !HelperClient.readOnly { userCore.retryPending(); userFields = userCore.status() }
        guard helperInstalled else { retryAnswered(nil); return }
        helper.retryRestore { [weak self] s in if let s { self?.helperStatus = s }; self?.retryAnswered(s) }
    }
    func giveUpRestore(_ key: FieldKey) {
        restoreNote = nil
        guard userFields.contains(where: { $0.key == key }) else { helper.giveUpRestore(key) { [weak self] s in if let s { self?.helperStatus = s } }; return }
        if !HelperClient.readOnly { userCore.giveUp(key); userFields = userCore.status() }
    }

    /// One line that says who is managing the Mac right now (ManagerLine, in PerfLimiterShared).
    var managerLine: String {
        ManagerLine.text(status: helperStatus, reachable: helperReachable, overclockOn: overclockOn,
                         userHeld: userFields.filter { $0.state == .applied }.map(\.title), userPending: userFields.filter { $0.state == .restorePending }.map(\.title),
                         helperInstalled: helperInstalled, asking: askingFirst,
                         optimizeBand: optimizeOn ? optimizeDecision?.band.rawValue.capitalized ?? "starting" : nil, optimizePause: optimizePause)
    }
    /// The pill says "Limited" only while something is slowed or capped.
    var limitingNow: Bool { helperReachable && helperStatus?.limitsSomething == true }
    /// A helper that was there stopped answering: neither "Limited" nor "Auto" would be known to be true.
    /// Neither would they before the first answer.
    var stateUnknown: Bool { helperStatus == nil ? helperInstalled : !helperReachable }

    // MARK: user-session controls (display)

    /// Launch: undo anything a previous run of the app left behind, before anything else.
    func startUserControls() {
        if HelperClient.readOnly { return }       // a picture-rendering run changes nothing
        userCore.start(); userFields = userCore.status()
    }

    /// Applies or releases the brightness ceiling to match the switches. Only while PerfLimiter is on.
    func syncUserControls() {
        if HelperClient.readOnly { return }       // a picture-rendering run changes nothing
        // Before dimming: Extra brightness ends first, so the brightness to go back to is the person's own.
        if extraBrightness.on, let why = dimmingReason { extraBrightness.stop(why) }
        if config.enabled {
            // A preview on screen is left alone until it is answered or runs out.
            if ceilingPreview.value != nil { return }
            if userToken == nil || !userCore.isCurrent(userToken!) { userToken = userCore.beginSession() }
            if let t = userToken {
                if optimizeOn {
                    // Automatic: never takes back a brightness the person changed by hand.
                    if let b = optimizeBrightness { _ = userCore.apply(BuiltinBrightnessAdapter.key, .number(b), token: t) }
                    else if userCore.records.contains(where: { $0.key == BuiltinBrightnessAdapter.key }) { userCore.releaseField(BuiltinBrightnessAdapter.key) }
                } else if brightnessCeilingOn {
                    userCore.resume(BuiltinBrightnessAdapter.key)       // a new choice in the app is the latest word
                    _ = userCore.apply(BuiltinBrightnessAdapter.key, .number(ceilings.value(onAC: battery.onAC)), token: t)
                } else { userCore.releaseField(BuiltinBrightnessAdapter.key) }
            }
        } else if userCore.mode == .managing { restoreUserControls(reason: "off") }
        userFields = userCore.status()
    }
    var dimmingReason: String? {
        BoostRule.dimmingReason(limitsOn: config.enabled, ceilingOn: brightnessCeilingOn, optimizeOn: optimizeOn, optimizeDims: optimizeBrightness != nil)
    }
    var ceilings: BrightnessCeilings { BrightnessCeilings(adapter: brightnessCeilingAdapter, battery: brightnessCeiling) }

    /// The adapter was connected or removed: the other ceiling applies. A brightness the person set
    /// by hand stays theirs.
    func followPowerSource() {
        guard !HelperClient.readOnly, config.enabled, brightnessCeilingOn, !optimizeOn, ceilingPreview.value == nil, let t = userToken else { return }
        observeUserControls()
        let key = BuiltinBrightnessAdapter.key
        if userCore.status().first(where: { $0.key == key })?.state != .userOverride {
            userCore.releaseField(key)
            _ = userCore.apply(key, .number(ceilings.value(onAC: battery.onAC)), token: t)
        }
        userFields = userCore.status()
    }

    /// The ceiling of the power source in use is on the screen already, so there is nothing to preview or to go back to.
    func mayPreviewCeiling(onAC: Bool) -> Bool { config.enabled && !optimizeOn && battery.onAC != onAC }
    func ceilingPreviewHelp(onAC: Bool) -> String {
        guard config.enabled, !optimizeOn else { return "Works while limits are on and Optimize is off." }
        return battery.onAC == onAC ? "This ceiling is in use now, so the slider shows it at once." : "Shows this ceiling for a few seconds."
    }
    /// Shows a ceiling for a few seconds; it goes away unless kept.
    func previewCeiling(_ value: Double) {
        guard !HelperClient.readOnly, config.enabled, !optimizeOn, let t = userToken else { return }
        ceilingPreviewNote = ceilingPreview.start(value, on: userCore, key: BuiltinBrightnessAdapter.key, token: t, now: ProcessInfo.processInfo.systemUptime)
        userFields = userCore.status()
        DispatchQueue.main.asyncAfter(deadline: .now() + CeilingPreview.seconds + 0.2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.ceilingPreview.expire(on: self.userCore, key: BuiltinBrightnessAdapter.key, now: ProcessInfo.processInfo.systemUptime) else { return }
                self.syncUserControls()
            }
        }
    }
    func keepPreview() {
        guard let v = ceilingPreview.keep() else { return }
        if battery.onAC { brightnessCeilingAdapter = v } else { brightnessCeiling = v }
        if !brightnessCeilingOn { brightnessCeilingOn = true }
    }
    func revertPreview() {
        ceilingPreview.revert(on: userCore, key: BuiltinBrightnessAdapter.key)
        syncUserControls()
    }
    /// The keyboard shortcuts: the ceiling of the current power source, in steps.
    func stepCeiling(_ by: Double) {
        let next = BrightnessCeilings.stepped(ceilings.value(onAC: battery.onAC), by: by)
        if battery.onAC { brightnessCeilingAdapter = next } else { brightnessCeiling = next }
    }

    func resumeBrightnessField() { userCore.resume(BuiltinBrightnessAdapter.key); userFields = userCore.status() }
    func restoreUserControls(reason: String) {
        if HelperClient.readOnly { return }       // a picture-rendering run changes nothing
        userCore.turnOff(reason: reason); userToken = nil
        userFields = userCore.status()
    }
    /// A manual brightness change wins: noticed here, never fought.
    private func observeUserControls() {
        guard userCore.mode == .managing else { return }
        // While somebody looks, the time of the last look is kept true as well.
        if !userCore.observe().isEmpty || panelVisible || settingsVisible { userFields = userCore.status() }
    }

    // MARK: helper install

    /// What the panel says about an outdated helper: its real state, unless the first answer is still on its way.
    var updateCard: HelperAccess { askingFirst ? .updateAvailable : helperAccess }

    /// Said before "Update Helper…" is pressed. Only a helper that reports `endedBecause` keeps its limits'
    /// owner, and only then can it switch them back on.
    var helperUpdateNote: String? {
        guard helperOutdated, helperReachable else { return nil }
        let budgets: Int = max(apps.budgetCount, helperStatus?.appBudgetCount ?? 0)
        return HelperAccess.updateNote(limits: config.enabled, others: heldAlone || overclockOn || budgets > 0,
                                       comesBack: config.resumeAfterRestart == true && !config.temporaryLevels && helperStatus?.endedBecause != nil)
    }

    func installHelper() {
        installing = true
        installMessage = "Waiting for administrator approval…"
        HelperInstaller.install { [weak self] ok, out in
            guard let self else { return }
            self.installing = false
            self.installMessage = ok ? "Helper installed." : (out.contains("-128") ? "Cancelled." : "Install failed: \(out)")
            self.helperInstalled = HelperInstaller.isInstalled
            self.helperOutdated = self.helperInstalled && !HelperInstaller.bundledHelperVersionMatches      // still true after "Cancel"
            self.helperUnreadable = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.beat(); self.refreshStatus() }
        }
    }

    func uninstallHelper() {
        installing = true
        installMessage = "Restoring defaults and removing the helper…"
        HelperInstaller.uninstall { [weak self] ok, out in self?.uninstallEnded(ok: ok, output: out, installed: HelperInstaller.isInstalled) }
    }
    /// After "Cancel" the helper is still there and still holds what it held: nothing here changes then.
    func uninstallEnded(ok: Bool, output: String, installed: Bool) {
        installing = false
        installMessage = ok ? "Helper removed. macOS manages performance." : (output.contains("-128") ? "Cancelled." : "Uninstall failed: \(output)")
        helperInstalled = installed
        guard ok || !installed else { refreshStatus(); return }
        helperOutdated = false
        helperReachable = false
        helperStatus = nil
        dropCalibration()                                      // its copy from before would bring all of this back
        forgetOverclock()
        config.enabled = false; config.session = nil
        config.clearHeldRequests()
        endOptimize()
        takeSlidersBack()
        restoreUserControls(reason: "helper removed")          // the display is held by the app, not by the helper
    }

    // MARK: GPU calibration

    /// Runs a 6-second full-GPU load with the GPU cap removed and stores the peak power as "100 %".
    func calibrateGPU() {
        guard helperReachable, !calibrating else { return }
        guard apps.budgetCount == 0 else { calibrationMessage = "Release all app budgets first (Apps window): they would change the measurement."; return }
        guard OwnWork.allowed(ProcessInfo.processInfo.thermalState) else { calibrationMessage = GPUMeasurement.tooHot; return }
        calibrating = true
        calibrationMessage = "Measuring full GPU power for 6 seconds…"
        let restore = config
        calibrationRun += 1
        let run = calibrationRun
        calibrationRestore = restore
        helper.apply(config.calibrationProbe()) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.calibrationRun == run else { return }
                // macOS may report the mode as lifted a moment after the helper has asked for that.
                for _ in 0..<10 where ProcessInfo.processInfo.isLowPowerModeEnabled { try? await Task.sleep(nanoseconds: 500_000_000) }
                guard self.calibrationRun == run else { return }
                if ProcessInfo.processInfo.isLowPowerModeEnabled {
                    self.endCalibration(restoring: restore)
                    self.calibrationMessage = "Low Power Mode is on, and it lowers GPU clocks. Switch it off in System Settings → Battery, then calibrate again. Nothing was changed."
                } else { self.measureGPUPeak(run: run, then: restore) }
            }
        }
    }

    func cancelCalibration() {
        guard calibrating, let restore = calibrationRestore else { return }
        endCalibration(restoring: restore)
        calibrationMessage = "Calibration cancelled; 100 % stays at \(Int(restore.gpuReferenceWatts.rounded())) W."
    }

    /// The load stops and nothing is asked for again: Off and Restore everything do not wait for it.
    func dropCalibration() {
        guard calibrating else { return }
        calibrationRun += 1
        calibrationTimer?.invalidate(); calibrationTimer = nil
        burner?.stop(); burner = nil
        calibrationRestore = nil
        calibrating = false
        calibrationMessage = "Calibration stopped. The figure for 100 % is as it was."
    }

    /// Something was chosen by hand meanwhile. The settings go back first, so that the new choice is made on them
    /// and no copy from before the run overwrites it. Called before the choice is written down.
    func calibrationGivesWay() {
        guard calibrating else { return }
        endCalibration(restoring: config)
    }

    /// The load stops and the settings from before are asked for again.
    private func endCalibration(restoring restore: LimitConfig, done: ((HelperStatus?) -> Void)? = nil) {
        dropCalibration()
        config = restore
        restoringCalibration = true
        helper.apply(restore) { [weak self] s in
            self?.restoringCalibration = false
            if let s { self?.helperStatus = s }
            done?(s)
        }
    }

    private func measureGPUPeak(run: Int, then restore: LimitConfig) {
        let burner = GPUBurner()
        self.burner = burner
        burner.start()
        var peak = 0.0
        var ticks = 0
        var hot = false
        calibrationTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            Task { @MainActor in
                guard self.calibrationRun == run else { return }
                ticks += 1
                if !OwnWork.allowed(ProcessInfo.processInfo.thermalState) { hot = true }
                if ticks > 2, self.sample.quality(of: .gpu) != .unavailable { peak = max(peak, self.sample.gpuPowerW) }
                guard ticks >= 12 else { return }
                // A reading taken while hot reads low: it neither replaces the figure nor counts as measured.
                let result = GPUMeasurement.result(peakWatts: peak, previousWatts: restore.gpuReferenceWatts, hot: hot)
                let measured: Double? = !hot && peak.isFinite && peak > 5 ? peak.rounded() : nil
                var c = restore
                c.gpuReferenceWatts = result.referenceWatts
                self.calibrationMessage = "Saving the measurement…"
                self.endCalibration(restoring: c) { status in
                    // The helper has the last word: on a hot Mac it does not lower the figure.
                    let kept = status?.config.gpuReferenceWatts ?? c.gpuReferenceWatts
                    self.config.gpuReferenceWatts = kept
                    self.calibrationMessage = hot ? result.message : GPUCalibration.result(measured: measured, kept: kept)
                    if let m = measured, kept <= m + 0.5 { self.record(calibration: m, source: .measured) }
                }
            }
        }
    }

    /// The figure typed into the field.
    func setGPUReference(_ watts: Double) {
        guard watts != config.gpuReferenceWatts else { return }
        update { $0.gpuReferenceWatts = watts }
        record(calibration: watts, source: .typed)
    }
    private func record(calibration watts: Double, source: GPUCalibration.Source) {
        calibrationRecord = GPUCalibration(watts: watts, date: Date(), source: source, system: ProcessInfo.processInfo.operatingSystemVersionString)
    }

    func mechanism(_ id: String) -> MechanismStatus? { helperStatus?.mechanisms.first { $0.id == id } }
}
