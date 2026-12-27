// HardwareFacts.swift — what the Hardware page says about each part: its live readings with their source, and the five
// answers of DeviceCapability. One list feeds the picture, the card and the table, so they cannot disagree.
// Everything comes from readings the app already has. Nothing here reads a sensor, asks the helper or changes anything.
import Foundation
import CoreGraphics
import PerfLimiterCore
import PerfLimiterShared

struct HardwareFact: Equatable, Identifiable {
    /// Where the quality is not written beside it, an old number says so itself.
    var shown: String { quality == .stale && !value.hasSuffix("(stale)") ? value + " (stale)" : value }
    var name: String
    var value: String
    /// How the figure came about; nil for words that are no reading.
    var quality: ReadingQuality?
    /// Of a reading of the past: the minute it sums up, or how far away it was read.
    var note = ""
    var id: String { name }
}

struct ExplorerItem: Equatable, Identifiable {
    /// Where its own control or explanation is, as a page of Settings.
    struct Way: Equatable { var title: String, page: String }
    var id: String
    /// Its place in the picture; nil = it is in the list only.
    var part: MachinePart?
    var symbol: String
    var name: String
    var detail: String
    /// The first one is also shown beside the part and in the list.
    var facts: [HardwareFact]
    var source: String
    var updated: Date?
    var capability: DeviceCapability
    var note: String?
    var way: Way?
    /// Its curve on the History page; nil = none is kept.
    var graph: HistoryMetric?
    /// In place of the first fact where a single line has to say more than its figure.
    var brief: String?
    var now: String { brief ?? facts.first?.shown ?? ReadingQuality.unavailable.word }
    /// The figure somebody came for, or the usual one.
    func figure(_ lead: String?) -> String { lead.flatMap { l in facts.first { $0.name == l } }?.shown ?? now }
}

@MainActor enum HardwareFacts {
    /// All the page needs, so that a test can describe any Mac.
    struct Seen {
        var chip: ChipInfo
        var sample: TelemetrySample
        var fans: [FanInfo] = []
        var fanNames: [String] = []
        /// Where each fan stands in the picture, from the left; empty = in the controller's order.
        var fanSpots: [Int] = []
        /// The speeds the person asked for, by fan; empty = Auto.
        var fansWanted: [Int?] = []
        /// When the fan controller last answered; nil = never.
        var fansReadAt: Date?
        var battery = BatteryReading.notYet
        var devices: [HardwareItem] = []
        var status: HelperStatus?
        var helper = DeviceEvidence.Helper.ready
        var record: CheckRecord?
        var build = ProcessInfo.processInfo.operatingSystemVersionString
        var now = Date()
        var mac: CheckedMac { CheckedMac(model: chip.modelID, build: build, driver: chip.gpuDriver) }
    }

    static func shape(_ s: Seen) -> MachineShape {
        MachineShape(form: s.battery.facts.hasBattery || s.devices.contains { $0.id.hasPrefix("power-") && $0.symbol.hasPrefix("battery") } ? .laptop : .desktop,
                     fans: s.fans.isEmpty ? s.chip.fanCount : s.fans.count,
                     hasDisplay: s.devices.isEmpty || s.devices.contains { $0.id.hasPrefix("display-") }, hasNeuralEngine: s.chip.hasNeuralEngine)
    }

    static func items(_ s: Seen) -> [ExplorerItem] {
        var out = s.devices.map { item($0, s) }
        // Two things that are read but are no device in macOS's list.
        out.insert(temperature(s), at: out.firstIndex { $0.id == "mem" }.map { $0 + 1 } ?? out.endIndex)
        out.append(power(s))
        return out
    }

    // MARK: one device

    private static func item(_ d: HardwareItem, _ s: Seen) -> ExplorerItem {
        let t = s.sample
        var e = DeviceEvidence(found: true, foundBy: d.recognised ? "Reported by macOS." : "Reported by macOS, but not a device PerfLimiter knows.", here: s.mac)
        e.record = s.record; e.helper = s.helper; e.recordUnreadable = s.status?.recordUnreadable == true
        if case .readOnly(let why) = d.control { e.noControl = why }
        var part: MachinePart?, facts: [HardwareFact] = [], source = "", note: String?, way: ExplorerItem.Way?, updated: Date? = t.date, graph: HistoryMetric?

        switch d.id {
        case "cpu":
            part = .cpu; graph = .cpuUsage; way = .init(title: "Limits…", page: "limits")
            source = "CPU counters of macOS" + (t.quality(of: .cpu) == .measured ? ", energy counters of the chip" : "")
            facts = [.init(name: "Busy", value: percent(t.cpuUsage), quality: read(t.totalCores > 0 || t.cpuUsage > 0, t, s)), watts(.cpu, t, s)]
            if t.pClusterMHz > 0 { facts.append(.init(name: "Clock, fast cores", value: gigahertz(t.pClusterMHz), quality: fresh(t, s))) }
            if t.eClusterMHz > 0 { facts.append(.init(name: "Clock, other cores", value: gigahertz(t.eClusterMHz), quality: fresh(t, s))) }
            if t.quality(of: .cpu) == .estimated { note = "The power is worked out: chip power less the GPU and the Neural Engine." }
            e.readFrom = source + "."; e.controls = ["budget", "lowPower"]; e.checkItems = ["cpu", "low"]; e.restorePending = pending(["power.mode"], s)
        case "ane":
            part = .neural; source = "Energy counters of the chip"
            facts = [.init(name: "Activity and power", value: ReadingText.neuralEngine(t, now: s.now), quality: t.quality(of: .ane, now: s.now) == .measured ? .estimated : t.quality(of: .ane, now: s.now))]
            note = "macOS has no counter for how busy it is. The percentage is estimated from its power."
            if facts[0].quality != .unavailable { e.readFrom = source + "." }
            e.controls = ["ane"]
        case "media":
            part = .media; updated = nil; facts = [.init(name: "Use", value: ReadingQuality.unavailable.word, quality: .unavailable)]
            source = "None: macOS gives apps no reading of it"; e.noReading = "macOS gives apps no reading of how busy they are."; e.foundBy = "Part of every Apple chip, not listed as a device of its own."
        case "mem":
            part = .memory; graph = .memoryUsed; way = .init(title: "AI models…", page: "ai"); source = "Memory statistics of macOS"
            let used = t.memTotalGB > 0
            facts = [.init(name: "In use", value: used ? String.localizedStringWithFormat("%.1f of %.0f GB", t.memUsedGB, t.memTotalGB) : ReadingQuality.unavailable.word, quality: read(used, t, s))]
            if used {
                facts.append(.init(name: "Pressure", value: t.memPressure >= 4 ? "critical" : t.memPressure >= 2 ? "warning" : "normal", quality: fresh(t, s)))
                facts.append(.init(name: "Swap", value: String.localizedStringWithFormat("%.1f GB", t.swapUsedGB), quality: fresh(t, s))); e.readFrom = source + "."
            }
            if s.helper != .missing, let r = s.status?.gpuMemoryRange {      // what an unreachable helper said last may no longer hold
                let limit = s.status?.gpuMemoryLimitMB ?? 0
                facts.append(.init(name: limit > 0 ? "For the GPU, set by you" : "For the GPU, macOS default", value: String.localizedStringWithFormat("%.0f GB", Double(limit > 0 ? limit : r.defaultMB) / 1024), quality: nil))
            }
            note = "CPU, GPU and Neural Engine share this one memory. That is why it stands on both sides of the chip."
            e.controls = ["gpuMemory"]; e.onlyPart = "Only the GPU’s share"; e.checkItems = ["memory"]; e.restorePending = pending(["gpu.memory"], s); e.heldBack = s.status?.undocumentedHeld == true
            e.accepted = s.status == nil || s.status?.gpuMemoryRange != nil; e.notAccepted = "This macOS has no setting for the GPU’s share of memory."
        case "fan-none":
            updated = nil
            let silent = s.chip.fanCount > 0
            facts = [.init(name: "Fans", value: silent ? "Not readable" : "None reported", quality: nil)]
            source = "The Mac’s fan controller"
            e.found = silent; e.foundBy = silent ? "The controller counts \(s.chip.fanCount), but gives no speed range for them." : "The fan controller reports none. This Mac cools itself without one, or keeps its fan to itself."
            e.noReading = "The controller gives no speed range."; note = FanFinding.limits
        default:
            if d.id.hasPrefix("gpu-") {
                let own = d.recognised
                part = own ? .gpu : nil; graph = own ? .gpuUsage : nil; way = own ? .init(title: "Limits…", page: "limits") : nil
                if own {
                    source = "GPU driver, energy counters of the chip"
                    facts = [.init(name: "Busy", value: percent(t.gpuUsage), quality: fresh(t, s)), watts(.gpu, t, s)]
                    if t.gpuMHz > 0 { facts.append(.init(name: "Clock", value: gigahertz(t.gpuMHz), quality: fresh(t, s))) }
                    facts.append(.init(name: "Asked for", value: gpuAsked(s), quality: nil))
                    e.readFrom = source + "."; e.controls = ["gpu"]; e.checkItems = ["gpu"]
                } else { updated = nil; source = d.detail; facts = [.init(name: "Use", value: ReadingQuality.unavailable.word, quality: .unavailable)] }
                e.accepted = s.chip.hasGPUPowerCap; e.notAccepted = "This Mac’s GPU driver has no power target."
                e.heldBack = s.status?.undocumentedHeld == true; e.restorePending = pending(["gpu.cap"], s)
            } else if d.id.hasPrefix("fan-"), let n = Int(d.id.dropFirst(4)), let k = s.fans.firstIndex(where: { $0.index == n }) {
                let f = s.fans[k], wanted = k < s.fansWanted.count ? s.fansWanted[k] : nil
                part = .fan(k < s.fanSpots.count ? s.fanSpots[k] : k); way = .init(title: "Fan settings…", page: "limits"); source = "The Mac’s fan controller"; updated = s.fansReadAt
                // What it does and what it was told stand apart: a fan can take a while, or never get there.
                facts = [.init(name: "Turning now", value: FanFinding.measured(f), quality: s.fansReadAt.map { ReadingQuality.measured.aged(s.now.timeIntervalSince($0)) } ?? .stale), .init(name: "Asked for", value: FanFinding.asked(f), quality: nil)]
                if let wanted, !f.isManual { facts.append(.init(name: "Your choice, not in force", value: "\(wanted.formatted()) rpm", quality: nil)) }
                facts.append(.init(name: "Its own range", value: "\(Int(f.minRPM).formatted())–\(Int(f.maxRPM).formatted()) rpm", quality: nil))
                note = FanFinding.limits
                e.readFrom = "Speed measured by the fan controller."; e.controls = ["fans"]; e.checkItems = ["fans"]
                e.heldBack = s.status?.undocumentedHeld == true; e.restorePending = pending(["fan.speed"], s)
            } else if d.id.hasPrefix("display-") {
                part = d.id == drawnScreen(s) ? .display : nil; updated = nil; source = "macOS’s list of screens"
                facts = [.init(name: "Size and rate", value: d.mode ?? "Connected", quality: nil)]
                if d.mode != nil { e.readFrom = "Its size and rate, from macOS. No power or temperature of the panel." } else { e.noReading = "macOS gives no size or rate for it now." }
                if case .displayPage = d.control { way = .init(title: "General…", page: "general"); e.controls = ["brightness"]; e.needsHelper = false; e.restorePending = pending(["display.brightness"], s); }
                else { note = "An external screen is shown only." + (part == nil ? " It is not in the picture." : "") }
            } else if d.id.hasPrefix("power-"), case .batteryPage = d.control {
                part = .battery; graph = .batteryCharge; way = .init(title: "Battery…", page: "battery"); source = "macOS power sources and the battery’s own controller"; updated = s.battery.hasArrived ? s.battery.takenAt : nil
                let b = s.battery, q = b.hasArrived ? ReadingQuality.measured.aged(min(s.now.timeIntervalSince(b.takenAt), b.isStale(now: s.now) ? .infinity : 0)) : .unavailable
                facts = [.init(name: "Charge", value: b.facts.chargePercent.map { "\(Int($0.rounded())) %" } ?? ReadingQuality.unavailable.word, quality: b.facts.chargePercent == nil ? .unavailable : q)]
                if let w = b.batteryWatts { facts.append(.init(name: "Flow", value: abs(w) < 0.05 ? "0 W" : String.localizedStringWithFormat("%.1f W ", abs(w)) + (w > 0 ? "in" : "out"), quality: q == .measured ? .derived : q)) }
                if let v = b.batteryVolts { facts.append(.init(name: "Voltage", value: String.localizedStringWithFormat("%.2f V", v), quality: q)) }
                if let c = b.facts.maxCapacityPercent { facts.append(.init(name: "Capacity left of new", value: "\(Int(c.rounded())) %", quality: q)) }
                if let c = b.facts.cycleCount { facts.append(.init(name: "Charge cycles", value: "\(c)", quality: q)) }
                if b.simulated { note = "Developer test mode: the charge or the power source is made up." }
                if b.hasArrived { e.readFrom = source + "." }
                e.controls = ["battery"]
            } else {
                updated = nil; source = d.detail; facts = [.init(name: "State", value: "Connected", quality: nil)]
                part = d.id.hasPrefix("power-") ? .power : nil
                if d.id.hasPrefix("power-"), let u = s.battery.ups.first(where: { $0.name == d.name }), let c = u.chargePercent {
                    facts = [.init(name: "Charge", value: "\(Int(c.rounded())) %", quality: .measured)]; e.readFrom = "macOS power sources."
                }
            }
        }
        if s.helper != .ready, e.needsHelper, !e.controls.isEmpty, ["cpu", "mem"].contains(d.id) || d.id.hasPrefix("gpu-") || d.id.hasPrefix("fan-") { way = way == nil ? nil : .init(title: "Helper…", page: "helper") }
        let c = CapabilityRules.answer(e)
        if c.changeable.why == OSGate.reason { way = .init(title: "Check…", page: "check") }
        // A page with nothing to set is offered only where it still shows more, as the battery page does.
        if c.changeable.answer == .no, d.id != "mem", part != .battery { way = nil }
        let k = s.fans.firstIndex { "fan-\($0.index)" == d.id } ?? s.fanNames.count
        // Short names here; the full one of the chip stands beside it on the card.
        let short = d.id == "cpu" ? "CPU" : part == .gpu ? "GPU" : k < s.fanNames.count ? s.fanNames[k] : d.name
        let detail = d.id == "cpu" ? d.name + ", " + d.detail : part == .gpu ? d.name : part?.id.hasPrefix("fan-") == true ? "" : d.detail
        return ExplorerItem(id: d.id, part: part, symbol: d.symbol, name: short, detail: detail, facts: facts, source: source, updated: updated, capability: c, note: note, way: way, graph: graph)
    }

    /// The one screen that stands in the picture: the Mac's own, or the first one beside a desktop Mac. A notebook's lid
    /// is never another screen, also while the lid is shut.
    private static func drawnScreen(_ s: Seen) -> String? {
        let all = s.devices.filter { $0.id.hasPrefix("display-") }
        return (all.first { if case .displayPage = $0.control { return true }; return false } ?? (shape(s).form == .desktop ? all.first : nil))?.id
    }
    /// "No limit" only when the helper says so.
    private static func gpuAsked(_ s: Seen) -> String {
        if s.helper == .missing { return "Unknown: the helper does not answer" }
        guard let h = s.status else { return "Not known yet" }
        return h.gpuCapW.map { String.localizedStringWithFormat("At most %.0f W", $0) } ?? "No limit"
    }

    private static func temperature(_ s: Seen) -> ExplorerItem {
        let t = s.sample, has = t.socTempC > 0
        var e = DeviceEvidence(found: has, foundBy: has ? "Sensors in the chip, reported by macOS." : "No temperature is reported now.", here: s.mac)
        e.readFrom = "Temperature sensors in the chip."; e.noControl = "A sensor is only read. Its value is also what makes PerfLimiter hand the fans back."
        var facts = [HardwareFact(name: "Average in the chip", value: has ? String.localizedStringWithFormat("%.0f °C", t.socTempC) : ReadingQuality.unavailable.word, quality: read(has, t, s))]
        if t.socTempMaxC > 0 { facts.append(.init(name: "Warmest sensor", value: String.localizedStringWithFormat("%.0f °C", t.socTempMaxC), quality: fresh(t, s))) }
        return ExplorerItem(id: "sensor", part: .sensor, symbol: "thermometer.medium", name: "Chip temperature", detail: "One figure for the whole chip", facts: facts,
                            source: "Temperature sensors in the chip", updated: has ? t.date : nil, capability: CapabilityRules.answer(e),
                            note: "The bead stands for one number, not for a place. No colour in the picture shows heat, because nothing measures how it spreads.", way: nil, graph: .temperature)
    }

    private static func power(_ s: Seen) -> ExplorerItem {
        let t = s.sample, has = t.systemPowerW > 0, b = s.battery
        var e = DeviceEvidence(found: true, foundBy: has ? "Power sensor of the whole Mac." : "Every Mac has a supply; this one reports no power for it.", here: s.mac)
        if has { e.readFrom = "Power sensor of the system controller." } else { e.noReading = "This Mac reports no power for the whole computer." }
        e.noControl = "Nothing can be set here. Lower the CPU or GPU limit to use less."
        var facts = [watts(.system, t, s, "Whole Mac")]
        facts.append(watts(.chip, t, s, chipShare))
        if b.hasArrived { facts.append(.init(name: "Runs on", value: b.onAC || !b.facts.hasBattery ? "mains power" : "its battery", quality: nil)) }
        if let w = b.adapterWatts { facts.append(.init(name: "Adapter", value: "\(w) W", quality: .rated)) }
        return ExplorerItem(id: "power", part: .power, symbol: "powerplug", name: "Power and ports", detail: "What the whole Mac draws", facts: facts, source: "System controller (SMC)",
                            updated: has ? t.date : nil, capability: CapabilityRules.answer(e), note: "Chip power is part of the whole. The two must not be added. PerfLimiter reads no voltage of the chip or the supply.", way: nil, graph: .systemPower)
    }

    // MARK: words

    private static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }
    private static func gigahertz(_ mhz: Double) -> String { String.localizedStringWithFormat("%.2f GHz", mhz / 1000) }
    private static func fresh(_ t: TelemetrySample, _ s: Seen) -> ReadingQuality { ReadingQuality.measured.aged(s.now.timeIntervalSince(t.date)) }
    private static func read(_ has: Bool, _ t: TelemetrySample, _ s: Seen) -> ReadingQuality { has ? fresh(t, s) : .unavailable }
    private static func watts(_ r: PowerReading, _ t: TelemetrySample, _ s: Seen, _ name: String = "Power") -> HardwareFact {
        let q = t.quality(of: r, now: s.now)
        return HardwareFact(name: name, value: ReadingText.watts(t.watts(r), t.quality(of: r)), quality: q)
    }
    private static func pending(_ fields: Set<String>, _ s: Seen) -> Bool { s.status?.restorePending.contains { fields.contains($0.key.field) } == true }

    /// "3456 × 2234, 120 Hz", asked when the devices are listed.
    nonisolated static func mode(_ id: UInt32) -> String? {
        guard let m = CGDisplayCopyDisplayMode(id) else { return nil }
        return "\(m.pixelWidth) × \(m.pixelHeight)" + (m.refreshRate >= 1 ? ", \(Int(m.refreshRate.rounded())) Hz" : "")
    }
}

extension AppModel {
    var hardwareSeen: HardwareFacts.Seen {
        var s = HardwareFacts.Seen(chip: chip, sample: sample)
        s.fans = fans; s.fanNames = fans.map { fanName($0.index) }; s.fansWanted = fans.map { fanRequested($0.index) }; s.fansReadAt = fansReadAt
        let order = fansInDisplayOrder.map(\.index)
        s.fanSpots = fans.map { order.firstIndex(of: $0.index) ?? 0 }
        s.battery = battery; s.devices = hardware; s.status = helperStatus
        s.helper = !helperInstalled || !helperReachable ? .missing : helperOutdated ? .outdated : .ready
        s.record = CheckMemory.load()
        return s
    }
}

/// Where the last "Check this Mac" is kept: on this Mac only, without a name or serial number.
enum CheckMemory {
    static let key = "check.record"
    static func load(_ d: UserDefaults = .standard) -> CheckRecord? { d.data(forKey: key).flatMap { try? JSONDecoder().decode(CheckRecord.self, from: $0) } }
    static func save(_ r: CheckRecord, _ d: UserDefaults = .standard) { if let x = try? JSONEncoder().encode(r) { d.set(x, forKey: key) } }

    /// What to keep after a check, or nil when what is kept stays as it is. A stopped one says nothing about the controls,
    /// but when it could not give everything back, that is newer than any earlier success.
    static func next(after older: CheckRecord?, chip: ChipInfo, started: Bool, stopped: Bool, outcomes: [(id: String, outcome: DeviceCheck.Outcome)], simulated: Bool, now: Date = Date()) -> CheckRecord? {
        guard stopped else { return record(chip: chip, started: started, stopped: false, outcomes: outcomes, simulated: simulated, now: now) }
        guard started, !simulated, outcomes.contains(where: { $0.id == "back" && $0.outcome == .fails }) else { return nil }
        let only = record(chip: chip, started: true, stopped: false, outcomes: [("back", .fails)], simulated: false, now: now)
        guard var r = older, !r.simulated, let here = only?.mac, r.staleReason(for: here) == nil else { return only }
        r.outcomes["back"] = .fails
        return r
    }
    /// A check that was stopped halfway is not kept: the one before it knows more.
    static func record(chip: ChipInfo, started: Bool, stopped: Bool, outcomes: [(id: String, outcome: DeviceCheck.Outcome)], simulated: Bool, now: Date = Date()) -> CheckRecord? {
        guard started, !stopped, !outcomes.isEmpty else { return nil }
        var o: [String: CheckRecord.Outcome] = [:]
        for x in outcomes { o[x.id] = x.outcome == .works ? .works : x.outcome == .fails ? .fails : x.outcome == .missing ? .missing : .unclear }
        return CheckRecord(mac: CheckedMac(model: chip.modelID, build: ProcessInfo.processInfo.operatingSystemVersionString, driver: chip.gpuDriver), date: now, simulated: simulated, outcomes: o)
    }
}
