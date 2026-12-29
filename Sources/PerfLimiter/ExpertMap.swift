// ExpertMap.swift: what Expert Mode knows about the parts of this Mac: where each belongs, what is read of it, what it is
// connected to, and what nobody can set. Words and readings only. Nothing in this file can change anything.
//
// It is a functional map. It does not say where a chip sits on the board, and it is no guide for repairs.
import Foundation
import PerfLimiterCore
import PerfLimiterShared

enum ExpertNode: String, CaseIterable, Hashable {
    case cpu, cpuClusters, cpuPower, inputPower, cpuBudgets
    case gpu, gpuPower, gpuTarget, gpuMemory, neural, media
    case package, unaccounted, system, adapter, usbC, conversion
    case memory, memoryPressure, swap
    case sensor, thermalPressure, fans, fanControl
    case battery, batteryHealth, batteryInput, maximumCharge
    case displayLight, keyboardLight, audio
    case wireless, storage, ports
    case kernel, powerManagement, sensors, firmware

    enum Group: String, CaseIterable { case processor = "Processor", graphics = "Graphics and media", power = "Power", memory = "Memory", heat = "Heat and cooling", battery = "Battery", people = "Screen, keyboard and sound", connections = "Connections and storage", system = "System" }

    var title: String {
        switch self {
        case .cpu: return "CPU"; case .cpuClusters: return "CPU clusters"; case .cpuPower: return "CPU power"; case .inputPower: return "Input power"; case .cpuBudgets: return "CPU budgets"
        case .gpu: return "GPU"; case .gpuPower: return "GPU power"; case .gpuTarget: return "GPU target"; case .gpuMemory: return "GPU memory"; case .neural: return "Neural Engine"; case .media: return "Media engine"
        case .package: return "Package power"; case .unaccounted: return "Unaccounted power"; case .system: return "Whole Mac draw"; case .adapter: return "Adapter"; case .usbC: return "USB-C input"; case .conversion: return "Conversion"
        case .memory: return "Unified memory"; case .memoryPressure: return "Memory pressure"; case .swap: return "Swap"
        case .sensor: return "Chip temperature"; case .thermalPressure: return "Thermal pressure"; case .fans: return "Cooling"; case .fanControl: return "Fan speed"
        case .battery: return "Battery"; case .batteryHealth: return "Health"; case .batteryInput: return "Battery flow"; case .maximumCharge: return "Maximum charge"
        case .displayLight: return "Display light"; case .keyboardLight: return "Keyboard light"; case .audio: return "Audio"
        case .wireless: return "Wireless"; case .storage: return "Storage"; case .ports: return "Ports and I/O"
        case .kernel: return "Kernel and power"; case .powerManagement: return "Power management"; case .sensors: return "Sensors"; case .firmware: return "Firmware"
        }
    }
    var role: String {
        switch self {
        case .cpu: return "Runs the programs. It is one block of the chip."
        case .cpuClusters: return "Its cores work in groups. Each group has one clock, and macOS decides which work goes where."
        case .cpuPower: return "What all cores together use now."
        case .inputPower: return "How power gets to the CPU: from the adapter or the battery, through conversion and power management, into the chip."
        case .cpuBudgets: return "The supported way to hold the CPU back: programs are paused for part of the time. The cores stay on."
        case .gpu: return "Draws, and computes for many programs. It is one block of the chip."
        case .gpuPower: return "What the GPU uses now, and its clock."
        case .gpuTarget: return "A power target for the whole Mac’s GPU. macOS has none for a single app."
        case .gpuMemory: return "How much of the shared memory the GPU may use. A ceiling, not a reservation."
        case .neural: return "Works for machine learning. macOS has no control for it."
        case .media: return "Encodes and decodes video in the chip."
        case .package: return "The whole chip: CPU, GPU, Neural Engine and the rest inside it."
        case .unaccounted: return "Chip power that belongs to none of the three parts with a reading of their own."
        case .system: return "Everything the Mac uses: the chip, the screen, storage, fans, ports. Not what comes out of the wall."
        case .adapter: return "Feeds the Mac and charges the battery."
        case .usbC: return "The cable and the adapter agree on a voltage. macOS and the power controller do this, not an app."
        case .conversion: return "Turns the input into the many low voltages the parts need. Some of it becomes heat."
        case .memory: return "One memory for CPU, GPU and Neural Engine."
        case .memoryPressure: return "How hard macOS has to work to find room."
        case .swap: return "Memory moved to storage when room is short."
        case .sensor: return "The sensors in the chip, as one average."
        case .thermalPressure: return "macOS’s own word for how much it has to hold back because of heat."
        case .fans: return "Moves the heat out of the case."
        case .fanControl: return "Auto leaves the fans to macOS. A fixed speed stays inside each fan’s own range."
        case .battery: return "Holds the charge, and helps out when the adapter is not enough."
        case .batteryHealth: return "How much it still holds, compared with new."
        case .batteryInput: return "What flows into the battery or out of it."
        case .maximumCharge: return "How full it is allowed to get."
        case .displayLight: return "The light behind or in the screen."
        case .keyboardLight: return "The light under the keys."
        case .audio: return "Speakers, microphones and their amplifiers."
        case .wireless: return "Wi-Fi and Bluetooth."
        case .storage: return "The built-in SSD."
        case .ports: return "Thunderbolt, USB and the other sockets, with their controllers."
        case .kernel: return "The core of macOS: it hands out time on the cores, and memory."
        case .powerManagement: return "Chips and firmware that switch the supplies on and off in the right order."
        case .sensors: return "Temperature, power, current and fan sensors, read through macOS and the system controller."
        case .firmware: return "Starts the Mac and runs its controllers. Apple signs it and updates it with macOS."
        }
    }
    var symbol: String {
        switch self {
        case .cpu, .cpuClusters, .cpuBudgets: return "cpu"
        case .gpu, .gpuPower, .gpuTarget: return "square.stack.3d.up.fill"
        case .neural: return "brain"; case .media: return "film"
        case .cpuPower, .package, .unaccounted, .system, .conversion, .powerManagement: return "bolt.fill"
        case .inputPower, .adapter, .usbC: return "powerplug"
        case .memory, .memoryPressure, .swap, .gpuMemory: return "memorychip"
        case .sensor, .thermalPressure, .sensors: return "thermometer.medium"
        case .fans, .fanControl: return "fanblades.fill"
        case .battery, .batteryHealth, .batteryInput, .maximumCharge: return "battery.75percent"
        case .displayLight: return "sun.max"; case .keyboardLight: return "keyboard"; case .audio: return "speaker.wave.2"
        case .wireless: return "wifi"; case .storage: return "internaldrive"; case .ports: return "cable.connector"
        case .kernel: return "gearshape.2"; case .firmware: return "lock.doc"
        }
    }
    var group: Group {
        switch self {
        case .cpu, .cpuClusters, .cpuPower, .inputPower, .cpuBudgets: return .processor
        case .gpu, .gpuPower, .gpuTarget, .gpuMemory, .neural, .media: return .graphics
        case .package, .unaccounted, .system, .adapter, .usbC, .conversion: return .power
        case .memory, .memoryPressure, .swap: return .memory
        case .sensor, .thermalPressure, .fans, .fanControl: return .heat
        case .battery, .batteryHealth, .batteryInput, .maximumCharge: return .battery
        case .displayLight, .keyboardLight, .audio: return .people
        case .wireless, .storage, .ports: return .connections
        case .kernel, .powerManagement, .sensors, .firmware: return .system
        }
    }
    /// What it is a part of, for the way back up.
    var parent: ExpertNode? {
        switch self {
        case .cpuClusters, .cpuPower, .cpuBudgets: return .cpu
        case .inputPower: return .cpuPower
        case .gpuPower, .gpuTarget, .gpuMemory: return .gpu
        case .unaccounted: return .package
        case .adapter, .conversion: return .system
        case .usbC: return .adapter
        case .memoryPressure, .swap: return .memory
        case .thermalPressure: return .sensor
        case .fanControl: return .fans
        case .batteryHealth, .batteryInput, .maximumCharge: return .battery
        default: return nil
        }
    }
    /// In the chip itself.
    var inChip: Bool { [.cpu, .gpu, .neural, .media, .memory, .sensor, .package].contains(top) }
    var top: ExpertNode { var n = self; while let p = n.parent { n = p }; return n }
    /// From the Mac down to this one.
    var trail: [ExpertNode] { var out = [self]; while let p = out[0].parent { out.insert(p, at: 0) }; return out }

    /// Its place in the picture. Without one it stands in the list only.
    var part: MachinePart? {
        switch self {
        case .inputPower: return .power
        case .cpu, .cpuClusters, .cpuPower, .cpuBudgets: return .cpu
        case .gpu, .gpuPower, .gpuTarget: return .gpu
        case .neural: return .neural; case .media: return .media
        case .package, .unaccounted, .system, .adapter, .usbC, .conversion: return .power
        case .memory, .memoryPressure, .swap, .gpuMemory: return .memory
        case .sensor, .thermalPressure: return .sensor
        case .fans, .fanControl: return .fan(0)
        case .battery, .batteryHealth, .batteryInput, .maximumCharge: return .battery
        case .displayLight: return .display
        default: return nil
        }
    }
    static func whole(_ p: MachinePart) -> ExpertNode {
        switch p {
        case .cpu: return .cpu; case .gpu: return .gpu; case .neural: return .neural; case .media: return .media; case .memory: return .memory
        case .sensor: return .sensor; case .fan: return .fans; case .battery: return .battery; case .display: return .displayLight; case .power: return .system
        }
    }
    /// What it is connected to. Always in both directions.
    var links: [ExpertNode] { Self.wires.compactMap { $0.0 == self ? $0.1 : $0.1 == self ? $0.0 : nil } }
    private static let wires: [(ExpertNode, ExpertNode)] = [
        (.cpuPower, .package), (.gpuPower, .package), (.neural, .package), (.inputPower, .adapter), (.inputPower, .battery), (.inputPower, .conversion), (.inputPower, .package),
        (.package, .conversion), (.package, .system), (.conversion, .powerManagement), (.batteryInput, .adapter), (.batteryInput, .system), (.memory, .gpuMemory), (.memory, .cpu), (.memory, .gpu), (.memory, .neural),
        (.swap, .storage), (.sensor, .fans), (.thermalPressure, .cpuClusters), (.thermalPressure, .fans), (.package, .sensor), (.cpuClusters, .kernel), (.cpuBudgets, .kernel), (.memoryPressure, .kernel),
        (.usbC, .ports), (.maximumCharge, .adapter), (.sensors, .sensor), (.sensors, .fans), (.powerManagement, .firmware), (.displayLight, .system), (.media, .package),
    ]
}

/// The figures the map needs beside those of the Hardware page.
struct ExpertSeen {
    var base: HardwareFacts.Seen
    var thermal = ProcessInfo.ThermalState.nominal
    var kernel: KernelFacts?
    var disk: (free: Double, total: Double)?
    var cpuLevel = 100, gpuLevel = 100, limitsOn = false, gpuMemoryMB: Int?, fansFixed = false
    var budgets = 0
    /// Busiest programs while the list of apps is being read; empty otherwise.
    var busyCPU: [(name: String, cores: Double)] = [], busyGPU: [(name: String, ms: Double)] = []
    /// Who sets the limits now.
    var owner = "Nobody: macOS decides"
}

struct KernelFacts: Equatable {
    var release = "", build = "", uptime = 0.0, load: [Double] = [], cores = 0, active = 0, compressedGB: Double?, swapIns: UInt64?, swapOuts: UInt64?, lowPower = false

    /// Counters of macOS. No program is started for them.
    static func read() -> KernelFacts {
        var f = KernelFacts(), u = utsname()
        if uname(&u) == 0 { f.release = withUnsafeBytes(of: &u.release) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
        let p = ProcessInfo.processInfo
        f.build = p.operatingSystemVersionString; f.uptime = p.systemUptime; f.cores = p.processorCount; f.active = p.activeProcessorCount; f.lowPower = p.isLowPowerModeEnabled
        var l = [Double](repeating: 0, count: 3); if getloadavg(&l, 3) == 3 { f.load = l }
        var v = vm_statistics64(), n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &v) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &n) } }
        if ok == KERN_SUCCESS { f.compressedGB = Double(v.compressor_page_count) * Double(getpagesize()) / 1_073_741_824; f.swapIns = v.swapins; f.swapOuts = v.swapouts }
        return f
    }
}

/// Something that cannot be set, why, and what comes closest.
struct ExpertLock: Identifiable, Equatable {
    let id: String, why: String, closest: String, go: ExpertNode?
}

@MainActor enum ExpertMap {
    /// The steps behind a reading, the reading's own one first. Two readings of the same part keep their own.
    static func route(_ r: MachineReading) -> [ExpertNode] {
        switch r {
        case .cpuUse: return [.cpu, .cpuClusters, .cpuPower, .inputPower, .cpuBudgets]
        case .cpuPower: return [.cpuPower, .inputPower, .cpu, .cpuClusters, .cpuBudgets]
        case .gpuUse: return [.gpu, .gpuPower, .gpuTarget, .gpuMemory]
        case .gpuPower: return [.gpuPower, .gpuTarget, .gpu, .gpuMemory]
        case .neural: return [.neural, .package]
        case .temperature: return [.sensor, .thermalPressure, .fans]
        case .chipPower: return [.package, .cpuPower, .gpuPower, .neural, .unaccounted]
        case .macPower: return [.system, .adapter, .usbC, .batteryInput, .conversion]
        case .memory: return [.memory, .memoryPressure, .swap, .gpuMemory]
        case .fans: return [.fans, .fanControl, .sensor]
        case .battery: return [.battery, .batteryHealth, .batteryInput, .maximumCharge]
        }
    }
    static func tabs(_ r: MachineReading?, for n: ExpertNode, _ s: ExpertSeen) -> [ExpertNode] {
        let all = r.map(route) ?? []
        if all.contains(n) { return all.filter { has($0, s) } }
        return ([n.top] + ExpertNode.allCases.filter { $0 != n.top && $0.top == n.top }).filter { has($0, s) }
    }
    /// Only what this Mac has.
    static func has(_ n: ExpertNode, _ s: ExpertSeen) -> Bool {
        let b = s.base, laptop = HardwareFacts.shape(b).form == .laptop, battery = b.battery.facts.hasBattery
        switch n {
        case .neural: return b.chip.hasNeuralEngine
        case .battery, .batteryHealth, .batteryInput, .maximumCharge: return battery
        case .keyboardLight: return laptop
        case .displayLight: return b.devices.contains { if case .displayPage = $0.control { return true }; return false }
        case .fanControl: return !b.fans.isEmpty
        case .adapter, .usbC: return laptop
        case .gpuMemory: return b.status == nil || b.status?.gpuMemoryRange != nil
        default: return true
        }
    }
    static func all(_ s: ExpertSeen) -> [(ExpertNode.Group, [ExpertNode])] {
        ExpertNode.Group.allCases.compactMap { g in let n = ExpertNode.allCases.filter { $0.group == g && has($0, s) }; return n.isEmpty ? nil : (g, n) }
    }
    /// The way of the power to the processor, as it is now. Functional, not a wiring plan.
    static func powerPath(_ s: ExpertSeen, to end: ExpertNode) -> [ExpertNode] {
        let source: ExpertNode? = !s.base.battery.hasArrived ? nil : !s.base.battery.facts.hasBattery ? nil : s.base.battery.onAC ? .adapter : .battery
        return [source, .conversion, .powerManagement, .package, end].compactMap { $0 }.filter { has($0, s) }
    }
    static let onPowerPath: Set<ExpertNode> = [.inputPower, .cpuPower, .gpuPower, .package, .conversion, .powerManagement, .adapter, .usbC]

    // MARK: what is read

    private static let none = ReadingQuality.unavailable.word
    private static func unread(_ name: String, _ why: String) -> HardwareFact { HardwareFact(name: name, value: none, quality: .unavailable, note: why) }
    private static func watts(_ r: PowerReading, _ name: String, _ s: ExpertSeen) -> HardwareFact {
        let t = s.base.sample; return HardwareFact(name: name, value: ReadingText.watts(t.watts(r), t.quality(of: r)), quality: t.quality(of: r, now: s.base.now))
    }
    private static func n(_ format: String, _ v: Double) -> String { String.localizedStringWithFormat(format, v) }

    /// The facts of the Hardware page where it has them, so that both always say the same.
    static func facts(_ node: ExpertNode, _ s: ExpertSeen) -> [HardwareFact] {
        let b = s.base, t = b.sample, items = HardwareFacts.items(b)
        func of(_ p: MachinePart, _ names: [String]? = nil) -> [HardwareFact] {
            let f = (p == .power ? items.first { $0.id == "power" } : items.first { $0.part == p })?.facts ?? []
            return names.map { w in f.filter { w.contains($0.name) } } ?? f
        }
        func now(_ name: String, _ value: String, _ q: ReadingQuality? = nil, _ note: String = "") -> HardwareFact {
            HardwareFact(name: name, value: value, quality: q == .measured ? ReadingQuality.measured.aged(b.now.timeIntervalSince(t.date)) : q, note: note)
        }
        switch node {
        case .cpu:
            return of(.cpu, ["Busy"]) + [now("Cores", "\(b.chip.performanceCores) \(b.chip.fastCoreLetter) + \(b.chip.efficiencyCores) \(b.chip.slowCoreLetter)")]
                + s.busyCPU.prefix(3).enumerated().map { now($0.offset == 0 ? "Busiest app" : "Then" + String(repeating: " ", count: $0.offset - 1), "\($0.element.name), \(AppText.cores($0.element.cores))", .measured) }
        case .cpuClusters:
            func clock(_ name: String, _ v: Double) -> HardwareFact { v > 0 ? now(name, n("%.2f GHz", v / 1000), .measured) : unread(name, "no clock was reported") }
            return [clock("Performance cores", t.pClusterMHz), clock("Efficiency cores", t.eClusterMHz)] + (t.totalCores > 0 ? [now("Switched on", "\(t.onlineCores > 0 ? t.onlineCores : t.totalCores) of \(t.totalCores) cores", t.onlineCores > 0 ? .measured : nil)] : [])
        case .cpuPower:
            return [watts(.cpu, "CPU", s), watts(.chip, "Of the whole chip", s)]
        case .inputPower:
            return [watts(.cpu, "Goes into the CPU", s), watts(.chip, "Goes into the chip", s), watts(.system, "Used by the whole Mac", s),
                    unread("Voltage of the supply rail", "it is never worked out from watts"), unread("Power from the wall", "the Mac does not measure it")]
        case .cpuBudgets:
            return [now("CPU level", s.limitsOn ? (s.cpuLevel >= 100 ? "No limit" : "\(s.cpuLevel) %") : "Limits are off" + (s.cpuLevel < 100 ? ", \(s.cpuLevel) % is kept for later" : "")),
                    now("Held by the helper", b.helper == .missing || b.status == nil ? "Not known" : b.status!.config.enabled ? (b.status!.config.cpuLevel >= 100 ? "No limit" : "\(b.status!.config.cpuLevel) %") : "Nothing"),
                    now("Apps with a budget", "\(s.budgets)")]
        case .gpu:
            return of(.gpu, ["Busy", "Clock"]) + s.busyGPU.prefix(2).enumerated().map { now($0.offset == 0 ? "Busiest app" : "Then", "\($0.element.name), ≈ \(n("%.0f", $0.element.ms)) ms/s", .estimated) }
        case .gpuPower: return of(.gpu, ["Power", "Clock", "Asked for"])
        case .gpuTarget:
            return [now("Your level", s.gpuLevel >= 100 ? "No limit" : "\(s.gpuLevel) %" + (s.limitsOn ? "" : ", limits are off"))] + of(.gpu, ["Asked for"]).map { HardwareFact(name: "Held by the driver", value: $0.value, quality: $0.quality) } + held("gpu.cap", s) + of(.gpu, ["Power"])
        case .gpuMemory:
            return [now("Your choice", s.gpuMemoryMB.map { "\($0 / 1024) GB" } ?? "Auto")] + of(.memory).filter { $0.name.hasPrefix("For the GPU") } + held("gpu.memory", s)
        case .neural: return of(.neural)
        case .media: return of(.media)
        case .package: return [watts(.chip, "Whole chip", s), watts(.cpu, "CPU", s), watts(.gpu, "GPU", s)] + (b.chip.hasNeuralEngine ? [watts(.ane, "Neural Engine", s)] : [])
        case .unaccounted:
            let own = [t.quality(of: .cpu), t.quality(of: .gpu), t.quality(of: .ane)]
            guard t.socPowerW > 0, own.allSatisfy({ $0 == .measured }) else {
                return [watts(.chip, "Whole chip", s), unread("Not in CPU, GPU or Neural Engine", t.cpuPowerEstimated ? "CPU power is itself worked out from the chip’s, so nothing can be left over" : "not all of the parts were read")]
            }
            let rest = t.socPowerW - t.packagePowerW
            return [watts(.chip, "Whole chip", s), rest < 0 ? unread("Not in CPU, GPU or Neural Engine", "the counters were read at slightly different moments") : now("Not in CPU, GPU or Neural Engine", n("%.1f W", rest), .derived)]
        case .system: return of(.power, ["Whole Mac", "Runs on"]) + (b.battery.batteryWatts != nil ? of(.battery, ["Flow"]).map { HardwareFact(name: "Battery", value: $0.value, quality: $0.quality) } : [])
        case .adapter:
            let on = b.battery.onAC
            return [now("Connected", b.battery.hasArrived ? (on ? "Yes" : "No") : none), on ? of(.power, ["Adapter"]).first.map { HardwareFact(name: "Rating on the adapter", value: $0.value, quality: .rated, note: "not what it delivers") } ?? unread("Rating", "the adapter gives none") : now("Rating", "—"),
                    unread("Power it delivers now", "the Mac reports none to apps")]
        case .usbC: return [unread("Voltage and current agreed on", "PerfLimiter has no reading of it"), now("Rating of the adapter", b.battery.adapterWatts.map { "\($0) W" } ?? none, b.battery.adapterWatts == nil ? .unavailable : .rated)]
        case .conversion: return [unread("Losses", "they are not measured, and not worked out from the other figures"), watts(.system, "Whole Mac", s), watts(.chip, "Of it the chip", s)]
        case .memory: return of(.memory, ["In use", "Pressure", "Swap"]) + (t.dramPowerW > 0 ? [now("Power", t.dramPowerW.watts, .measured)] : [])
        case .memoryPressure: return of(.memory, ["Pressure", "In use"]) + (s.kernel?.compressedGB.map { [now("Compressed", n("%.1f GB", $0), .measured)] } ?? [])
        case .swap: return of(.memory, ["Swap"]) + (s.kernel.flatMap { k in k.swapIns.map { [now("Read back since the start", "\($0.formatted()) times", .measured), now("Moved out since the start", "\((k.swapOuts ?? 0).formatted()) times", .measured)] } } ?? [])
        case .sensor: return of(.sensor) + [now("Read", t.date.formatted(date: .omitted, time: .standard))]
        case .thermalPressure: return [HardwareFact(name: "macOS says", value: word(s.thermal), quality: .measured)] + of(.sensor, ["Average in the chip"])
        case .fans:
            if b.fans.isEmpty { return b.chip.fanCount > 0 ? [unread("Fans", "the controller gives no speed for them")] : [now("Fans", "None. This Mac cools itself without one, or keeps its fan to itself.")] }
            return items.filter { $0.id.hasPrefix("fan-") }.flatMap { i in i.facts.map { HardwareFact(name: "\(i.name): \($0.name.lowercased())", value: $0.value, quality: $0.quality, note: $0.note) } }
        case .fanControl: return [now("Your choice", s.fansFixed ? "Fixed speed" : "Auto")] + b.fans.enumerated().map { k, f in now(k < b.fanNames.count ? b.fanNames[k] : "Fan \(k + 1)", FanFinding.asked(f)) } + held("fan.speed", s)
        case .battery: return of(.battery, ["Charge", "Flow", "Voltage"])
        case .batteryHealth: return of(.battery, ["Capacity left of new", "Charge cycles"])
        case .batteryInput: return of(.battery, ["Flow", "Voltage"]) + of(.power, ["Runs on", "Whole Mac"])
        case .maximumCharge: return of(.battery, ["Charge"]) + [now("Limit", "On the Battery page")]
        case .displayLight: return of(.display) + held("display.brightness", s)
        case .keyboardLight: return [unread("Brightness", "PerfLimiter does not read it")]
        case .audio: return [unread("Use and power", "PerfLimiter does not read them")]
        case .wireless: return [unread("Traffic and power", "PerfLimiter does not read them")]
        case .storage: return (s.disk.map { [now("Free", "\(n("%.0f", $0.free)) of \(n("%.0f GB", $0.total))", .measured)] } ?? [unread("Free", "macOS gave no figure")]) + [unread("Read and write speed", "PerfLimiter does not read it")]
        case .ports: return [unread("What is connected", "System Information of macOS lists it")]
        case .kernel:
            guard let k = s.kernel else { return [unread("Counters", "not read yet")] }
            return [now("macOS", k.build), now("Kernel", "Darwin " + k.release), now("Up for", AppText.time(k.uptime)), k.load.count == 3 ? now("Load, 1, 5 and 15 minutes", k.load.map { n("%.2f", $0) }.joined(separator: " · "), .measured) : unread("Load", "not reported"),
                    now("Cores given out", "\(k.active) of \(k.cores)", .measured), now("Low Power Mode", k.lowPower ? "On" : "Off", .measured), now("Thermal pressure", word(s.thermal), .measured)] + (k.compressedGB.map { [now("Compressed memory", n("%.1f GB", $0), .measured)] } ?? [])
        case .powerManagement: return [unread("Voltages and rails", "macOS gives apps no reading of them")]
        case .sensors: return of(.sensor) + (b.fansReadAt.map { [now("Fan controller read", $0.formatted(date: .omitted, time: .standard))] } ?? []) + [now("Other figures read", t.date.formatted(date: .omitted, time: .standard))]
        case .firmware: return [now("Part of", s.kernel?.build ?? b.build)]
        }
    }
    static func word(_ t: ProcessInfo.ThermalState) -> String { switch t { case .nominal: return "Nominal"; case .fair: return "Fair"; case .serious: return "Serious"; case .critical: return "Critical"; @unknown default: return "Unknown" } }
    /// What the helper says about one control: asked for, set, and what was there before.
    private static func held(_ field: String, _ s: ExpertSeen) -> [HardwareFact] {
        guard field == "display.brightness" || s.base.helper != .missing else { return [HardwareFact(name: "Helper", value: "Does not answer", quality: nil)] }
        return (s.base.status?.fields ?? []).filter { $0.key.field == field && $0.state != .managedByMacOS }.flatMap { f -> [HardwareFact] in
            let who = f.key.scope == "system" ? "" : " (\(f.key.scope))"
            return [HardwareFact(name: "Read back" + who, value: f.state == .restorePending ? "Not given back yet" : f.state == .userOverride ? "Changed by something else" : ControlCatalog.words(f.applied, field: field), quality: nil, note: f.lastCheck.map { "at " + $0.formatted(date: .omitted, time: .standard) } ?? ""),
                    HardwareFact(name: "Before PerfLimiter" + who, value: ControlCatalog.words(f.original, field: field), quality: nil)]
        }
    }
    static func source(_ n: ExpertNode) -> String {
        switch n.top {
        case .cpu: return "CPU counters of macOS, energy counters of the chip"
        case .gpu: return n == .gpuMemory ? "A kernel setting, read back by the helper" : "GPU driver, energy counters of the chip"
        case .neural: return "Energy counters of the chip"
        case .package, .system: return "System controller (SMC), macOS power sources"
        case .memory: return "Memory statistics of macOS"
        case .sensor: return n == .thermalPressure ? "macOS" : "Temperature sensors in the chip"
        case .fans: return "The Mac’s fan controller"
        case .battery: return "macOS power sources and the battery’s own controller"
        case .displayLight: return "macOS"
        case .storage: return "The file system of macOS"
        case .kernel, .firmware: return "Counters of the macOS kernel"
        case .sensors: return "macOS and the system controller"
        default: return "None"
        }
    }

    // MARK: what cannot be set

    static let locks: [ExpertLock] = [
        .init(id: "Switch the CPU or single cores off", why: "The kernel refuses it, also for an administrator. Ending a CPU budget is something else: the CPU is never off.", closest: "CPU budgets", go: .cpuBudgets),
        .init(id: "Switch the GPU off", why: "macOS draws everything with it and has no such interface.", closest: "GPU target", go: .gpuTarget),
        .init(id: "Voltage tables and supply rails", why: "No macOS interface reads or writes them. A wrong value can destroy the Mac.", closest: "CPU budgets and GPU target lower the power", go: .cpuBudgets),
        .init(id: "Power management chips (PMIC)", why: "Only Apple’s signed firmware talks to them.", closest: "GPU target", go: .gpuTarget),
        .init(id: "Force a USB-C input voltage", why: "The Mac and the adapter agree on it by themselves. There is no setter.", closest: "Maximum charge", go: .maximumCharge),
        .init(id: "Change kernel settings by hand", why: "PerfLimiter has no box for administrator commands. Only its few checked settings are written.", closest: "GPU memory", go: .gpuMemory),
        .init(id: "Change firmware", why: "It is signed by Apple and checked at every start. PerfLimiter never lowers that protection.", closest: "Software Update in macOS", go: nil),
        .init(id: "Override a sensor", why: "Heat protection depends on true readings.", closest: "Fan speed", go: .fanControl),
        .init(id: "Limit the Neural Engine or media engine", why: "macOS has no control for either.", closest: "Quit the app that uses it, or give it a CPU budget", go: .cpuBudgets),
    ]
    static func locks(for n: ExpertNode) -> [ExpertLock] {
        func l(_ k: Int...) -> [ExpertLock] { k.map { locks[$0] } }
        switch n {
        case .kernel: return locks
        case .cpu, .cpuBudgets: return l(0); case .cpuPower, .inputPower: return l(2); case .cpuClusters: return l(0, 2)
        case .gpu, .gpuTarget: return l(1); case .gpuPower: return l(2); case .neural, .media: return l(8)
        case .conversion, .powerManagement: return l(2, 3); case .usbC, .adapter, .batteryInput: return l(4)
        case .sensor, .sensors, .thermalPressure: return l(7); case .firmware: return l(6); case .gpuMemory: return l(5)
        default: return []
        }
    }
}
