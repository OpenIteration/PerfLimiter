// Every page of Settings, the panel in its main states, the Apps window and the first-run cards with made-up data, for looking
// at the whole app at once. Nothing of this Mac is shown: the chip, the readings, the history and the apps are invented.
//   CFFIXED_USER_HOME=<empty folder> PERFLIMITER_SNAPSHOT_DIR=<folder> PERFLIMITER_SNAPSHOT_ISOLATED=1 PERFLIMITER_APPS=example \
//   PERFLIMITER_PICTURES=<folder> swift test --filter LooksPictures
// PERFLIMITER_SNAPSHOT_CONTRAST=1 draws them with Increase Contrast; PERFLIMITER_LOOKS=light|dark|largest draws one kind only.
import Testing
import SwiftUI
import AppKit
@testable import PerfLimiterCore
@testable import PerfLimiterShared
@testable import PerfLimiter

private let env = ProcessInfo.processInfo.environment
private let apart = env["PERFLIMITER_PICTURES"] != nil && env["CFFIXED_USER_HOME"] != nil && HelperClient.pictures && HelperClient.isolated && env["PERFLIMITER_APPS"] == "example"

@MainActor enum MadeUp {
    static func chip() -> ChipInfo {
        var c = ChipInfo()
        c.name = "Apple M9 Example"; c.generation = 9; c.modelID = "Mac0,1"; c.performanceCores = 12; c.efficiencyCores = 4; c.gpuCores = 40; c.gpuDriver = "ExampleDriver"
        c.memoryGB = 48; c.hasGPUPowerCap = true; c.hasNeuralEngine = true; c.hasSMCPower = true; c.fanCount = 2
        return c
    }
    static func field(_ name: String, _ scope: String, _ title: String, _ was: ControlValue, _ now: ControlValue, _ method: String, state: FieldState = .applied, note: String = "") -> FieldStatus {
        FieldStatus(key: FieldKey(name, scope: scope), title: title, unit: "", capability: .direct, method: method, original: was, requested: now, applied: now, state: state, note: note, lastCheck: Date().addingTimeInterval(-2))
    }
    static func helper(limits: Bool, pending: Bool = false) -> HelperStatus {
        var s = HelperStatus()
        s.applied = limits; s.fansAlone = true; s.perFanSpeeds = true; s.overclockAvailable = true; s.highPowerSupported = true; s.appBudgets = 1; s.perControlSwitch = true
        s.gpuMemoryRange = GPUMemoryRange(totalMB: 49_152, defaultMB: 36_864); s.gpuMemoryLimitMB = 0
        s.gpuCapW = limits ? 34 : nil; s.totalCores = 16; s.onlineCores = 16
        s.fields = [field("gpu.cap", "system", "GPU power cap", .systemManaged, limits ? .number(34_000) : .systemManaged, "Firmware power target", state: pending ? .restorePending : limits ? .applied : .managedByMacOS, note: pending ? "The driver did not accept the value." : ""),
                    field("power.mode", "ac", "Low Power Mode (adapter)", .number(0), .number(0), "macOS setting", state: .managedByMacOS)]
        s.mechanisms = [MechanismStatus(id: "gpu", title: "GPU power cap", kind: .real, available: true, active: limits, detail: limits ? "34 W, read back" : "No limit"),
                        MechanismStatus(id: "budget", title: "CPU time budget", kind: .approximate, available: true, active: limits, detail: limits ? "Heavy apps pause for moments" : "Not in use"),
                        MechanismStatus(id: "low", title: "Low Power Mode", kind: .real, available: true, active: false, detail: "Off")]
        return s
    }
    /// Controls of their own that stay when limits go off: a fixed fan speed and a GPU memory size.
    static func holdMore(_ m: AppModel, memory: Bool = true) {
        m.config.fanRPM = 3000
        for i in 0..<2 { m.fans[i].actualRPM = 3000; m.fans[i].targetRPM = 3000; m.fans[i].mode = 1; m.helperStatus?.fields?.append(field("fan.speed", "\(i)", "Fan \(i + 1) speed", .systemManaged, .number(3000), "Fan controller")) }
        m.sample.fanRPM = [3000, 3000]
        if memory { m.config.gpuMemoryMB = 40_960; m.helperStatus?.gpuMemoryLimitMB = 40_960; m.helperStatus?.fields?.append(field("gpu.memory", "system", "GPU memory limit", .number(0), .number(40_960), "macOS setting")) }
        m.helperStatus?.config = m.config
    }
    static func sample(onAC: Bool = true) -> TelemetrySample {
        var s = TelemetrySample()
        s.date = Date(); s.cpuUsage = 0.21; s.gpuUsage = 0.64; s.totalCores = 16; s.onlineCores = 16; s.cpuPowerW = 7.8; s.gpuPowerW = 26.1; s.gpuPowerRead = true; s.anePowerRead = true; s.anePowerW = 0.3; s.aneActivity = 0.04
        s.socPowerW = 35.6; s.systemPowerW = 48; s.pClusterMHz = 2900; s.eClusterMHz = 1700; s.gpuMHz = 920; s.socTempC = 58; s.socTempMaxC = 66; s.memUsedGB = 24; s.memTotalGB = 48; s.dramPowerW = 0.7; s.fanRPM = [1400, 1420]
        s.batteryPercent = 0.8; s.onAC = onAC; s.batteryCharging = false
        s.perCoreUsage = [0.5, 0.6, 0.7, 0.5, 0.08, 0.13, 0.18, 0.23, 0.28, 0.08, 0.13, 0.18, 0.23, 0.28, 0.08, 0.13]
        return s
    }
    static func battery(onAC: Bool = true) -> BatteryReading {
        var b = BatteryReading(facts: BatteryFacts(hasBattery: true, modelIdentifier: "Mac0,1", chargePercent: 80, maxCapacityPercent: 91, cycleCount: 94, condition: .normal))
        b.takenAt = Date(); b.onAC = onAC; b.adapterWatts = onAC ? 140 : nil; b.batteryWatts = onAC ? 0 : -22; b.batteryVolts = 12.6; b.remainingWh = 58; b.minutesRemaining = onAC ? nil : 158
        return b
    }
    static let balanced = Decision(band: .balanced, changed: false, announce: nil, actions: [], skipped: [], reduceOwnWork: false, why: "Battery at 48 %: Balanced.")
    static var evening: Date { Calendar.current.date(bySettingHour: 17, minute: 30, second: 0, of: Date())! }
    static func model(limits: Bool = false, linked: Bool = false, helper on: Bool = true, size: TextSize = .standard, onAC: Bool = true, apps: Bool = true, filled: Bool = true) -> AppModel {
        _ = NSApplication.shared
        let m = AppModel(helper: HelperClient())
        m.stopMonitoring()
        m.chip = chip(); m.sample = sample(onAC: onAC); m.battery = battery(onAC: onAC); m.textSize = size
        for x in 0..<90 {
            let v = 0.2 + 0.08 * sin(Double(x) * 0.35), g = x < 40 ? 0.15 + 0.03 * sin(Double(x)) : 0.62 + 0.05 * sin(Double(x) * 0.5)
            m.cpuHistory.push(v); m.gpuHistory.push(g); m.aneHistory.push(0.04); m.memHistory.push(0.5); m.cpuPowerHistory.push(v * 37); m.gpuPowerHistory.push(g * 42); m.tempHistory.push(48 + g * 15); m.systemPowerHistory.push(18 + g * 45)
        }
        m.config = LimitConfig(); m.config.enabled = limits; m.config.linked = linked; m.config.cpuLevel = 60; m.config.gpuLevel = 50; m.config.gpuReferenceWatts = 68
        m.helperInstalled = on; m.helperReachable = on; m.helperOutdated = false; m.helperRead = on; m.helperStatus = on ? helper(limits: limits) : nil
        if on { m.helperStatus?.config = m.config }
        m.fans = [FanInfo(index: 0, minRPM: 1350, maxRPM: 5777, actualRPM: 1400, targetRPM: 1400, mode: 0), FanInfo(index: 1, minRPM: 1350, maxRPM: 5777, actualRPM: 1420, targetRPM: 1420, mode: 0)]
        m.fansReadAt = Date(); m.reminderText = nil; m.restoreNote = nil; m.onboarding = nil; m.askAboutLogin = false
        m.hardware = [HardwareItem(id: "cpu", symbol: "cpu", name: "Apple M9 Example CPU", detail: "12 performance + 4 efficiency cores", control: .limitsPage("CPU time budget")),
                      HardwareItem(id: "gpu-1", symbol: "square.stack.3d.up.fill", name: "Apple M9 Example GPU", detail: "40 cores", control: .limitsPage("Power target")),
                      HardwareItem(id: "ane", symbol: "brain", name: "Neural Engine", detail: "Activity is estimated from its power draw", control: .readOnly("macOS offers no way to limit it.")),
                      HardwareItem(id: "mem", symbol: "memorychip", name: "Memory", detail: "48 GB, shared by CPU and GPU", control: .readOnly("macOS manages memory.")),
                      HardwareItem(id: "fan-0", symbol: "fan", name: "Fan 1", detail: "1,350–5,777 rpm", control: .fans), HardwareItem(id: "fan-1", symbol: "fan", name: "Fan 2", detail: "1,350–5,777 rpm", control: .fans),
                      HardwareItem(id: "display-1", symbol: "laptopcomputer", name: "Built-in display", detail: "Screen", control: .displayPage("Brightness ceiling (experimental)"), mode: "3000 × 2000, 120 Hz"),
                      HardwareItem(id: "power-1", symbol: "battery.75percent", name: "Battery", detail: "Built-in", control: .batteryPage("Read-only, with a charge reminder"))]
        settle(m, onAC: onAC)
        if m.apps.example { AppsExample.fill(m.apps, chosen: nil, rules: apps) }
        if filled {
            let end = m.sample.date
            var ago = 26.0 * 3600
            while ago >= 0 {
                let asleep = (9.0 * 3600...17 * 3600).contains(ago) || (640.0...760).contains(ago), step = ago > 1000 ? 30.0 : 1
                if !asleep { m.history.add(HistorySample(time: end.addingTimeInterval(-ago), values: ReplayExample.values(ago), every: step)) }
                ago -= step
            }
            for (ago, kind, text) in [(6 * 3600, .charger, "Power adapter connected at 71 %."), (560, .thermal, "macOS reports thermal pressure (fair)."), (300, .mode, "Manual limits turned on (CPU 100 %, GPU 40 %).")] as [(Double, HistoryEvent.Kind, String)] {
                m.history.log(HistoryEvent(time: end.addingTimeInterval(-ago), kind: kind, text: text))
            }
        }
        return m
    }
    /// Pages read the Mac again when they appear. Called right before a picture is taken, so that no real figure is in it.
    static func settle(_ m: AppModel, onAC: Bool) {
        m.officialHealth = nil; m.officialHealthAt = .distantFuture
        m.battery = battery(onAC: onAC); m.pageRates = nil
        m.memory = MemoryBreakdown(internalPages: 15 << 16, purgeablePages: 1 << 16, wiredPages: 5 << 16, compressorPages: 5 << 16, externalPages: 9 << 16, pageSize: 16384, totalBytes: 48 << 30)
        GPUMemoryUse.read = { 6_144 }
    }
    static let everyday = PowerSettings(custom: "Battery Power:\n displaysleep 5\n womp 0\nAC Power:\n displaysleep 0\n womp 1\n").rows

    /// Draws a view in a window that is never put on screen.
    static func shoot(_ v: some View, _ name: String, size: NSSize? = nil, dark: Bool, wait: Double = 0.6, last: () -> Void = {}) async {
        let host = NSHostingView(rootView: v.background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: size ?? host.fittingSize)
        let w = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = host.appearance; w.contentView = host
        for i in 0..<5 {
            if i >= 3 { last() }
            host.layoutSubtreeIfNeeded(); try? await Task.sleep(nanoseconds: UInt64(wait / 5 * 1e9))
        }
        last(); host.layoutSubtreeIfNeeded()
        if size == nil { host.frame.size = host.fittingSize; host.layoutSubtreeIfNeeded() }
        guard let folder = env["PERFLIMITER_PICTURES"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        w.contentView = nil
    }
}

@MainActor @Suite(.serialized, .enabled(if: apart)) struct LooksPictures {
    private var kinds: [(String, Bool, TextSize)] {
        [("light", false, .standard), ("dark", true, .standard), ("largest", false, .largest)].filter { env["PERFLIMITER_LOOKS"] == nil || env["PERFLIMITER_LOOKS"] == $0.0 }
    }
    private static let heights: [String: CGFloat] = ["general": 2500, "limits": 1700, "profiles": 1300, "goals": 1300, "ai": 1500, "optimize": 1500, "battery": 1900, "history": 1700, "replay": 1500,
                                                    "hardware": 1900, "monitor": 1500, "check": 900, "helper": 560, "about": 2600, "support": 700]
    @Test func settings() async {
        for (t, dark, size) in kinds {
            for page in SettingsPage.allCases {
                let m = MadeUp.model(limits: true, size: size); m.settingsTab = page.rawValue
                let h = (Self.heights[page.rawValue] ?? 1200) * (size == .largest ? 2.2 : 1)
                await MadeUp.shoot(SettingsView(tall: h).environmentObject(m), "page-\(page.rawValue)-\(t)", size: NSSize(width: 900 * min(size.scale, 1.4), height: h), dark: dark) { MadeUp.settle(m, onAC: true); m.everydaySettings = MadeUp.everyday }
            }
        }
    }
    @Test func panel() async {
        for (t, dark, size) in kinds {
            func draw(_ name: String, _ m: AppModel) async { await MadeUp.shoot(PopoverView().environmentObject(m), "panel-\(name)-\(t)", dark: dark) { MadeUp.settle(m, onAC: m.sample.onAC) } }
            await draw("idle", MadeUp.model(size: size, apps: false))
            await draw("limits", MadeUp.model(limits: true, size: size))
            let linked = MadeUp.model(limits: true, linked: true, size: size, apps: false); linked.helperStatus?.gpuCapW = 41; await draw("linked", linked)
            let awake = MadeUp.model(size: size, apps: false); awake.keepAwakeEnds = MadeUp.evening; await draw("awake", awake)
            await draw("no-helper", MadeUp.model(helper: false, size: size, apps: false))
            let goal = MadeUp.model(size: size, onAC: false, apps: false); goal.goals.preview(goal.goals.goals.first { $0.task == .batteryDeadline } ?? goal.goals.goals[0]); goal.goals.start(); goal.config.enabled = true; goal.helperStatus = MadeUp.helper(limits: true); goal.helperStatus?.config = goal.config; goal.helperStatus?.gpuCapW = 41; await draw("goal", goal)
            let pending = MadeUp.model(size: size, apps: false); pending.helperStatus = MadeUp.helper(limits: false, pending: true); await draw("pending", pending)
            let silent = MadeUp.model(limits: true, size: size); silent.helperReachable = false; await draw("silent", silent)
            let ask = MadeUp.model(size: size, apps: false); ask.activationAsking = true; await draw("asking", ask)
            let update = MadeUp.model(limits: true, size: size, apps: false); update.helperOutdated = true; await draw("update", update)
            let open = MadeUp.model(limits: true, size: size, apps: false); open.showDetails = true; await draw("details", open)
            let sustained = MadeUp.model(size: size, apps: false); sustained.config.overclock = true; sustained.helperStatus?.highPowerMode = true; await draw("sustained", sustained)
            let held = MadeUp.model(limits: true, size: size, apps: false); MadeUp.holdMore(held); await draw("limits-held", held)
            let fans = MadeUp.model(size: size, apps: false); MadeUp.holdMore(fans, memory: false); await draw("fans-held", fans)
            let optimize = MadeUp.model(limits: true, size: size, onAC: false, apps: false); optimize.optimizeOn = true; optimize.config.cpuLevel = 100; optimize.config.gpuLevel = 60
            optimize.optimizeDecision = MadeUp.balanced; optimize.helperStatus?.config = optimize.config; await draw("optimize", optimize); optimize.optimizeOn = false
            for step in OnboardingStep.allCases { let m = MadeUp.model(helper: step != .login, size: size, apps: false); m.onboarding = step; if step == .login { m.askAboutLogin = true }; await draw("first-\(step)", m) }
        }
    }
    /// The Goals page with a preview and after a deletion, and Compare runs with a close runner-up.
    @Test func goalsAndRuns() async {
        for (t, dark, size) in kinds {
            func page(_ name: String, _ m: AppModel) async {
                m.settingsTab = "goals"; let h = 1500 * (size == .largest ? 2.0 : 1)
                await MadeUp.shoot(SettingsView(tall: h).environmentObject(m), "goals-\(name)-\(t)", size: NSSize(width: 900 * min(size.scale, 1.4), height: h), dark: dark) { MadeUp.settle(m, onAC: true) }
            }
            let gone = MadeUp.model(size: size, filled: false); gone.goals.delete(gone.goals.goals[3]); await page("deleted", gone)
            let seen = MadeUp.model(size: size, filled: false); seen.goals.preview(seen.goals.goals[3]); await page("preview", seen)
            let desk = RunDesk()
            func row(_ target: String, _ speed: String, _ watts: String) -> String { #"{"gpuTargetPct": \#(target), "runs": 5, "decodeTps": \#(speed), "promptTps": 1000, "chipW": \#(watts), "decodeTpsSpread": 1, "promptTpsSpread": 20, "chipWSpread": 4}"# }
            desk.take(Data((#"{"schema": "perflimiter.comparison.v1", "source": "local-summary", "scope": "chip-during-generation", "targetKind": "mac-gpu-calibrated-percent", "cohort": "example", "rows": ["#
                + [row("null", "100", "80"), row("80", "98", "64"), row("70", "95", "61"), row("50", "82", "48")].joined(separator: ",") + "]}").utf8))
            desk.comparable = true; desk.confirm()
            await MadeUp.shoot(CompareRunsPage(desk: desk).appAccessibility(size).frame(width: 640 * min(size.scale, 1.4), height: 860 * size.scale), "compare-\(t)", dark: dark)
        }
    }
    @Test func appsWindow() async {
        for (t, dark, size) in kinds {
            func draw(_ name: String, _ m: AppModel) async { await MadeUp.shoot(AppsWindow(apps: m.apps).environmentObject(m), "apps-\(name)-\(t)", size: NSSize(width: 860 * min(size.scale, 1.4), height: 700 * min(size.scale, 1.4)), dark: dark) }
            let m = MadeUp.model(size: size, filled: false); await draw("list", m)
            AppsExample.fill(m.apps, chosen: 1); await draw("chosen", m)
            AppsExample.fill(m.apps, chosen: 7, rules: false); await draw("plain", m)
        }
    }
}
