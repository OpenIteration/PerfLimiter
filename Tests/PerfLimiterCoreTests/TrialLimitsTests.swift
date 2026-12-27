// What a comparison switches and takes back, what it may claim, and who may switch limits on.
// Pure values and pretend devices only.
import Testing
import Foundation
import PerfLimiterShared
@testable import PerfLimiterCore

@Suite struct TrialLevels {
    @Test func oneLimitIsChangedAndNoStoredSliderComesWithIt() {
        let offWithAStoredCPU = Levels(on: false, cpu: 50, gpu: 100)
        #expect(offWithAStoredCPU.trying(gpu: true, level: 60) == Levels(on: true, cpu: 100, gpu: 60))
        let offWithAStoredGPU = Levels(on: false, cpu: 100, gpu: 40)
        #expect(offWithAStoredGPU.trying(gpu: false, level: 80) == Levels(on: true, cpu: 80, gpu: 100))
        let linked = Levels(on: true, cpu: 70, gpu: 100, linked: true)
        #expect(linked.trying(gpu: false, level: 40) == Levels(on: true, cpu: 40, gpu: 70))
        #expect(offWithAStoredCPU.words == "no limit" && linked.words == "CPU limit 70 %, GPU limit 70 %")
    }
    @Test func onlyWhatTheComparisonChangedGoesBack() {
        let own = Levels(on: false, cpu: 100, gpu: 100), left = own.trying(gpu: true, level: 60)
        #expect(left.puttingBack(own, leftAs: left) == own)
        var moved = left
        moved.cpu = 80                                   // by hand, during a run with the limit
        #expect(moved.puttingBack(own, leftAs: left) == Levels(on: false, cpu: 80, gpu: 100))
        var both = left
        both.gpu = 90
        #expect(both.puttingBack(own, leftAs: left) == Levels(on: false, cpu: 100, gpu: 90))
    }
    @Test func limitsSwitchedOffByHandStayOff() {
        let own = Levels(on: true, cpu: 70, gpu: 100), left = own.trying(gpu: true, level: 40)
        var off = left
        off.on = false
        #expect(off.puttingBack(own, leftAs: left) == Levels(on: false, cpu: 70, gpu: 100))
    }
    @Test func oneSliderForBothDoesNotMakeAGPULimitOfACPUMove() {
        let own = Levels(on: false, cpu: 100, gpu: 100, linked: true), left = own.trying(gpu: true, level: 60)
        var moved = left
        moved.cpu = 80
        #expect(moved.puttingBack(own, leftAs: left) == Levels(on: false, cpu: 80, gpu: 100, linked: false))
    }
}

private func conditions(lowPower: Bool) -> ComparisonConditions {
    ComparisonConditions(onAC: true, lowPowerMode: lowPower, hot: false, system: "A")
}
/// Six runs, Low Power Mode by whether the limit was on.
private func run(_ t: inout TaskTrial, lowPower: (own: Bool, with: Bool)) {
    var now = 0.0
    while let with = t.wantsSetting {
        t.start(now: now, conditions: conditions(lowPower: lowPower.own))        // may not have followed yet
        now += 20
        t.finish(now: now, conditions: conditions(lowPower: with ? lowPower.with : lowPower.own))
    }
}

@Suite struct LowPowerModeInAComparison {
    @Test func aLimitThatSwitchesItIsComparedAndSaysSo() {
        var t = TaskTrial(setting: "CPU limit 40 %", conditions: conditions(lowPower: false), own: "no limit", switchesLowPower: true)
        run(&t, lowPower: (false, true))
        #expect(t.phase == .finished && t.runs.count == 6)
        #expect(t.report.contains("Low Power Mode off with your own setting and on with CPU limit 40 %"))
        #expect(t.answer.contains("Low Power Mode was on during the runs with CPU limit 40 %, so it is part of the difference."))
        #expect(t.answer.contains("Compared with your own setting: no limit."))
    }
    @Test func theReportSaysWhatItWas() {
        var t = TaskTrial(setting: "GPU limit 60 %", conditions: conditions(lowPower: true))
        run(&t, lowPower: (true, true))
        #expect(t.phase == .finished && t.report.contains("Low Power Mode on, macOS A"))
    }
    @Test func switchingItByHandStillStops() {
        var plain = TaskTrial(setting: "GPU limit 60 %", conditions: conditions(lowPower: false))
        plain.start(now: 0, conditions: conditions(lowPower: true))
        #expect(plain.phase == .stopped("Low Power Mode was switched."))
        var switching = TaskTrial(setting: "CPU limit 40 %", conditions: conditions(lowPower: false), switchesLowPower: true)
        var now = 0.0
        for on in [false, true, false] {                 // own setting, with, with: the third differs from the second
            switching.start(now: now, conditions: conditions(lowPower: false))
            now += 20
            switching.finish(now: now, conditions: conditions(lowPower: on))
        }
        #expect(switching.phase == .stopped("Low Power Mode was switched.") && switching.runs.count == 2)
    }
}

@Suite struct ALimitThatWasNeverApplied {
    private func status(gpu: Int = 100, cpu: Int = 100, capW: Double? = nil, lowPower: Bool = false) -> HelperStatus {
        var s = HelperStatus()
        s.applied = true
        s.config.enabled = true; s.config.gpuLevel = gpu; s.config.cpuLevel = cpu
        s.config.gpuReferenceWatts = 60; s.config.gpuFloorWatts = 1
        s.gpuCapW = capW; s.lowPowerMode = lowPower
        return s
    }
    @Test func theGPULimitHasToBeReadBack() {
        #expect(status(gpu: 60, capW: 36).limitMissing(gpu: true, level: 60) == nil)
        #expect(status(gpu: 60).limitMissing(gpu: true, level: 60) != nil)                 // no power target, held back or refused
        #expect(status(gpu: 60, capW: 48).limitMissing(gpu: true, level: 60) != nil)       // another limit
        #expect(status(gpu: 80, capW: 36).limitMissing(gpu: true, level: 60) != nil)
        var off = status(gpu: 60, capW: 36)
        off.applied = false
        #expect(off.limitMissing(gpu: true, level: 60) != nil)
    }
    @Test func somethingHasToHoldTheCPUBack() {
        #expect(status(cpu: 60).limitMissing(gpu: false, level: 60) == nil)                // the pause budget
        var s = status(cpu: 40)
        s.config.dutyCycleEnabled = false
        #expect(s.limitMissing(gpu: false, level: 40) != nil)
        s.lowPowerMode = true
        #expect(s.limitMissing(gpu: false, level: 40) == nil)
    }
}

@Suite struct EnergyModeAfterAFailedWrite {
    @Test func whatIsNoLongerAskedForIsGivenBackAnyway() {
        #expect(EnergyModeStep.next(overclock: false, asksForLowPowerMode: false, earlierWriteFailed: true) == .release)
        #expect(EnergyModeStep.next(overclock: false, asksForLowPowerMode: true, earlierWriteFailed: true) == .leave)
        #expect(EnergyModeStep.next(overclock: true, asksForLowPowerMode: false, earlierWriteFailed: true) == .leave)
        #expect(EnergyModeStep.next(overclock: false, asksForLowPowerMode: true, earlierWriteFailed: false) == .lowPower)
        #expect(EnergyModeStep.next(overclock: true, asksForLowPowerMode: false, earlierWriteFailed: false) == .fastest)
    }
    /// The same steps the helper takes, against pretend devices.
    @Test func heldLowPowerModeDoesNotOutliveAFailedGPUWrite() {
        let gpu = FakeAdapter("gpu.power", hardware: .number(90)), mode = FakeAdapter("lpm.ac", scope: "ac", hardware: .number(0))
        let (core, _) = rig([gpu, mode])
        let token = core.beginSession()!
        _ = core.apply(mode.descriptor.key, .number(1), token: token)            // held from an earlier request
        let held = core.heldValues()
        gpu.failApply = true
        _ = core.apply(gpu.descriptor.key, .number(40), token: token)
        if EnergyModeStep.next(overclock: false, asksForLowPowerMode: false, earlierWriteFailed: true) == .release {
            core.releaseField(mode.descriptor.key)
        }
        core.undo([gpu.descriptor.key, mode.descriptor.key], changedSince: held)
        #expect(mode.hardware == .number(0) && core.ownedCount == 0)
    }
}

@Suite struct WhoMaySwitchLimitsOn {
    @Test func onlyThePersonAtTheScreenOrRoot() {
        #expect(ConsoleOwner.maySwitchOn(user: 501, console: 501))
        #expect(!ConsoleOwner.maySwitchOn(user: 501, console: 502))
        #expect(!ConsoleOwner.maySwitchOn(user: 501, console: nil))              // the login window
        #expect(ConsoleOwner.maySwitchOn(user: 0, console: 502))
        #expect(ConsoleOwner.maySwitchOn(user: 500, console: nil))
        #expect(ConsoleOwner.screen(of: 501, console: 502) == .another && ConsoleOwner.screen(of: 501, console: nil) == .nobody)
    }
}

@Suite struct WhatAProfileSaysItChanges {
    private let saver = Profile.builtIn[1]                  // CPU 50 %, GPU 40 %
    @Test func lowPowerModeIsNamedWhenTheCPULevelBringsIt() {
        #expect(saver.changes(from: Levels(on: false, cpu: 100, gpu: 100), lowPowerAtOrBelow: 50).last == "asks for Low Power Mode")
        #expect(saver.changes(from: Levels(on: true, cpu: 40, gpu: 100), lowPowerAtOrBelow: 50).contains("asks for Low Power Mode") == false)
        #expect(Profile.builtIn[2].changes(from: Levels(on: true, cpu: 40, gpu: 100), lowPowerAtOrBelow: 50).last == "no longer asks for Low Power Mode")
        #expect(saver.changes(from: Levels(on: false, cpu: 100, gpu: 100), lowPowerAtOrBelow: nil).count == 2)
    }
}

@Suite struct HowItWorksOnGPUMemory {
    @Test func itIsItsOwnControl() {
        let e = ControlCatalog.entries.first { $0.id == "gpuMemory" }!
        #expect(e.name == "GPU memory" && e.how.contains("its own control") && !e.how.contains("when Sustained performance ends"))
    }
}
