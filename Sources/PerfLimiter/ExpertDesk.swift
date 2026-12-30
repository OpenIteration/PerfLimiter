// ExpertDesk.swift: where somebody is in Expert Mode, and the careful way to a change: look, choose, warning, review, Apply, read back.
//
// Looking never writes. A change goes out only from the review, once, through the same setters as the ordinary pages, after the same
// questions, and only if nothing moved since it was shown. Cancel, Esc, leaving, or a check that fails sends nothing.
import SwiftUI
import Combine
import PerfLimiterCore
import PerfLimiterShared

enum ExpertControl: String, CaseIterable {
    case cpuLevel, gpuLevel, gpuMemory, fans
    var node: ExpertNode { switch self { case .cpuLevel: return .cpuBudgets; case .gpuLevel: return .gpuTarget; case .gpuMemory: return .gpuMemory; case .fans: return .fanControl } }
    var title: String { switch self { case .cpuLevel: return "CPU level"; case .gpuLevel: return "GPU level"; case .gpuMemory: return "GPU memory"; case .fans: return "Fan speed" } }
    var asks: ExperimentalControl? { switch self { case .cpuLevel: return nil; case .gpuLevel: return .gpuPower; case .gpuMemory: return .gpuMemory; case .fans: return .fans } }
    var interface: String {
        switch self {
        case .cpuLevel: return "PerfLimiter’s helper pauses programs for part of the time, and Low Power Mode of macOS"
        case .gpuLevel: return "A power target in the GPU driver, not documented by Apple, set by the helper"
        case .gpuMemory: return "A kernel setting, not documented for apps, set by the helper"
        case .fans: return "Keys of the fan controller, not documented by Apple, set by the helper"
        }
    }
    var scope: String { self == .cpuLevel ? "The whole Mac, except the apps you excluded" : "The whole Mac" }
    var effects: String {
        switch self {
        case .cpuLevel: return "Everything gets slower. At low levels sound can stop and calls can drop."
        case .gpuLevel: return "Drawing can stutter in every app."
        case .gpuMemory: return "Too much leaves too little for macOS, which can freeze the Mac. Too little, and big AI models do not load. Only programs started afterwards see it."
        case .fans: return "Too slow, and the Mac gets warmer. Fast is loud. When the chip gets very hot, PerfLimiter gives the fans back."
        }
    }
    var expiry: String { self == .cpuLevel || self == .gpuLevel ? "Until you change it, limits go off, or PerfLimiter quits." : "Until you choose Auto, or PerfLimiter quits." }
    var recovery: String { asks?.recovery ?? "Back to normal: move the level to 100 %, switch limits off, or use Restore everything." }
    /// nil: no limit, or Auto.
    func words(_ v: Int?) -> String {
        guard let v else { return self == .cpuLevel || self == .gpuLevel ? "No limit" : "Auto (macOS decides)" }
        switch self { case .cpuLevel, .gpuLevel: return "\(v) %"; case .gpuMemory: return "\(v / 1024) GB"; case .fans: return "\(v.formatted()) rpm" }
    }
}

struct ExpertChange: Equatable { let control: ExpertControl, before: Int?, after: Int? }

@MainActor final class ExpertDesk: ObservableObject {
    static let warning = "Changing power or cooling can interrupt work, cause overheating or shut down your Mac. Save your work first."
    enum Step: Equatable { case look, warn(ExpertChange), review(ExpertChange), applying(ExpertChange), done(ExpertChange), failed(String) }

    /// Off at every start, and off again when the Settings window closes.
    @Published private(set) var on = false
    /// The row in the panel is unfolded.
    @Published var unfolded = false
    @Published private(set) var node: ExpertNode?
    /// The reading somebody came with. Chip power and the draw of the whole Mac belong to the same part and stay apart by it.
    @Published private(set) var reading: MachineReading?
    /// Under the pointer or the keyboard: shown in the picture, opens nothing.
    @Published private(set) var preview: MachineReading?
    @Published private(set) var step = Step.look
    @Published var draft: Int?
    private(set) var warned = false
    private var back: [(ExpertNode?, MachineReading?)] = [], run = 0
    unowned let app: AppModel
    /// How long the helper has to say that a change is there.
    var patience = (looks: 16, apart: 0.5)

    init(app: AppModel) { self.app = app }

    // MARK: looking

    func enter() { if !on { on = true; node = nil; reading = nil; back = [] } }
    func leave() {
        guard on else { return }
        cancel(); on = false; node = nil; reading = nil; preview = nil; back = []; unfolded = false; warned = false
    }
    func open(_ r: MachineReading) { go(ExpertMap.route(r)[0], r) }
    func open(_ n: ExpertNode) { go(n, reading.flatMap { ExpertMap.route($0).contains(n) ? $0 : nil }) }
    private func go(_ n: ExpertNode?, _ r: MachineReading?) {
        guard on, n != node || r != reading else { return }
        cancel(); back.append((node, reading)); if back.count > 40 { back.removeFirst() }
        node = n; reading = r
    }
    var canGoBack: Bool { !back.isEmpty }
    func goBack() { guard let b = back.popLast() else { return }; cancel(); node = b.0; reading = b.1 }
    func whole() { go(nil, nil) }
    /// A part was chosen in the picture or the list itself.
    func picked(_ p: MachinePart?) {
        guard on else { return }
        guard let p else { if node?.part != nil { whole() }; return }
        let same: Bool = { if case .fan = p, case .fan? = node?.part { return true }; return node?.part == p }()
        if !same { go(ExpertNode.whole(p), nil) }
    }
    func hover(_ r: MachineReading, _ on: Bool) { if on { if preview != r { preview = r } } else if preview == r { preview = nil } }
    /// The page went away or was covered: nothing half chosen stays behind.
    func gone() { preview = nil; cancel() }

    // MARK: changing

    func value(_ c: ExpertControl) -> Int? {
        switch c {
        case .cpuLevel: return app.config.cpuLevel >= 100 ? nil : app.config.cpuLevel
        case .gpuLevel: return app.config.gpuLevel >= 100 ? nil : app.config.gpuLevel
        case .gpuMemory: return app.config.gpuMemoryMB
        case .fans: return app.config.fanRPM ?? app.config.fanRPMs?.max()
        }
    }
    func range(_ c: ExpertControl) -> (ClosedRange<Double>, step: Double)? {
        switch c {
        case .cpuLevel, .gpuLevel: return (10...100, 10)
        case .gpuMemory: return app.gpuMemoryRange.map { (Double($0.minMB)...Double($0.maxMB), 1024) }
        case .fans: return app.fanCommonRange.map { ($0, 50) }
        }
    }
    /// Why it cannot be changed from here now, and where to go for it.
    func block(_ c: ExpertControl, handingBack: Bool = false) -> QuickCard.GPUBlock? {
        switch c {
        case .cpuLevel: return app.limitBlock
        case .gpuLevel: return app.apps.quick.gpuBlock(for: nil)
        case .gpuMemory, .fans:
            if !app.helperReachable { return .init(why: app.helperInstalled ? "The helper is not answering." : "Needs the helper.", button: "Helper", page: "helper") }
            if app.checking || app.calibrating { return .init(why: "PerfLimiter is measuring this Mac.") }
            if handingBack { return nil }
            if app.overclockOn { return .init(why: "Sustained performance has the fans and the GPU memory now.", button: "Open Limits", page: "limits") }
            if app.goals.run != nil { return .init(why: "A goal is running.", button: "Open Goals", page: "goals") }
            if app.helperStatus?.undocumentedHeld == true { return .init(why: app.helperStatus?.heldBack ?? "Not used on this macOS until a check has passed.", button: "Open Check", page: "check") }
            if range(c) == nil { return .init(why: c == .fans ? "This Mac reports no fan range." : "This macOS has no such setting.") }
            if c == .fans, !app.fansAloneAvailable, !app.config.enabled { return .init(why: "The installed helper holds a fixed speed only while limits are on.", button: "Open Limits", page: "limits") }
            return nil
        }
    }
    private func tidy(_ v: Int?, _ c: ExpertControl) -> Int? {
        guard let v, let r = range(c) else { return nil }
        let x = min(r.0.upperBound, max(r.0.lowerBound, (Double(v) / r.step).rounded() * r.step))
        if c == .cpuLevel || c == .gpuLevel, x >= 100 { return nil }
        return Int(x)
    }
    /// From the slider to the review. Before the first one of a visit stands the warning.
    func propose(_ c: ExpertControl, _ v: Int?) {
        guard on, !busy else { return }
        let x = ExpertChange(control: c, before: value(c), after: tidy(v, c))
        guard x.before != x.after else { step = .look; draft = nil; return }
        if let b = block(c, handingBack: x.after == nil) { step = .failed(b.why + " Nothing was changed."); return }
        step = warned ? .review(x) : .warn(x)
    }
    func savedMyWork() { if case .warn(let x) = step { warned = true; step = .review(x) } }
    func cancel() { run += 1; draft = nil; if step != .look { step = .look } }
    var busy: Bool { if case .applying = step { return true }; return false }
    /// The question about an undocumented control still stands open.
    func mustAsk(_ x: ExpertChange) -> Bool { x.after != nil && x.control.asks.map { !app.consent.permits($0, handingBack: false) } ?? false }
    func ask(_ x: ExpertChange) { if let c = x.control.asks { _ = app.mayUse(c) } }

    func apply() {
        guard on, case .review(let x) = step, !mustAsk(x) else { return }
        if let b = block(x.control, handingBack: x.after == nil) { step = .failed(b.why + " Nothing was changed."); return }
        guard value(x.control) == x.before else { step = .failed("It was changed somewhere else meanwhile. Nothing was changed from here."); return }
        step = .applying(x); draft = nil; run += 1
        switch x.control {
        case .cpuLevel: app.setCPU(x.after ?? 100)
        case .gpuLevel: app.setGPU(x.after ?? 100)
        case .gpuMemory: app.setGPUMemory(x.after)
        case .fans: app.setFanRPM(x.after)
        }
        guard value(x.control) == x.after else { step = .failed("PerfLimiter did not take the value. Nothing was sent."); return }
        let mine = run
        Task { [weak self, patience] in
            for _ in 0..<patience.looks {
                try? await Task.sleep(nanoseconds: UInt64(patience.apart * 1e9))
                guard let self, self.run == mine else { return }
                if self.value(x.control) != x.after { self.step = .failed("Something else changed it right after."); return }
                if self.isThere(x) { self.step = .done(x); return }
                self.app.refreshStatus()
            }
            guard let self, self.run == mine else { return }
            self.step = .failed("The helper did not confirm \(x.control.words(x.after)). It may not be in force. \(x.control.recovery)")
        }
    }
    /// Only what the helper read back counts, not what was asked for.
    func isThere(_ x: ExpertChange) -> Bool {
        guard app.helperReachable, !app.applying, app.applyWork == nil, let s = app.helperStatus else { return false }
        func field(_ name: String) -> [FieldStatus] { (s.fields ?? []).filter { $0.key.field == name } }
        func set(_ name: String) -> Bool { let f = field(name); return !f.isEmpty && f.allSatisfy { $0.state == .applied } }
        func free(_ name: String) -> Bool { !field(name).contains { $0.state == .applied || $0.state == .restorePending } }
        switch x.control {
        case .cpuLevel: return s.config.enabled && s.applied && s.config.cpuLevel == (x.after ?? 100)
        case .gpuLevel: return x.after == nil ? s.gpuCapW == nil && free("gpu.cap") : s.config.gpuLevel == x.after && s.gpuCapW != nil && set("gpu.cap")
        case .gpuMemory: return x.after == nil ? s.config.gpuMemoryMB == nil && free("gpu.memory") : s.gpuMemoryLimitMB == x.after && set("gpu.memory")
        case .fans: return x.after == nil ? !s.config.wantsFixedFans && free("fan.speed") : s.config.fanRPM == x.after && set("fan.speed")
        }
    }
    /// Something is still to be given back to macOS.
    var owed: Bool { app.helperReachable && app.helperStatus?.restorePending.isEmpty == false }
}

extension AppModel {
    enum LimitWords {
        static let linked = "CPU and GPU are linked, so one would move the other as well.", off = "Limits are switched off, so a level would only be noted down, not applied."
    }
    /// Why a level for the whole Mac cannot be moved without changing something else as well.
    var limitBlock: QuickCard.GPUBlock? {
        if !helperReachable { return .init(why: helperInstalled ? "The helper is not answering." : "Needs the helper.", button: "Helper", page: "helper") }
        if checking || calibrating { return .init(why: "PerfLimiter is measuring this Mac.") }
        if overclockOn { return .init(why: "Sustained performance is on, and it runs without these limits.", button: "Open Limits", page: "limits") }
        if goals.run != nil { return .init(why: "A goal is running and may set the limits.", button: "Open Goals", page: "goals") }
        if let p = profiles.current { return .init(why: "The profile “\(p.name)” sets the limits now.", button: "Open Profiles", page: "profiles") }
        if optimizeOn { return .init(why: "Optimize is on. Moving a level here would switch it off.", button: "Open Optimize", page: "optimize") }
        if config.linked { return .init(why: LimitWords.linked, button: "Open Limits", page: "limits") }
        if !config.enabled { return .init(why: LimitWords.off, button: "Open Limits", page: "limits") }
        return nil
    }
    /// From the panel into the map.
    func exploreHardware() { inside.live(); expert.enter(); go(to: "hardware", nil) }
    func expertSeen(for n: ExpertNode?) -> ExpertSeen {
        var s = ExpertSeen(base: hardwareSeen)
        s.thermal = ProcessInfo.processInfo.thermalState
        if let n, [.kernel, .memoryPressure, .swap, .firmware].contains(n) { s.kernel = KernelFacts.read() }
        if n == .storage, let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]), let a = v.volumeAvailableCapacity, let t = v.volumeTotalCapacity { s.disk = (Double(a) / 1e9, Double(t) / 1e9) }
        s.cpuLevel = config.cpuLevel; s.gpuLevel = config.gpuLevel; s.limitsOn = config.enabled; s.gpuMemoryMB = config.gpuMemoryMB; s.fansFixed = fanCustom; s.budgets = apps.budgetCount
        if apps.menuVisible || apps.windowVisible {
            s.busyCPU = apps.items.compactMap { i in i.cores.map { (i.name, $0) } }.filter { $0.1 >= 0.05 }.sorted { $0.1 > $1.1 }
            s.busyGPU = apps.items.compactMap { i in i.gpu.map { (i.name, $0) } }.filter { $0.1 >= 1 }.sorted { $0.1 > $1.1 }
        }
        s.owner = overclockOn ? "Sustained performance" : goals.run != nil ? "A goal" : profiles.current.map { "The profile “\($0.name)”" } ?? (optimizeOn ? "Optimize" : config.enabled || heldAlone ? "You, by hand" : "Nobody: macOS decides")
        return s
    }
}
