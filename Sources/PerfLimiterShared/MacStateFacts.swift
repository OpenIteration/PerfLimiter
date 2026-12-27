// MacStateFacts.swift: what the helper reports, as the facts Recovery and StopPreview work with.
// The app and `plctl` both read it here, so they cannot tell different stories.
import Foundation
import PerfLimiterCore

public extension HelperStatus {
    /// What `endedBecause` holds when nothing ended by itself. It tells such a helper from an older one,
    /// whose last event may be long over.
    static let nothingEnded = "none"
    /// Older helpers say it only in words.
    var endReason: EndReason? {
        if let b = endedBecause { return EndReason(rawValue: b) }
        if lastEvent.hasPrefix("No PerfLimiter client checked in") { return .expired }
        if lastEvent.hasPrefix("PerfLimiter stopped unexpectedly") { return .appStopped }
        if lastEvent.hasPrefix("A different person is at the Mac") { return .anotherPerson }
        return nil
    }
}

public extension LimitConfig {
    /// What `l` would make the helper hold with these settings.
    func hold(at l: Levels) -> LevelsHold {
        guard l.on else { return LevelsHold() }
        let now = l.effective, rule = cpuRule(level: now.cpu)
        return LevelsHold(gpuWatts: now.gpu < 100 ? max(gpuFloorWatts, gpuReferenceWatts * Double(now.gpu) / 100) : nil, lowPower: rule.asksForLowPowerMode, pausesApps: rule.pausesApps)
    }

    /// What this asks for and the helper's answer does not already show. A mode the person had set
    /// before counts as there: nothing had to be changed for it.
    func askedControls(status s: HelperStatus) -> [AskedControl] {
        var out: [AskedControl] = []
        if enabled, !wantsOverclock {
            let hold = hold(at: Levels(on: true, cpu: effectiveCPU, gpu: effectiveGPU))
            if let w = hold.gpuWatts { out.append(AskedControl(field: "gpu.cap", title: "GPU power cap", value: String(format: "%.1f W", w))) }
            if hold.lowPower, !s.lowPowerMode { out.append(AskedControl(field: "power.mode", title: "Low Power Mode", value: "on")) }
            if hold.pausesApps, !s.pausesApps { out.append(AskedControl(field: "cpu.budget", title: "CPU time budget", value: "\(effectiveCPU) %")) }
        }
        if wantsOverclock {
            if s.highPowerSupported == true {
                if s.highPowerMode != true { out.append(AskedControl(field: "power.mode", title: "High Power Mode", value: "on")) }
            } else if s.lowPowerMode { out.append(AskedControl(field: "power.mode", title: "Low Power Mode", value: "off")) }
        }
        if wantsFixedFans {
            let speeds = fanSpeeds(count: 1) ?? []
            out.append(AskedControl(field: "fan.speed", title: "Custom fans", value: speeds.map(String.init).joined(separator: " and ") + " rpm"))
        }
        if let mb = gpuMemoryMB, s.gpuMemoryLimitMB != mb {
            out.append(AskedControl(field: "gpu.memory", title: "Custom GPU memory", value: String(format: "%.0f GB", Double(mb) / 1024)))
        }
        return out
    }
}

public extension RecoveryFacts {
    /// `config` is what is asked for now: the app's own settings, or for `plctl` the helper's.
    init(status s: HelperStatus?, config c: LimitConfig, installed: Bool, answering: Bool, asking: Bool = false) {
        self.init()
        helperInstalled = installed; helperAnswering = answering; self.asking = asking && !answering
        limitsOn = c.enabled && !c.wantsOverclock; fixedFans = c.wantsFixedFans; customGPUMemory = c.gpuMemoryMB != nil
        sustainedPerformance = c.wantsOverclock
        resumeAfterRestart = c.resumeAfterRestart == true
        guard let s else { return }
        helperFields = s.fields ?? []
        recordUnreadable = s.recordUnreadable == true
        pausesApps = s.pausesApps
        appBudgets = s.appBudgetCount ?? 0
        fansAlone = s.fansAlone == true
        asked = c.askedControls(status: s)
        ended = s.endReason; endedAt = s.endedAt
        if s.fields == nil {
            fieldsListed = false
            if s.gpuCapW != nil { unlisted.append("GPU power cap") }
            if s.applied, s.lowPowerMode, s.config.cpuRule(level: s.config.effectiveCPU).asksForLowPowerMode { unlisted.append("Low Power Mode") }
        }
    }
}
