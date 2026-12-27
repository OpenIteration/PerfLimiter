import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct PanelLines {
    @Test func thePowerSource() {
        #expect(PanelWords.powerSource(onAC: true, batteryFraction: -1) == "On mains power")
        #expect(PanelWords.powerSource(onAC: false, batteryFraction: 0.62) == "On battery, 62 %")
        #expect(PanelWords.powerSource(onAC: true, batteryFraction: 1) == "On the power adapter, battery 100 %")
    }
    @Test func timeLeft() {
        #expect(PanelWords.timeLeft(nil) == "until the app quits")
        #expect(PanelWords.timeLeft(59) == "under a minute left")
        #expect(PanelWords.timeLeft(61) == "2 min left")
        #expect(PanelWords.timeLeft(3_600) == "1 h 0 min left")
        #expect(PanelWords.timeLeft(0) == "time is up, ending")
    }
    @Test func anExpiredBudgetNeverShowsAsActive() {
        let id = ProcessIdentity(pid: 1, startSec: 1, startUsec: 0)
        var s = AppRuleStatus(id: UUID(), target: AppTarget(main: id, bundleID: "a"), state: .holding)
        #expect(s.showsAsActive)
        s.secondsLeft = 0
        #expect(!s.showsAsActive)
        s.secondsLeft = 30
        #expect(s.showsAsActive)
        for ended in [AppRuleState.expired, .appQuit, .refused, .failed] { s.state = ended; #expect(!s.showsAsActive) }
    }
}

// What the panel says is on. A level asked for is never said to be in force by itself.
@Suite struct ActiveWords {
    @Test func theLevelsInAFewWords() {
        #expect(PanelWords.levels(cpu: 60, gpu: 50) == "CPU 60 % · GPU 50 %" && PanelWords.levels(cpu: 60, gpu: 60) == "CPU and GPU 60 %")
        #expect(PanelWords.levels(cpu: 60, gpu: 100) == "CPU 60 %" && PanelWords.levels(cpu: 100, gpu: 0) == "GPU 0 %")
        #expect(PanelWords.levels(cpu: 60, gpu: nil) == "CPU 60 %", "without a power cap the GPU is not named")
        #expect(PanelWords.levels(cpu: 100, gpu: 100) == "Limits on, both at 100 %" && PanelWords.levels(cpu: 100, gpu: nil) == "Limits on, at 100 %")
    }
    @Test func optimizeSaysItsLevelAndAPercentageOnlyWhereItSetOne() {
        #expect(PanelWords.optimize(level: "desk", pause: nil, cpu: 100, gpu: 100) == "Optimize is on: Desk")
        #expect(PanelWords.optimize(level: "saver", pause: nil, cpu: 100, gpu: 40) == "Optimize is on: Saver, GPU 40 %")
        #expect(PanelWords.optimize(level: "saver", pause: nil, cpu: 100, gpu: nil) == "Optimize is on: Saver")
        #expect(PanelWords.optimize(level: nil, pause: nil, cpu: 100, gpu: 100) == "Optimize is starting")
        #expect(PanelWords.optimize(level: "saver", pause: "Paused until you resume", cpu: 100, gpu: 100) == "Optimize: paused until you resume")
    }
    @Test func onlyWhatTheHelperHoldsIsInForce() {
        #expect(PanelWords.inForce(["GPU power cap", "Low Power Mode"], sending: false) == "In force: GPU power cap, Low Power Mode.")
        #expect(PanelWords.inForce([], sending: true).hasPrefix("Asking") && PanelWords.inForce([], sending: false).hasPrefix("Nothing is slowed"))
        #expect(PanelWords.inForce(nil, sending: true).contains("not known") && !PanelWords.inForce(nil, sending: false).contains("In force:"))
    }
}
