// The JSON export: numbers and times only, and nothing older than the retention period.
import Testing
import Foundation
@testable import PerfLimiterCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func minutes(_ json: Data) throws -> [[String: Any]] {
    let root = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
    #expect(root["schema"] as? String == "perflimiter.history" && root["schema_version"] as? Int == 1)
    #expect(Set(root.keys) == ["schema", "schema_version", "units", "minutes"])
    return try #require(root["minutes"] as? [[String: Any]])
}

@Suite struct HistoryJSONExport {
    @Test func onlyTimesAndNumbersOfMetrics() throws {
        let store = HistoryStore()
        store.add(HistorySample(time: now, values: [.cpuUsage: 40, .systemPower: 12.345]))
        store.add(HistorySample(time: now.addingTimeInterval(1), values: [.cpuUsage: 60]))
        store.log(HistoryEvent(time: now, kind: .note, text: "a sentence that stays on this Mac"))
        store.recordBatteryDay(day: "2031-03-03", cycles: 41, maxCapacityPercent: 98)
        let data = store.exportJSON()
        let rows = try minutes(data)
        #expect(rows.count == 1)
        let allowed = Set(HistoryMetric.allCases.map(\.rawValue) + ["minute_start_utc", "observed_seconds"])
        #expect(Set(rows[0].keys).isSubset(of: allowed))
        let cpu = try #require(rows[0]["cpuUsage"] as? [String: Double])
        #expect(cpu == ["min": 40, "mean": 50, "max": 60])
        #expect((rows[0]["systemPower"] as? [String: Double])?["max"] == 12.35)
        #expect(rows[0]["gpuPower"] == nil)                               // not read, not invented
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("sentence") && !text.contains("2031-03-03") && !text.contains("cycles"))
    }

    @Test func minutesPastTheRetentionPeriodAreNotExportedAfterPruning() throws {
        let store = HistoryStore(retentionDays: 1)
        store.add(HistorySample(time: now.addingTimeInterval(-3 * 86400), values: [.cpuUsage: 1]))
        store.add(HistorySample(time: now, values: [.cpuUsage: 2]))
        store.prune(now: now)
        #expect(try minutes(store.exportJSON()).count == 1)
    }

    @Test func anEmptyStoreExportsAnEmptyList() throws {
        #expect(try minutes(HistoryStore().exportJSON()).isEmpty)
    }
}

/// The overhead script's pass and fail limits, on numbers typed in here. Nothing is measured.
@Suite struct OverheadLimits {
    private func judge(_ args: [String], environment: [String: String] = [:]) throws -> Int32 {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/measure-overhead.sh")
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path, "--check"] + args
        p.environment = ["PATH": "/usr/bin:/bin"].merging(environment) { $1 }
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        return p.terminationStatus
    }
    @Test func recordedFiguresPassAndEachLimitCanFail() throws {
        #expect(try judge(["5.75", "123", "21", "901"]) == 0)
        #expect(try judge(["8", "123", "0", "60"]) == 1)
        #expect(try judge(["1", "200", "0", "60"]) == 1)
        #expect(try judge(["1", "100", "700", "600"]) == 1)
        #expect(try judge(["8", "123", "0", "60"], environment: ["MAX_CPU_PERCENT": "9"]) == 0)
        #expect(try judge(["x", "1", "1", "1"]) == 2)
        #expect(try judge(["1", "1"]) == 2)
    }
}
