// StatusReport.swift: `plctl report --json`, the status for programs. Schema "perflimiter.report",
// version 1. A key changes its meaning or goes away only with a new version; new keys may be added.
// null means "not known": nothing here is estimated.
import Foundation

public enum StatusReport {
    /// What can be read without the helper.
    public struct Memory: Equatable, Sendable {
        /// What a program started now may give the GPU, in MiB (0 = not known).
        public var newProcessMB: Int
        /// The kernel setting in MiB; 0 = macOS decides; nil = this macOS has no such setting.
        public var settingMB: Int?
        public var totalMB: Int
        public var inUseMB: Int?
        public init(newProcessMB: Int, settingMB: Int?, totalMB: Int, inUseMB: Int?) {
            self.newProcessMB = newProcessMB; self.settingMB = settingMB; self.totalMB = totalMB; self.inUseMB = inUseMB
        }
        public static func now() -> Memory {
            Memory(newProcessMB: GPUMemory.budgetMB, settingMB: GPUMemory.limitMB, totalMB: GPUMemory.totalMB, inUseMB: GPUMemory.inUseMB)
        }
    }

    public static func json(time: Date, app: String, memory: Memory, helper: HelperStatus?) -> Data {
        func orNull(_ v: Any?) -> Any { v ?? NSNull() }
        var gpu: [String: Any] = ["available": false]
        if memory.newProcessMB >= 1024, memory.newProcessMB <= memory.totalMB {
            gpu = ["available": true, "new_process": memory.newProcessMB, "total": memory.totalMB,
                   "setting": orNull(memory.settingMB),
                   // While a limit is set, what macOS would allow by itself cannot be told.
                   "default": orNull(memory.settingMB == 0 ? memory.newProcessMB : nil),
                   "in_use": orNull(memory.inUseMB)]
        }
        var limits: [String: Any] = ["available": false]
        if let s = helper {
            let held = (s.fields ?? []).contains { $0.state == .applied }
            // A limit that was asked for is reported only when the answer shows that it is in force.
            var missing = false
            func percent(gpu: Bool) -> Any {
                let level = gpu ? s.config.effectiveGPU : s.config.effectiveCPU
                guard s.applied, !s.config.wantsOverclock, level < 100 else { return 100 }
                if s.limitMissing(gpu: gpu, level: level) == nil { return level }
                missing = true
                return NSNull()
            }
            let cpuPercent = percent(gpu: false), gpuPercent = percent(gpu: true)
            let takenBack = (s.fields ?? []).contains { $0.state == .userOverride }
            limits = ["available": true,
                      "state": s.applied ? "on" : held ? "held" : "off",
                      "verified": s.restorePending.isEmpty && s.recordUnreadable != true && s.rejected == nil && !missing && !takenBack,
                      "cpu_percent": cpuPercent,
                      "gpu_percent": gpuPercent,
                      "gpu_cap": orNull(s.gpuCapW)]
        }
        let report: [String: Any] = ["schema": "perflimiter.report", "version": 1, "app": app, "time": time.timeIntervalSince1970,
                                     "units": ["memory": "MiB", "power": "W"], "gpu_memory": gpu, "limits": limits]
        return (try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])) ?? Data()
    }
}
