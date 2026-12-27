// Battery notes, the memory rule and the reported readings over the app's own model. Like the other WholeApp tests this
// runs only in the read-only mode with a home folder of its own. Every reading is made up.
import Testing
import Foundation
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private let isolated = HelperClient.pictures && HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil

extension WholeApp { @MainActor @Suite(.serialized, .enabled(if: isolated)) struct WholeAppNotesAndRules {
    private func model() -> AppModel { let m = AppModel(); m.stopMonitoring(); return m }

    @Test func aBatteryNoteLeavesWhenItIsOver() {
        let m = model()
        func read(_ percent: Double, ac: Bool) {
            var b = BatteryReading.notYet
            b.takenAt = Date(); b.simulated = true; b.facts.hasBattery = true; b.facts.chargePercent = percent; b.onAC = ac; b.isCharging = ac
            m.battery = b; m.evaluatePowerAlerts()
        }
        m.powerAlerts = PowerAlertConfig(); m.powerAlerts.low = true
        read(40, ac: false); read(20, ac: false)
        #expect(m.powerAlertText == "The battery is at 20 %.")
        read(19, ac: false); #expect(m.powerAlertText != nil)
        read(30, ac: true); #expect(m.powerAlertText == nil)
    }
    @Test func aMemoryRuleFitsThisMac() {
        let m = model(), before = m.systemMemoryRule, most = SystemMemoryRule.mostGigabytes(installed: ProcessInfo.processInfo.physicalMemory)
        defer { m.setSystemMemory { $0 = before } }
        m.setSystemMemory { $0.inPercent = false; $0.gigabytes = 5000 }
        #expect(m.systemMemoryRule.gigabytes == most)
        // One that was saved before is put right with the next reading.
        m.systemMemoryRule.gigabytes = 5000
        var s = TelemetrySample(); s.memTotalGB = 48; s.memUsedGB = 1
        m.watchSystemMemory(s)
        #expect(m.systemMemoryRule.gigabytes == most)
    }
    @Test func onlyWhatThisMacReportsIsCounted() {
        let m = model()
        var s = TelemetrySample(); s.memTotalGB = 16; s.batteryPercent = 0.5; s.fanRPM = []; m.sample = s
        #expect(m.reportedReadings == [.temperature, .chipPower, .memory, .battery])
        s.fanRPM = [1200]; s.systemPowerW = 9; s.batteryPercent = -1; m.sample = s
        #expect(m.reportedReadings == [.temperature, .chipPower, .macPower, .memory, .fans])
    }
} }
