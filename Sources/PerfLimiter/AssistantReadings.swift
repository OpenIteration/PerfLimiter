// AssistantReadings.swift: what the assistant is told about this Mac: the readings PerfLimiter has already, each with its time and how it is
// known, and how each control stands. Nothing is measured for it, and what is missing is left out instead of guessed.
import Foundation
import PerfLimiterCore
import PerfLimiterShared

extension AssistantHands {
    func facts(topics: Set<AssistantTopic>, allowed: Set<AssistantTopic> = Set(AssistantTopic.allCases), namesApps: Bool = true, model: String? = nil, now: Date = Date()) -> AssistantFacts {
        var f = AssistantFacts()
        let c = app.chip
        f.now = now
        f.machine = "\(c.name), \(c.performanceCores) fast and \(c.efficiencyCores) efficient cores, \(c.gpuCores) GPU cores, \(Int(c.memoryGB.rounded())) GB memory, " + (c.fanCount == 0 ? "no fan" : c.fanCount == 1 ? "1 fan" : "\(c.fanCount) fans") + (app.battery.facts.hasBattery ? ", with a battery" : ", no battery")
        f.readings = readings().filter { topics.contains($0.topic) }
        if let model { f.readings.append(AssistantReading(.memory, "The AI model that answers now", model, .setting)) }
        f.offers = offers().filter { o in AssistantBook.entry(o.id).map { allowed.contains($0.topic) } == true }
        if namesApps, topics.contains(.apps) {
            f.apps = app.apps.items.filter { !$0.background }.sorted { ($0.cores ?? 0, $0.footprint ?? 0) > ($1.cores ?? 0, $1.footprint ?? 0) }.prefix(14).map { i in
                var parts = [i.cores.map { "\(Self.cores($0)) of CPU" }, i.footprint.map { ByteWords.short($0) }].compactMap { $0 }
                if let r = app.apps.managed[i.id]?.rule { parts.append("budget \(Self.cores(r.budget.cores(logicalCPUs: app.apps.logicalCPUs)))") }
                if i.lock != nil { parts.append("cannot have a budget") }
                return (i.name, parts.joined(separator: ", "))
            }
        }
        f.profiles = app.profiles.settings.profiles.map(\.name); f.goals = app.goals.goals.map(\.title)
        return f
    }

    private func readings() -> [AssistantReading] {
        let s = app.sample, b = app.battery, at = s.date
        var out: [AssistantReading] = []
        func add(_ t: AssistantTopic, _ n: String, _ v: String?, _ k: AssistantReading.Kind = .measured, at d: Date? = nil) { if let v { out.append(AssistantReading(t, n, v, k, at: k == .setting ? nil : d ?? at)) } }
        func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }
        func watts(_ r: PowerReading, _ v: Double) -> (String, AssistantReading.Kind)? {
            switch s.quality(of: r) { case .unavailable: return nil; case .estimated: return (String(format: "%.1f W", v), .estimate); default: return (String(format: "%.1f W", v), .measured) }
        }
        let read = s.totalCores > 0
        if read {
            add(.cpu, "CPU use, all \(s.totalCores) cores", percent(s.cpuUsage)); add(.gpu, "GPU use", percent(s.gpuUsage))
            if let (v, k) = watts(.cpu, s.cpuPowerW) { add(.cpu, "CPU power", v, k) }
            if let (v, k) = watts(.gpu, s.gpuPowerW) { add(.gpu, "GPU power", v, k) }
            if s.pClusterMHz > 0 { add(.cpu, "Clock of the fast cores", "\(Int(s.pClusterMHz)) MHz") }
            if s.gpuMHz > 0 { add(.gpu, "GPU clock", "\(Int(s.gpuMHz)) MHz") }
            if s.memTotalGB > 0 {
                add(.memory, "Memory in use", String(format: "%.1f of %.0f GB", s.memUsedGB, s.memTotalGB)); add(.memory, "Memory pressure", s.memPressure >= 4 ? "critical" : s.memPressure >= 2 ? "raised" : "normal")
                add(.memory, "Swap", String(format: "%.1f GB", s.swapUsedGB))
            }
            if s.socTempC > 0 { add(.fans, "Chip temperature", String(format: "%.0f °C on average, %.0f °C at the hottest place", s.socTempC, max(s.socTempC, s.socTempMaxC))) }
            if !s.fanRPM.isEmpty { add(.fans, "Fan speed now", s.fanRPM.map { "\(Int($0))" }.joined(separator: " and ") + " rpm") }
            if let (v, k) = watts(.system, s.systemPowerW) { add(.power, "Power of the whole Mac", v, k) }
            if let (v, k) = watts(.chip, s.socPowerW > 0 ? s.socPowerW : s.packagePowerW) { add(.power, "Chip power", v, k) }
        }
        add(.fans, "Thermal state macOS reports", ["normal", "fair", "serious", "critical"][min(max(thermal().rawValue, 0), 3)], at: Date())
        if let r = app.gpuMemoryRange { add(.memory, "GPU memory limit", "\(ExpertControl.gpuMemory.words(app.config.gpuMemoryMB)); macOS would use about \(r.defaultMB / 1024) GB", .setting) }
        if b.hasArrived, b.facts.hasBattery {
            add(.battery, "Charge", b.facts.chargePercent.map { "\(Int($0)) %" }, at: b.takenAt); add(.battery, "Power source", b.onAC ? "power adapter" + (b.adapterWatts.map { " (\($0) W)" } ?? "") : "battery", at: b.takenAt)
            add(.battery, "Charging", b.chargingWords, at: b.takenAt); add(.battery, "Health", b.facts.maxCapacityPercent.map { "\(Int($0)) % of its capacity when new" + (b.facts.cycleCount.map { ", \($0) cycles" } ?? "") }, at: b.takenAt)
            if let m = b.minutesRemaining, m > 0, !b.onAC { add(.battery, "Time left on battery", Self.time(m), .estimate, at: b.takenAt) }
            switch app.chargeLimit.found {
            case .ready(.batt): add(.battery, "Charge limit", app.chargeLimit.batt.map { "\(ChargeLimitModel.words($0.limit)), reported by batt" + ($0.pending ? ", macOS is still changing to it" : "") + ($0.once ? ", one full charge is under way" : "") + (app.chargeLimit.stopped != nil ? ", charging was stopped with PerfLimiter" : "") }, .setting)
            case .ready(.shortcuts): add(.battery, "Charge limit", app.chargeLimit.lastAsked.map { "\($0.percent) % was asked for last. macOS does not report what is set." } ?? "not known: macOS does not report it", .setting)
            case .cannot(let why): add(.battery, "Charge limit", why, .setting)
            case .looking: break
            }
        }
        let l = Levels(app.config)
        add(.cpu, "Limit performance", l.on ? "on" : "off", .setting)
        add(.power, "Held by", app.goals.run.map { "the goal \(AssistantPrompt.quoted($0.goal.name))" } ?? (app.optimizeOn ? "Optimize" : app.overclockOn ? "Sustained performance" : app.profiles.current.map { "the profile \(AssistantPrompt.quoted($0.name))" } ?? (l.on ? "your own levels" : "nobody")), .setting)
        if ProcessInfo.processInfo.isLowPowerModeEnabled { add(.power, "Low Power Mode", "on", .setting) }
        return out
    }

    /// Every control that means something here now. What ends something is only there when there is something to end.
    private func offers() -> [AssistantOffer] {
        let l = Levels(app.config), e = l.effective, s = app.goalSituation(readings: false), level = { (p: Int) in p >= 100 ? "no limit" : "\(p) %" }
        let hold = levelsBlocked(), helper = app.helperReachable ? nil : helperMissing
        var out = [AssistantOffer("setCPULevel", now: level(e.cpu), blocked: hold), AssistantOffer("setGPULevel", now: level(e.gpu), blocked: s.gpuUnavailable ?? hold)]
        if l.on, app.goals.run == nil, !app.optimizeOn { out.append(AssistantOffer("removeLimits", blocked: helper)) }
        if let r = app.gpuMemoryRange {
            out.append(AssistantOffer("setGPUMemory", now: ExpertControl.gpuMemory.words(app.config.gpuMemoryMB), values: ["gigabytes": "any whole number from \(Int((Double(r.minMB) / 1024).rounded(.up))) to \(r.maxMB / 1024)"], blocked: app.expert.block(.gpuMemory, handingBack: false)?.why))
            if app.config.gpuMemoryMB != nil { out.append(AssistantOffer("automaticGPUMemory", blocked: app.expert.block(.gpuMemory, handingBack: true)?.why)) }
        }
        if app.chip.fanCount > 0 {
            let r = app.fanCommonRange
            out.append(AssistantOffer("setFanSpeed", now: app.fanCustom ? "a fixed speed" : "automatic", values: r.map { ["rpm": "\(Int($0.lowerBound)) to \(Int($0.upperBound)), in steps of 50"] } ?? [:], blocked: r == nil ? "The fans were not read yet." : app.expert.block(.fans, handingBack: false)?.why))
            if app.fanCustom { out.append(AssistantOffer("setFanMode", blocked: app.expert.block(.fans, handingBack: true)?.why)) }
        }
        if app.battery.facts.hasBattery { out += chargeOffers() }
        let apps = app.apps, held = apps.managed.values.filter(\.hasBudget)
        out.append(AssistantOffer("setAppCPUBudget", now: held.isEmpty ? "no app has one" : "\(held.count) app\(held.count == 1 ? " has" : "s have") one", values: ["cores": "0.1 to \(apps.logicalCPUs)"], blocked: helper ?? (apps.helperCanBudget ? nil : apps.helperNote)))
        if !held.isEmpty { out += [AssistantOffer("releaseAppCPUBudget"), AssistantOffer("releaseAllAppCPUBudgets")] }
        out.append(AssistantOffer("setAppMemoryAlert"))
        if apps.managed.values.contains(where: { $0.alert != nil }) { out.append(AssistantOffer("removeAppMemoryAlert")) }
        if !app.profiles.settings.profiles.isEmpty { out.append(AssistantOffer("useProfile", now: app.profiles.current.map { AssistantPrompt.quoted($0.name) } ?? "none", blocked: app.profiles.blocked)) }
        if app.profiles.current != nil { out.append(AssistantOffer("leaveProfile")) }
        out.append(app.optimizeOn ? AssistantOffer("stopOptimize", now: "on") : AssistantOffer("startOptimize", now: "off", blocked: helper ?? (app.optimizeAllowed.isEmpty ? "The user has not ticked what Optimize may use (Optimize page)." : busyElsewhere(ownLevels: true))))
        if app.overclockOn { out.append(AssistantOffer("stopSustainedPerformance", now: "on")) }
        else { out.append(AssistantOffer("startSustainedPerformance", now: "off", blocked: app.overclockAvailable ? busyElsewhere(ownLevels: false) : helper ?? "It is not available on this Mac.")) }
        if app.battery.facts.hasBattery || app.brightnessCeilingOn {
            out.append(AssistantOffer("setBrightnessCeiling", now: app.brightnessCeilingOn ? "at most \(Int(app.brightnessCeiling)) %" : "off"))
            if app.brightnessCeilingOn { out.append(AssistantOffer("removeBrightnessCeiling")) }
        }
        out.append(AssistantOffer("keepAwake", now: app.keepAwakeEnds.map { "until " + $0.formatted(date: .omitted, time: .shortened) } ?? "off"))
        if app.keepAwakeEnds != nil { out.append(AssistantOffer("endKeepAwake")) }
        if app.goals.run != nil { out.append(AssistantOffer("stopGoal", now: "running")) }
        else {
            out.append(AssistantOffer("startGoal", now: "none is running", blocked: app.goals.blocked))
            if !app.goals.goals.isEmpty { out.append(AssistantOffer("startSavedGoal", blocked: app.goals.blocked)) }
        }
        return out
    }
    private func chargeOffers() -> [AssistantOffer] {
        let c = app.chargeLimit, reminder = AssistantOffer("setChargeReminder", now: app.chargeReminderOn ? "at \(Int(app.chargeReminderTarget)) %" : "off")
        var out: [AssistantOffer] = []
        switch c.found {
        case .looking: out.append(AssistantOffer("setChargeLimit", blocked: "PerfLimiter is still looking for a way to set it."))
        case .cannot(let why): out.append(AssistantOffer("setChargeLimit", blocked: why + " The Battery page shows what can be set up."))
        case .ready(let route):
            let list = c.choices, ready: [Int] = { if case .shortcuts(let made) = route { return list.filter { made.contains($0) } }; return list }()
            let words = list.count > 8 && list.last! - list.first! == list.count - 1 ? "any whole number from \(list.first!) to \(list.last!), also \(list.first! + 3) or \(list.first! + 47)" : list.map(String.init).joined(separator: ", ")
            out.append(AssistantOffer("setChargeLimit", now: c.batt.map { ChargeLimitModel.words($0.limit) } ?? "not known", values: ["percent": words + (ready.count < list.count ? " (ready now: \(ready.isEmpty ? "none" : ready.map(String.init).joined(separator: ", ")); the others need a shortcut the user makes on the Battery page)" : "")],
                                      owner: c.isBatt ? "the tool batt" : "a shortcut of the user", blocked: list.isEmpty ? "No value can be set." : nil))
            if c.isBatt {
                if c.canStop(simulated: false) { out.append(AssistantOffer("stopCharging")) }
                if c.canGoOn(simulated: false) { out.append(AssistantOffer("resumeCharging")) }
                if c.canChargeOnce(simulated: false) { out.append(AssistantOffer("chargeToFullOnce")) }
                if c.canCancelOnce(simulated: false) { out.append(AssistantOffer("cancelFullCharge")) }
            }
        }
        out.append(reminder)
        if app.chargeReminderOn { out.append(AssistantOffer("removeChargeReminder")) }
        return out
    }

    /// The numbers of a proposal that can be changed on its card, each within what this Mac takes.
    func knobs(_ a: AssistantAction) -> [AssistantKnob] {
        func one(_ id: String, _ t: String, _ u: String, _ v: Double, _ r: ClosedRange<Double>, _ s: Double, only: [Double]? = nil) -> AssistantKnob { AssistantKnob(id: id, title: t, unit: u, value: min(max(v, r.lowerBound), r.upperBound), range: r, step: s, only: only) }
        switch a {
        case .cpuLevel(let p), .gpuLevel(let p): return [one("percent", a.entry.title, "%", Double(p), 10...100, 10)]
        case .gpuMemory(let g?):
            guard let r = app.gpuMemoryRange else { return [] }
            return [one("gigabytes", "GPU memory", "GB", Double(g), (Double(r.minMB) / 1024).rounded(.up)...Double(r.maxMB / 1024), 1)]
        case .fans(let v?): return app.fanCommonRange.map { [one("rpm", "Fans", "rpm", Double(v), $0, 50)] } ?? []
        case .chargeLimit(let p):
            let c = app.chargeLimit.choices.map(Double.init); guard let lo = c.first, let hi = c.last else { return [] }
            return [one("percent", "Charge limit", "%", Double(p), lo...hi, 1, only: c.count > 8 ? nil : c)]
        case .chargeReminder(let p?): return [one("percent", "Reminder at", "%", Double(p), 50...95, 5)]
        case .appCPU(_, let c, let m):
            let n = Double(app.apps.logicalCPUs)
            return [one("cores", "Budget", c == 1 ? "core" : "cores", c, 0.5...n, 0.5)] + (m.map { [one("minutes", "Time", "min", Double($0), 1...720, 5)] } ?? [])
        case .appMemory(_, let g?): return [one("gigabytes", "Warn above", "GB", g, 0.5...max(1, Double(app.apps.installed) / 1e9), 0.5)]
        case .brightness(let p?): return [one("percent", "Brightness ceiling", "%", Double(p), 10...100, 5)]
        case .keepAwake(let m?): return [one("minutes", "Time", "min", Double(m), 5...720, 15)]
        case .goal(_, let m?): return [one("minutes", "Time", "min", Double(m), 5...1440, 15)]
        default: return []
        }
    }
}
