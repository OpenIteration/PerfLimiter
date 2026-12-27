import Testing
import Foundation
import PerfLimiterShared
@testable import PerfLimiterCore

@Suite struct ManualRestoreSteps {
    @Test func everyControlHasItsOwnStep() {
        let keys = [FieldKey("gpu.cap"), FieldKey("power.mode", scope: "battery"), FieldKey("gpu.memory"),
                    FieldKey("fan.speed", scope: "0"), FieldKey("display.brightness", scope: "builtin")]
        let steps = keys.map(RestoreHelp.manualStep)
        #expect(Set(steps).count == keys.count)
        #expect(steps.allSatisfy { $0.hasPrefix("By hand:") })
    }
    @Test func theEnergyModeStepNamesThePowerSource() {
        #expect(RestoreHelp.manualStep(FieldKey("power.mode", scope: "ac")).contains("On power adapter"))
        #expect(RestoreHelp.manualStep(FieldKey("power.mode", scope: "battery")).contains("On battery"))
    }
    @Test func theEnergyModeStepNamesThePageOfADesktopMac() {
        #expect(RestoreHelp.manualStep(FieldKey("power.mode", scope: "ac")).contains("(on a desktop Mac: Energy)"))
    }
    @Test func nothingUntriedIsPromised() {
        for key in [FieldKey("gpu.cap"), FieldKey("fan.speed", scope: "1")] {
            #expect(RestoreHelp.manualStep(key).contains("not been tested"))
        }
    }
}

@Suite struct SwitchedOffNote {
    @Test func itNamesEverythingThatStays() {
        #expect(!OffWords.note(fans: false, gpuMemory: false, appBudgets: 0).contains("Still active"))
        #expect(OffWords.note(fans: true, gpuMemory: true, appBudgets: 2, extraBrightness: true, keepAwake: true)
            .hasSuffix("Still active: custom fans, custom GPU memory, 2 app budgets, Extra brightness, Keep awake."))
        #expect(OffWords.note(fans: false, gpuMemory: false, appBudgets: 1).hasSuffix("Still active: 1 app budget."))
    }
}
