// Editable Optimize thresholds, and the Disabled, Preview and On states.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct SavedThresholds {
    private func temp(_ body: (String) throws -> Void) throws {
        let dir = NSTemporaryDirectory() + "perflimiter-policy-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try body(dir + "/optimize.json")
    }
    private let low = PolicyInput(time: 0, batteryPercent: 18, onAC: false)

    @Test func theDefaultsAreAlreadyValid() { #expect(PolicyConfig().validated() == PolicyConfig()) }

    @Test func nonsenseIsBroughtIntoOrder() {
        var c = PolicyConfig()
        c.reserveAt = 90; c.saverAt = 5; c.balancedAt = .nan
        c.balancedExit = 0; c.saverExit = 0; c.reserveExit = 200
        c.gpuBalanced = 40; c.gpuSaver = 90; c.gpuReserve = -3
        c.brightnessBalanced = 500; c.brightnessSaver = 0; c.brightnessReserve = 99
        c.dwellSeconds = -.infinity
        let v = c.validated()
        #expect(v.reserveAt < v.saverAt && v.saverAt < v.balancedAt)
        #expect(v.reserveExit > v.reserveAt && v.saverExit > v.saverAt && v.balancedExit > v.balancedAt)
        #expect(v.gpuReserve >= 10 && v.gpuReserve <= v.gpuSaver && v.gpuSaver <= v.gpuBalanced)
        #expect(v.brightnessReserve >= 25 && v.brightnessReserve <= v.brightnessSaver && v.brightnessSaver <= v.brightnessBalanced && v.brightnessBalanced <= 100)
        #expect(v.dwellSeconds == PolicyConfig().dwellSeconds)
        #expect(v.validated() == v)
    }

    @Test func editedThresholdsAreSavedAndUsed() throws {
        try temp { path in
            var s = OptimizeSettings()
            s.thresholds.saverAt = 10; s.thresholds.reserveAt = 5; s.allowed = [.gpuCap]; s.activation = .on
            let store = OptimizeSettingsStore(path: path)
            try store.save(s)
            let back = store.load()
            #expect(back.problem == nil && back.settings.thresholds.saverAt == 10 && back.settings.allowed == [.gpuCap])
            #expect(back.settings.activation == .preview)           // never starts by itself
            var state = PolicyState()
            #expect(back.settings.evaluate(low, state: &state).decision.band == .balanced)      // 18 % was Saver by default
        }
    }

    @Test func aDisabledStateStaysDisabled() throws {
        try temp { path in
            var s = OptimizeSettings(); s.activation = .disabled
            try OptimizeSettingsStore(path: path).save(s)
            #expect(OptimizeSettingsStore(path: path).load().settings.activation == .disabled)
        }
    }

    @Test func anOlderOrDamagedFile() throws {
        try temp { path in
            try Data(#"{"activation":"something new","allowed":["gpuCap","teleport"],"extra":1}"#.utf8).write(to: URL(fileURLWithPath: path))
            let old = OptimizeSettingsStore(path: path).load()
            #expect(old.problem == nil && old.settings.activation == .preview && old.settings.allowed == [.gpuCap])
            #expect(old.settings.thresholds == PolicyConfig())
            try Data("{half".utf8).write(to: URL(fileURLWithPath: path))
            let bad = OptimizeSettingsStore(path: path).load()
            #expect(bad.problem != nil && bad.settings == OptimizeSettings())
            #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == Data("{half".utf8))      // kept for a person to look at
        }
    }

    /// A file from a version with other thresholds must not lose the rest, "Disabled" least of all.
    @Test func thresholdsThatAreMissingOrNewKeepTheRest() throws {
        try temp { path in
            try Data(#"{"activation":"disabled","allowed":["gpuCap"],"thresholds":{"saverAt":15,"gpuSaver":40,"added later":"x"}}"#.utf8)
                .write(to: URL(fileURLWithPath: path))
            let got = OptimizeSettingsStore(path: path).load()
            var want = PolicyConfig(); want.saverAt = 15; want.gpuSaver = 40
            #expect(got.problem == nil && got.settings.activation == .disabled && got.settings.allowed == [.gpuCap])
            #expect(got.settings.thresholds == want)
        }
    }

    @Test func everyThresholdComesBackFromTheFile() throws {
        try temp { path in
            var c = PolicyConfig()
            c.balancedAt = 50; c.saverAt = 30; c.reserveAt = 12; c.balancedExit = 58; c.saverExit = 37; c.reserveExit = 19
            c.gpuBalanced = 70; c.gpuSaver = 60; c.gpuReserve = 40
            c.brightnessBalanced = 90; c.brightnessSaver = 75; c.brightnessReserve = 60
            c.confirmSeconds = 20; c.dwellSeconds = 45; c.sourceDebounceSeconds = 5
            c.gpuDesk = 80; c.brightnessDesk = 90; c.expiresAfterMinutes = 60
            var s = OptimizeSettings(); s.thresholds = c
            try OptimizeSettingsStore(path: path).save(s)
            #expect(OptimizeSettingsStore(path: path).load().settings.thresholds == c)
        }
    }

    @Test func previewShowsAndChangesNothing() {
        var s = OptimizeSettings(); s.allowed = [.brightness]
        var state = PolicyState()
        let step = s.evaluate(low, state: &state)
        #expect(!step.applies && step.decision.band == .saver)
        #expect(step.decision.actions.map(\.control) == [.brightness])
        #expect(state == PolicyState())
    }

    @Test func disabledGivesBackAndForgetsTheBand() {
        var s = OptimizeSettings(); s.allowed = Set(OptimizeControl.allCases); s.activation = .on
        var state = PolicyState()
        #expect(s.evaluate(low, state: &state).applies && state.band == .saver)
        s.activation = .disabled
        let off = s.evaluate(low, state: &state)
        #expect(off.applies && off.decision.actions.count == OptimizeControl.allCases.count)
        #expect(off.decision.actions.allSatisfy { $0.value == nil })
        #expect(state == PolicyState())
    }

    @Test func nothingIsProposedWithoutApproval() {
        var s = OptimizeSettings(); s.activation = .on
        var state = PolicyState()
        #expect(s.evaluate(low, state: &state).decision.actions.isEmpty)
    }
}
