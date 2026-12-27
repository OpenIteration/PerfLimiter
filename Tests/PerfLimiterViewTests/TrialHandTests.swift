// "Did it help?" driving the real switching over pretend limits, and what quitting, a change by
// hand and a limit that is not in force do to it. No app, no helper.
import Testing
import Foundation
import SwiftUI
import PerfLimiterShared
import PerfLimiterCore
@testable import PerfLimiter

@MainActor private final class Mac {
    var levels = Levels(on: false, cpu: 50, gpu: 100)          // limits off, a slider kept from earlier
    var optimizing = false
    var canKeep = true
    var original: Levels?
    var control: TrialControl?
    var missing: String?
    var time = 0.0
    var log: [String] = []
    lazy var limits = TrialSwitch(
        levels: { [unowned self] in levels },
        sliders: { [unowned self] in levels = Levels(on: levels.on, cpu: $0.cpu, gpu: $0.gpu, linked: $0.linked) },
        enable: { [unowned self] in levels.on = $0 },
        own: { [unowned self] in original },
        control: { [unowned self] in control },
        optimizing: { [unowned self] in optimizing })
    lazy var model = TrialModel(hands: .init(
        set: { [unowned self] in limits.set($0) },
        restore: { [unowned self] in log.append("restore"); limits.restore() },
        untouched: { [unowned self] in limits.untouched },
        takeBack: { [unowned self] in limits.restore() },
        slidersBack: { [unowned self] in limits.slidersBack() },
        inForce: { [unowned self] in missing },
        canKeep: { [unowned self] in canKeep },
        deliver: { [unowned self] in log.append("deliver") },
        now: { [unowned self] in time },
        date: { [unowned self] in Date(timeIntervalSince1970: time) },
        conditions: { ComparisonConditions(onAC: true, lowPowerMode: false, hot: false, system: "A") },
        power: { _, _ in [] }))

    /// Start a GPU 60 % trial and go on to its first run with the limit.
    func startInAWithRun() {
        control = TrialControl(gpu: true, level: 60); original = levels
        model.begin(); run(20)
    }
    func run(_ seconds: Double) { model.start(); time += seconds; model.finishRun() }
}

@MainActor @Suite struct ComparisonSwitching {
    @Test func theOtherSliderIsNotSwitchedOnWithTheChosenLimit() {
        let m = Mac(), own = m.levels
        m.startInAWithRun()
        #expect(m.levels == Levels(on: true, cpu: 100, gpu: 60))
        m.run(20); m.run(20)                                      // with, then your own again
        #expect(m.levels == own)
    }
    @Test func stopOrTaskFinishedAfterAnotherLimitWasMovedTakesTheTrialsLimitBack() {
        for press in 0..<2 {
            let m = Mac()
            m.startInAWithRun()
            m.model.start(); m.time += 20
            m.levels.cpu = 80
            if press == 0 { m.model.stop() } else { m.model.finishRun() }
            #expect(m.levels == Levels(on: false, cpu: 80, gpu: 100))       // the move stays, the rest is back
            #expect(!m.model.underWay)
        }
    }
    @Test func releaseEverythingPutsTheSlidersBackAndSwitchesNothingOn() {
        let m = Mac()
        m.startInAWithRun()
        m.levels.on = false
        m.model.abandon()
        #expect(m.levels == Levels(on: false, cpu: 50, gpu: 100) && !m.model.underWay)
    }
    @Test func optimizesOwnLevelsAreNotWrittenOver() {
        let m = Mac()
        m.startInAWithRun()
        m.optimizing = true
        m.levels = Levels(on: true, cpu: 100, gpu: 90)
        m.model.stop()
        #expect(m.levels == Levels(on: true, cpu: 100, gpu: 90) && !m.model.underWay)
    }
    @Test func aLimitThatWouldNotStayIsNotKeptAndTheAnswerStays() {
        let m = Mac()
        m.startInAWithRun()
        for _ in 0..<5 { m.run(20) }
        #expect(m.model.trial?.phase == .finished)
        m.optimizing = true; m.canKeep = false
        m.levels = Levels(on: true, cpu: 100, gpu: 90)
        m.model.keep()
        #expect(m.model.trial != nil && m.levels == Levels(on: true, cpu: 100, gpu: 90))
        m.limits.set(true)                                        // the second guard, by itself
        #expect(m.levels == Levels(on: true, cpu: 100, gpu: 90))
        let section = TrialSection(trials: m.model, unavailable: .optimize) { _ in }
        _ = render(Form { section }.formStyle(.grouped), width: 560, name: "trial-cannot-keep", dark: false)
        m.optimizing = false; m.canKeep = true
        m.model.keep()
        #expect(m.model.trial == nil && m.levels.gpu == 60 && m.levels.on)
    }
    @Test func whyALimitCannotBeKeptSpeaksOfNoRuns() {
        #expect(TrialObstacle.optimize.toCompare == "Turn Optimize off first, so that only one thing changes between runs.")
        #expect(TrialObstacle.optimize.toKeep("GPU limit 60 %") == "GPU limit 60 % cannot be kept now. Turn Optimize off first.")
        #expect(TrialObstacle.helper.toKeep("GPU limit 60 %") == "GPU limit 60 % cannot be kept now. Limits need the helper: Settings → Helper.")
        for o in TrialObstacle.allCases {
            let words = o.toKeep("GPU limit 60 %")
            #expect(!words.contains("between runs") && !words.contains("Comparing"))
        }
    }
    @Test func quittingPutsTheSettingBackAndThenHandsItOver() {
        let m = Mac(), own = m.levels
        m.startInAWithRun()
        m.model.quitting()
        #expect(m.levels == own && Array(m.log.suffix(2)) == ["restore", "deliver"])
    }
    @Test func aRunWithALimitThatWasNotInForceIsNotCounted() {
        let m = Mac(), own = m.levels
        m.missing = "No cap."
        m.startInAWithRun()                                       // the run without it is not asked
        #expect(m.model.trial?.runs.count == 1)
        m.run(1)                                                  // a slip is not a run and is not looked at
        #expect(m.model.underWay)
        m.run(20)
        #expect(m.model.trial?.phase == .stopped("No cap.") && m.model.trial?.runs.count == 1 && m.levels == own)
    }
}

@Suite struct LimitsThatCannotBeTried {
    private let gpu = TrialControl(gpu: true, level: 60), cpu = TrialControl(gpu: false, level: 60)
    @Test func aGPULimitNeedsAPowerTargetThatIsNotHeldBack() {
        let config = LimitConfig()
        #expect(gpu.unavailable(config: config, hasGPUCap: true, status: nil) == nil)
        #expect(gpu.unavailable(config: config, hasGPUCap: false, status: nil) != nil)
        var held = HelperStatus()
        held.undocumentedHeld = true
        #expect(gpu.unavailable(config: config, hasGPUCap: true, status: held) == OSGate.reason)
        #expect(cpu.unavailable(config: config, hasGPUCap: false, status: held) == nil)
    }
    @Test func aLimitThatWouldChangeNothing() {
        var config = LimitConfig()
        config.dutyCycleEnabled = false                        // Low Power Mode only from 50 % down
        #expect(cpu.unavailable(config: config, hasGPUCap: true, status: nil) != nil)
        var already = LimitConfig()
        already.enabled = true; already.gpuLevel = 60
        #expect(gpu.unavailable(config: already, hasGPUCap: true, status: nil) != nil)
    }
    @Test func whetherTheLimitSwitchesLowPowerMode() {
        let config = LimitConfig()
        #expect(TrialControl(gpu: false, level: 40).switchesLowPower(config: config))
        #expect(!cpu.switchesLowPower(config: config) && !gpu.switchesLowPower(config: config))
        var always = LimitConfig()
        always.lowPowerModeAtOrBelow = 100                     // any limit switched on asks for it
        #expect(gpu.switchesLowPower(config: always))
    }
}

@Suite struct SavedResultsRemoval {
    @Test @MainActor func alsoRemoveMySettingsTakesTheComparisonAndAIFigures() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pl-remove-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for f in [TrialBook.file, AIBook.file] { try Data("x".utf8).write(to: dir.appendingPathComponent(f.lastPathComponent)) }
        SettingsRemoval(directory: dir, removePreferences: {}).run()
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }
}
