// The card for what is not back yet, and the preview of each way to stop, with made-up readings.
import Testing
import SwiftUI
import AppKit
import PerfLimiterShared
@testable import PerfLimiter
@testable import PerfLimiterCore      // for the memberwise FieldStatus

@MainActor enum StopSamples {
    static func field(_ name: String, _ scope: String, _ title: String, _ state: FieldState, _ was: ControlValue, _ now: ControlValue, _ note: String = "", age: TimeInterval = 2) -> FieldStatus {
        FieldStatus(key: FieldKey(name, scope: scope), title: title, unit: "", capability: .direct, method: "test", original: was, requested: now, applied: now,
                    state: state, note: note, lastCheck: Date().addingTimeInterval(-age))
    }
    static func status(fans: Int = 2, pending: Bool = false, denied: Bool = false, age: TimeInterval = 2) -> HelperStatus {
        var s = HelperStatus()
        s.config.enabled = true; s.config.linked = false; s.config.cpuLevel = 40; s.config.gpuLevel = 50; s.config.gpuReferenceWatts = 60; s.applied = true; s.fansAlone = true
        s.config.gpuMemoryMB = 40_960; s.gpuMemoryLimitMB = 40_960; s.lowPowerMode = true; s.appBudgetCount = 2; s.gpuCapW = denied ? nil : 30
        if fans > 0 { s.config.fanRPM = 3000 }
        s.fields = [field("gpu.cap", "system", "GPU power cap", denied ? .managedByMacOS : pending ? .restorePending : .applied, .systemManaged, .number(30_000), pending ? "The driver did not accept the value (permission denied)." : "", age: age),
                    field("power.mode", "ac", "Energy mode (adapter)", .applied, .number(0), .number(1), age: age),
                    field("gpu.memory", "system", "GPU memory", .applied, .number(0), .number(40_960), age: age)]
            + (0..<fans).map { field("fan.speed", "\($0)", "Fan \($0 + 1) speed", pending ? .restorePending : .applied, .systemManaged, .number(3000), pending ? "The fan did not go back yet." : "", age: age) }
        return s
    }
    static func facts(_ s: HelperStatus?, answering: Bool = true, asking: Bool = false, installed: Bool = true) -> RecoveryFacts {
        RecoveryFacts(status: s, config: s?.config ?? LimitConfig(), installed: installed, answering: answering, asking: asking)
    }
}

@MainActor @Suite struct StopPreviewViews {
    private func card(_ f: RecoveryFacts, _ a: StopAction = .limits) -> StopPreviewCard {
        StopPreviewCard(choices: [.goal, .limits, .everything], chosen: a, preview: .of(a, f), close: {})
    }
    /// Every state a person can meet, in both looks and at the largest text. Nothing may be cut off sideways.
    @Test func thePreviewFitsInEveryState() {
        // A virtual machine: no cap, no fans, no energy mode; only the CPU time budget works there.
        var machine = StopSamples.status(fans: 0); machine.fields = []; machine.config.gpuLevel = 100; machine.config.gpuMemoryMB = nil; machine.gpuCapW = nil; machine.lowPowerMode = false; machine.appBudgetCount = 0; machine.config.lowPowerModeAtOrBelow = nil
        // Several displays: only the built-in one is ever dimmed or brightened, and the row says which.
        var displays = StopSamples.facts(StopSamples.status(fans: 1))
        displays.userFields = [StopSamples.field("display.brightness", "builtin", "Built-in display brightness", .applied, .number(80), .number(55))]
        displays.extraBrightness = true; displays.keepAwake = true
        #expect(StopPreview.of(.limits, StopSamples.facts(machine)).givesBack.map(\.id) == ["cpu.budget"])
        #expect(StopPreview.of(.limits, displays).givesBack.contains { $0.title == "Brightness ceiling, built-in display" })
        var listed = HelperStatus(); listed.fields = []
        let cases: [(String, RecoveryFacts)] = [
            ("limits", StopSamples.facts(StopSamples.status())), ("one-fan", StopSamples.facts(StopSamples.status(fans: 1))), ("fanless", StopSamples.facts(StopSamples.status(fans: 0))),
            ("silent", StopSamples.facts(StopSamples.status(), answering: false)), ("loading", StopSamples.facts(nil, answering: false, asking: true)),
            ("denied", StopSamples.facts(StopSamples.status(denied: true))), ("pending", StopSamples.facts(StopSamples.status(pending: true))),
            ("no-helper", StopSamples.facts(nil, installed: false)), ("empty", StopSamples.facts(listed)), ("too-old", StopSamples.facts(HelperStatus())),
            ("vm", StopSamples.facts(machine)), ("displays", displays),
        ]
        for (name, f) in cases {
            for a in [StopAction.limits, .everything] {
                let small = render(card(f, a), width: 332, name: "preview-\(name)-\(a.rawValue)-dark")
                #expect(small.width == 332 && small.height > 100 && small.height < 900, "\(name) \(small)")
            }
            _ = render(card(f), width: 332, name: "preview-\(name)-light", dark: false)
        }
        // A profile over limits of the person's own: what they do not hold goes back, the rest changes or stays.
        var goal = cases[0].1
        goal.goal = GoalInForce(kind: "Profile", name: "Battery saver", returnsTo: Levels(on: true, cpu: 80, gpu: 80), hold: LevelsHold(gpuWatts: 48, pausesApps: true))
        for dark in [true, false] { #expect(render(card(goal, .goal), width: 332, name: "preview-goal-own-levels-\(dark ? "dark" : "light")", dark: dark).height < 900) }
        let large = render(card(cases[0].1).environment(\.textScale, 2), width: 664, name: "preview-limits-200", dark: false)
        #expect(large.width == 664)
    }
    @Test func theCardForWhatIsNotBack() throws {
        let state = StopState()
        let one = try #require(PendingNotice.of(StopSamples.facts(StopSamples.status(fans: 0, pending: true))))
        let many = try #require(PendingNotice.of(StopSamples.facts(StopSamples.status(pending: true))))
        let silent = try #require(PendingNotice.of(StopSamples.facts(StopSamples.status(pending: true), answering: false)))
        var broken = HelperStatus(); broken.recordUnreadable = true
        let record = try #require(PendingNotice.of(StopSamples.facts(broken)))
        for dark in [true, false] {
            for (name, n) in [("one", one), ("many", many), ("silent", silent), ("record", record)] {
                #expect(render(PendingRestoreCard(notice: n, state: state), width: 332, name: "pending-\(name)-\(dark ? "dark" : "light")", dark: dark).width == 332)
            }
        }
        let closed = render(PendingRestoreCard(notice: many, state: state), width: 332, name: "pending-closed")
        state.steps = true
        #expect(render(PendingRestoreCard(notice: many, state: state), width: 332, name: "pending-steps").height > closed.height)
        state.steps = false; state.retryNote = "Tried again at 15:07, still not back."
        for dark in [true, false] { _ = render(PendingRestoreCard(notice: one, state: state), width: 332, name: "pending-retried-\(dark ? "dark" : "light")", dark: dark) }
        state.retrying = true
        _ = render(PendingRestoreCard(notice: one, state: state), width: 332, name: "pending-retrying")
        state.retrying = false; state.steps = true
        _ = render(PendingRestoreCard(notice: many, state: state).environment(\.textScale, 2), width: 664, name: "pending-steps-200", dark: false)
    }
    /// The list in Settings with each stage in words.
    @Test func theListSaysHowFarEachRequestHasCome() {
        var s = StopSamples.status(age: 200)
        s.fields?[1].state = .userOverride; s.fields?[2].state = .managedByMacOS; s.gpuMemoryLimitMB = 0
        s.fields?[3].state = .restorePending; s.fields?[4].lastCheck = Date()
        for dark in [true, false] { #expect(render(RecoveryList(recovery: .plan(StopSamples.facts(s))), width: 520, name: "stages-\(dark ? "dark" : "light")", dark: dark).height > 300) }
        var ended = HelperStatus(); ended.endedBecause = "expired"; ended.endedAt = Date()
        _ = render(RecoveryList(recovery: .plan(StopSamples.facts(ended))), width: 520, name: "stages-ended")
    }
}

// The whole panel in the same states. Needs what PanelPictures needs, and is skipped without it.
private let env = ProcessInfo.processInfo.environment
private let apart = env["PERFLIMITER_PICTURES"] != nil && env["CFFIXED_USER_HOME"] != nil && HelperClient.pictures && HelperClient.isolated && env["PERFLIMITER_APPS"] == "example"

@MainActor @Suite(.serialized, .enabled(if: apart)) struct StopPanelPictures {
    @Test func panel() {
        _ = NSApplication.shared
        let m = AppModel()
        m.stopMonitoring()
        func show(_ name: String, _ s: HelperStatus?, installed: Bool = true, reachable: Bool = true, tried: Bool = true, shown: StopAction? = nil) {
            m.helperInstalled = installed; m.helperReachable = reachable; m.helperOutdated = false; m.helperStatus = s; m.config = s?.config ?? LimitConfig()
            m.stops.tried = tried; m.stops.shown = shown
            AppsExample.fill(m.apps, chosen: nil, rules: false)
            for dark in [true, false] { picture(PopoverView().environmentObject(m), "panel-\(name)-\(dark ? "dark" : "light")", width: 360 * m.textSize.scale, dark: dark) }
        }
        var idle = HelperStatus(); idle.fields = []
        show("pending", StopSamples.status(fans: 0, pending: true))
        show("preview", StopSamples.status(), shown: .limits)
        show("loading", nil, reachable: false, tried: false)
        show("silent", StopSamples.status(), reachable: false)
        show("never-answered", nil, reachable: false)
        show("no-helper", nil, installed: false, reachable: false)
        show("idle", idle)
        m.textSize = .largest
        show("pending-largest", StopSamples.status(fans: 0, pending: true), shown: .limits)
        m.textSize = .standard
        show("general", StopSamples.status(pending: true), shown: .everything)
        m.settingsTab = "general"
        for dark in [true, false] { picture(Form { RestoreSection() }.formStyle(.grouped).environmentObject(m).frame(height: 700), "settings-give-back-\(dark ? "dark" : "light")", width: 620, dark: dark) }
    }
}
