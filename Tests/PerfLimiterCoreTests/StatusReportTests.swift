// `plctl report --json`, from made-up readings.
import Testing
import Foundation
@testable import PerfLimiterCore
@testable import PerfLimiterShared

@Suite struct ReportForPrograms {
    private func report(_ memory: StatusReport.Memory, _ helper: HelperStatus?) throws -> [String: Any] {
        let data = StatusReport.json(time: Date(timeIntervalSince1970: 100), app: "9.9.9", memory: memory, helper: helper)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    private let free = StatusReport.Memory(newProcessMB: 38_338, settingMB: 0, totalMB: 49_152, inUseMB: 790)

    @Test func withoutTheHelperTheLimitsAreNotKnown() throws {
        let r = try report(free, nil)
        #expect(r["schema"] as? String == "perflimiter.report" && r["version"] as? Int == 1 && r["time"] as? Double == 100)
        #expect((r["units"] as? [String: String]) == ["memory": "MiB", "power": "W"])
        let gpu = try #require(r["gpu_memory"] as? [String: Any])
        #expect(gpu["available"] as? Bool == true && gpu["new_process"] as? Int == 38_338 && gpu["default"] as? Int == 38_338 && gpu["setting"] as? Int == 0)
        #expect((r["limits"] as? [String: Any])?["available"] as? Bool == false)
    }
    @Test func unknownFiguresAreNullNotGuessed() throws {
        let raised = try report(.init(newProcessMB: 44_000, settingMB: 44_000, totalMB: 49_152, inUseMB: nil), nil)
        let gpu = try #require(raised["gpu_memory"] as? [String: Any])
        #expect(gpu["default"] is NSNull && gpu["in_use"] is NSNull)
        let none = try report(.init(newProcessMB: 0, settingMB: nil, totalMB: 8_192, inUseMB: nil), nil)
        #expect((none["gpu_memory"] as? [String: Any])?["available"] as? Bool == false)
    }
    @Test func theLimitsAreWhatIsAppliedNotWhatWasAsked() throws {
        var s = HelperStatus()
        s.config.enabled = true; s.config.cpuLevel = 50; s.config.gpuLevel = 30; s.config.linked = false
        s.config.gpuReferenceWatts = 66
        var l = try #require(try report(free, s)["limits"] as? [String: Any])
        #expect(l["state"] as? String == "off" && l["cpu_percent"] as? Int == 100 && l["gpu_cap"] is NSNull)
        s.applied = true; s.gpuCapW = 20
        l = try #require(try report(free, s)["limits"] as? [String: Any])
        #expect(l["state"] as? String == "on" && l["cpu_percent"] as? Int == 50 && l["gpu_percent"] as? Int == 30)
        #expect(l["gpu_cap"] as? Double == 20 && l["verified"] as? Bool == true)
    }
    private func limits(_ change: (inout HelperStatus) -> Void) throws -> [String: Any] {
        var s = HelperStatus()
        s.config.enabled = true; s.config.cpuLevel = 50; s.config.gpuLevel = 30; s.config.linked = false
        s.config.gpuReferenceWatts = 66
        s.applied = true; s.gpuCapW = 19.8
        change(&s)
        return try #require(try report(free, s)["limits"] as? [String: Any])
    }
    @Test func aGPULimitThatWasNotReadBackIsNotReported() throws {
        for change in [{ (s: inout HelperStatus) in s.gpuCapW = nil }, { s in s.gpuCapW = 40 }] {
            let l = try limits(change)
            #expect(l["gpu_percent"] is NSNull && l["cpu_percent"] as? Int == 50 && l["verified"] as? Bool == false)
        }
    }
    @Test func aCPULevelThatHoldsNothingBackIsNotReported() throws {
        let l = try limits { $0.config.dutyCycleEnabled = false; $0.config.lowPowerModeAtOrBelow = nil }
        #expect(l["cpu_percent"] is NSNull && l["gpu_percent"] as? Int == 30 && l["verified"] as? Bool == false)
    }
    @Test func aControlTakenBackByHandIsNotVerified() throws {
        let l = try limits {
            $0.fields = [FieldStatus(key: FieldKey("power.mode", scope: "ac"), title: "Energy mode", unit: "", capability: .direct,
                                     method: "", original: nil, requested: nil, applied: nil, state: .userOverride, note: "", lastCheck: nil)]
        }
        #expect(l["verified"] as? Bool == false)
        #expect(try limits { _ in }["verified"] as? Bool == true)
    }
    @Test func anUnreadableRecordIsNotVerified() throws {
        #expect(try limits { $0.recordUnreadable = true }["verified"] as? Bool == false)
    }
    @Test func sustainedPerformanceHoldsNoLimit() throws {
        let l = try limits { $0.config.overclock = true }
        #expect(l["cpu_percent"] as? Int == 100 && l["gpu_percent"] as? Int == 100 && l["verified"] as? Bool == true)
    }
}
