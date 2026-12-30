// Expert Mode over a pretend helper that keeps what it is told, reads it back, and can be told to fail. Nothing of this Mac is changed.
import Testing
import Foundation
import SwiftUI
import AppKit
@testable import PerfLimiterCore
@testable import PerfLimiterShared
@testable import PerfLimiter

private let folder = ProcessInfo.processInfo.environment["PERFLIMITER_PICTURES"]
private let isolated = HelperClient.pictures && HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil

/// Stands in for the helper and its adapters.
private final class PretendAdapters: HelperClient {
    var sent: [LimitConfig] = [], config = LimitConfig(), takes = true, pending = false
    private func field(_ name: String, _ title: String, _ v: Double) -> FieldStatus {
        FieldStatus(key: FieldKey(name), title: title, unit: "", capability: .experimental, method: "pretend", original: .number(0), requested: .number(v), applied: takes ? .number(v) : nil, state: pending ? .restorePending : takes ? .applied : .userOverride, note: "", lastCheck: Date())
    }
    var status: HelperStatus {
        var s = HelperStatus(); s.config = config; s.applied = config.enabled; s.fansAlone = true; s.perFanSpeeds = true
        s.gpuMemoryRange = GPUMemoryRange(totalMB: 49_152, defaultMB: 36_864); s.gpuMemoryLimitMB = takes ? config.gpuMemoryMB ?? 0 : 0
        s.gpuCapW = config.enabled && config.gpuLevel < 100 && takes ? 20 : nil
        var f: [FieldStatus] = []
        if config.enabled, config.gpuLevel < 100 { f.append(field("gpu.cap", "GPU", 20)) }
        if let m = config.gpuMemoryMB { f.append(field("gpu.memory", "GPU memory", Double(m))) }
        if let r = config.fanRPM { f.append(field("fan.speed", "Fan", Double(r))) }
        s.fields = f; return s
    }
    override func status(_ done: @escaping (HelperStatus?) -> Void) { let s = status; DispatchQueue.main.async { done(s) } }
    override func heartbeat(_ done: @escaping (Bool) -> Void) { done(true) }
    override func beginSession(minutes: Int, _ done: @escaping (UInt64) -> Void) { DispatchQueue.main.async { done(5) } }
    override func releaseAll(_ done: @escaping (HelperStatus?) -> Void) { sent.append(LimitConfig()); config = LimitConfig(); let s = status; DispatchQueue.main.async { done(s) } }
    override func apply(_ c: LimitConfig, _ done: @escaping (HelperStatus?) -> Void) { sent.append(c); config = c; let s = status; DispatchQueue.main.async { done(s) } }
    override func applyAndWait(_ c: LimitConfig) { sent.append(c); config = c }
}

@MainActor private final class Expedition {
    let helper = PretendAdapters(), m: AppModel
    var x: ExpertDesk { m.expert }
    init(allowed: [ExperimentalControl] = ExperimentalControl.allCases, fans: Int = 2) {
        SliderMemory().defaults.removeObject(forKey: SliderMemory.key)
        m = AppModel(helper: helper).onPretendMac(); m.stopMonitoring()
        m.helperInstalled = true; m.helperReachable = true; m.helperOutdated = false; m.helperStatus = helper.status; m.config = LimitConfig()
        m.consent = ExperimentalConsent(saved: allowed.map(\.rawValue)); m.chip.fanCount = fans
        m.sample = Made.sample(); m.sample.date = Date(); m.sample.fanRPM = [2100, 2300]; m.sample.batteryPercent = 0.8
        m.fans = (0..<fans).map { FanInfo(index: $0, minRPM: 1350, maxRPM: 5777, actualRPM: 2000, targetRPM: 2000, mode: 0) }
        m.expert.patience = (6, 0.1)
    }
    func wait(_ s: Double = 0.1) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)); if s >= 0.5 { await m.hasSent() } }
    func limiting() async { await wait(0.2); m.setCPU(70); m.setEnabled(true); await wait(0.5); m.refreshStatus(); await wait() }
    func finish() async { for _ in 0..<40 where x.busy { await wait() } }
}

@MainActor private func look(_ s: HardwareFacts.Seen) -> ExpertSeen { ExpertSeen(base: s) }

@MainActor @Suite struct ExpertMapTests {
    @Test func eightReadingsHaveTheirOwnWay() {
        let want: [(PanelReading, [ExpertNode])] = [
            (.meter(.cpu), [.cpu, .cpuClusters, .cpuPower, .inputPower, .cpuBudgets]), (.meter(.gpu), [.gpu, .gpuPower, .gpuTarget, .gpuMemory]),
            (.small(.temperature), [.sensor, .thermalPressure, .fans]), (.small(.chipPower), [.package, .cpuPower, .gpuPower, .neural, .unaccounted]),
            (.small(.macPower), [.system, .adapter, .usbC, .batteryInput, .conversion]), (.small(.memory), [.memory, .memoryPressure, .swap, .gpuMemory]),
            (.small(.fans), [.fans, .fanControl, .sensor]), (.small(.battery), [.battery, .batteryHealth, .batteryInput, .maximumCharge]),
        ]
        for (r, way) in want { #expect(ExpertMap.route(MachineReading(r)) == way && ExpertMap.tabs(MachineReading(r), for: way[0], look(Made.seen())) == way, "\(r)") }
        #expect(ExpertMap.route(.chipPower)[0] != ExpertMap.route(.macPower)[0] && MachineReading.chipPower.part == MachineReading.macPower.part, "one part, two readings")
    }
    @Test func everyNodeIsReachableAndLinksGoBothWays() {
        for n in ExpertNode.allCases {
            for l in n.links { #expect(l.links.contains(n) && l != n, "\(n) \(l)") }
            #expect(n.trail.last == n && !n.role.isEmpty && !n.title.isEmpty)
        }
        #expect(Set(ExpertMap.all(look(Made.seen())).flatMap(\.1)) == Set(ExpertNode.allCases))
        #expect(Set(ExpertNode.allCases.map(\.title)).count == ExpertNode.allCases.count)
    }
    @Test func onlyWhatThisMacHas() {
        let bare = look(Made.seen(fans: 0)), desk = look(Made.seen(laptop: false, fans: 1))
        #expect(!ExpertMap.has(.fanControl, bare) && ExpertMap.has(.fans, bare) && ExpertMap.facts(.fans, bare)[0].value.contains("None"))
        #expect(ExpertMap.tabs(.fans, for: .fans, bare) == [.fans, .sensor])
        for n in [ExpertNode.battery, .maximumCharge, .keyboardLight, .adapter, .displayLight] { #expect(!ExpertMap.has(n, desk), "\(n)") }
        let two = ExpertMap.facts(.fans, look(Made.seen())); #expect(two.contains { $0.name == "Left fan: turning now" } && two.contains { $0.name == "Right fan: turning now" })
        #expect(two.filter { $0.name.hasSuffix("turning now") }.map(\.value).count == 2 && two.contains { $0.name == "Left fan: its own range" })
    }
    @Test func threePowersStayApartAndNoVoltageIsMadeUp() {
        let s = look(Made.seen()), f = ExpertMap.facts(.inputPower, s)
        func v(_ n: String) -> HardwareFact? { f.first { $0.name == n } }
        #expect(v("Goes into the CPU")?.value != v("Goes into the chip")?.value && v("Goes into the chip")?.value != v("Used by the whole Mac")?.value)
        #expect(v("Voltage of the supply rail")?.quality == .unavailable && v("Power from the wall")?.quality == .unavailable)
        for n in ExpertNode.allCases where n.group != .battery { for x in ExpertMap.facts(n, s) where x.name.lowercased().contains("volt") { #expect(x.quality == .unavailable, "\(n) \(x)") } }
        #expect(ExpertMap.facts(.adapter, s).first { $0.name == "Rating on the adapter" }?.quality == .rated)
        #expect(ExpertMap.facts(.unaccounted, s).last?.quality == .derived && ExpertMap.facts(.unaccounted, s).last?.value.contains("2") == true)
        var guessed = Made.seen(); guessed.sample.cpuPowerEstimated = true; #expect(ExpertMap.facts(.unaccounted, look(guessed)).last?.quality == .unavailable, "no rest out of a figure that is itself the rest")
        var none = Made.seen(); none.sample.socPowerW = 0; #expect(ExpertMap.facts(.unaccounted, look(none)).last?.quality == .unavailable)
    }
    @Test func theWayOfThePowerFollowsTheSource() {
        var b = Made.seen(); #expect(ExpertMap.powerPath(look(b), to: .cpuPower) == [.adapter, .conversion, .powerManagement, .package, .cpuPower])
        b.battery.onAC = false; #expect(ExpertMap.powerPath(look(b), to: .cpuPower).first == .battery)
        #expect(ExpertMap.powerPath(look(Made.seen(laptop: false)), to: .cpuPower).first == .conversion)
    }
    @Test func missingAndOldFiguresSaySo() {
        var s = Made.seen(); s.now = Made.day.addingTimeInterval(120)
        #expect(ExpertMap.facts(.package, look(s))[0].quality == .stale && ExpertMap.facts(.cpuClusters, look(s))[0].quality == .stale)
        s.sample = TelemetrySample(); for n in [ExpertNode.cpuPower, .package, .cpuClusters, .system] { #expect(ExpertMap.facts(n, look(s))[0].quality == .unavailable, "\(n)") }
        #expect(ExpertMap.facts(.kernel, look(s))[0].quality == .unavailable)
        var k = look(Made.seen()); k.kernel = .read(); let f = ExpertMap.facts(.kernel, k)
        #expect(f.contains { $0.name == "Up for" } && f.contains { $0.name.hasPrefix("Load") } && k.kernel!.uptime > 0 && !k.kernel!.release.isEmpty)
    }
    @Test func whatIsLockedHasAReasonAndNoSwitch() {
        #expect(ExpertMap.locks.allSatisfy { !$0.why.isEmpty && !$0.closest.isEmpty } && ExpertMap.locks(for: .kernel).count == ExpertMap.locks.count)
        for word in ["CPU", "GPU off", "Voltage", "PMIC", "USB-C", "kernel", "firmware", "sensor"] { #expect(ExpertMap.locks.contains { $0.id.contains(word) }, "\(word)") }
        #expect(ExpertMap.locks[0].why.contains("never off"), "ending a budget is not switching the CPU off")
        #expect(Set(ExpertControl.allCases.map(\.node)).isDisjoint(with: [.inputPower, .usbC, .conversion, .powerManagement, .firmware, .sensors, .neural, .media]))
    }
}

/// Closing a window is told apart from covering it. The window here is never on screen.
@MainActor @Suite struct WindowClosing {
    @Test func closingIsReportedOnceAndHidingIsNot() async {
        var closed = 0
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: [.titled], backing: .buffered, defer: true); w.isReleasedWhenClosed = false
        let t = WindowVisibilityReader.Tracker(); t.closed = { closed += 1 }; w.contentView = t
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: w); try? await Task.sleep(nanoseconds: 50_000_000); #expect(closed == 0)
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: w); try? await Task.sleep(nanoseconds: 50_000_000); #expect(closed == 1)
    }
}

extension WholeApp { @MainActor @Suite(.serialized, .enabled(if: isolated)) struct WholeAppExpert {
    @Test func offAtTheStartAndTheTilesAreAsEver() {
        let e = Expedition(), x = e.x
        #expect(!x.on && x.node == nil); e.m.settingsTab = "general"; e.m.open(.small(.battery)); #expect(e.m.settingsTab == "battery" && e.m.inside.asked == nil)
        x.open(.cpuUse); x.picked(.gpu); #expect(x.node == nil, "nothing opens while it is off")
        x.unfolded = true; #expect(!x.on, "unfolding the row unlocks nothing")
        e.m.exploreHardware(); #expect(x.on && e.m.settingsTab == "hardware" && x.node == nil)
        for (r, n) in [(PanelReading.small(.chipPower), ExpertNode.package), (.small(.macPower), .system), (.meter(.cpu), .cpu), (.small(.fans), .fans)] { e.m.open(r); #expect(x.node == n && e.m.settingsTab == "hardware", "\(r)") }
        e.m.settingsTab = "limits"; e.m.open(.meter(.gpu)); #expect(e.m.settingsTab == "hardware" && e.m.inside.asked?.reading == .gpuUse, "from the panel through the same door")
        e.m.settingsVisible = true; x.open(.gpuTarget); x.hover(.battery, true); x.draft = 50
        e.m.settingsVisible = false; #expect(x.on && x.node == .gpuTarget && x.draft == nil && x.preview == nil, "covered by another window: only what was half chosen is gone")
        x.leave(); #expect(!x.on && x.node == nil); e.m.open(.small(.battery)); #expect(e.m.settingsTab == "battery")
        #expect(e.helper.sent.isEmpty)
    }
    /// The assistant and Expert Mode refuse a control for the same reason, in the same words.
    @Test func theAssistantIsHeldBackLikeExpertMode() async {
        let e = Expedition(), h = AssistantHands(app: e.m); e.m.helperReachable = false
        for (c, a) in [(ExpertControl.gpuLevel, AssistantAction.gpuLevel(50)), (.gpuMemory, .gpuMemory(gigabytes: 30)), (.fans, .fans(rpm: 3000))] {
            let p = await h.propose([a]); #expect(p.steps.isEmpty && !p.refused.isEmpty && e.x.block(c, handingBack: false) != nil, "\(c): \(p.refused)")
        }
        #expect(e.helper.sent.isEmpty)
    }
    @Test func theWayBackAndThePin() {
        let e = Expedition(), x = e.x; x.enter()
        x.open(.chipPower); x.open(.cpuPower as ExpertNode); #expect(x.reading == .chipPower, "still on the way it came"); x.hover(.battery, true); #expect(x.node == .cpuPower && x.preview == .battery, "looking does not open")
        x.hover(.gpuUse, false); #expect(x.preview == .battery); x.hover(.battery, false); #expect(x.preview == nil)
        x.open(.inputPower); #expect(x.reading == nil); x.open(.adapter); x.goBack(); x.goBack(); #expect(x.node == .cpuPower && x.reading == .chipPower); x.goBack(); #expect(x.node == .package); x.goBack(); #expect(x.node == nil && !x.canGoBack)
        x.open(.macPower); x.picked(.power); #expect(x.node == .system && x.reading == .macPower, "the picture follows and does not lead back"); x.picked(.fan(1)); #expect(x.node == .fans); x.picked(nil); #expect(x.node == nil)
        x.open(.kernel); x.picked(nil); #expect(x.node == .kernel, "it has no place in the picture")
    }
    @Test func lookingAndCancellingSendNothing() async {
        let e = Expedition(), x = e.x; await e.limiting(); let n = e.helper.sent.count; x.enter()
        x.open(.gpuTarget); x.draft = 50; await e.wait(0.5); #expect(e.helper.sent.count == n && e.m.config.gpuLevel == 100, "a slider only chooses")
        x.apply(); x.propose(.gpuLevel, 50); if case .warn = x.step {} else { Issue.record("\(x.step)") }
        x.apply(); #expect(e.m.config.gpuLevel == 100, "not past the warning"); x.cancel(); #expect(x.step == .look && !x.warned && x.draft == nil)
        x.propose(.gpuLevel, 50); x.savedMyWork(); if case .review(let c) = x.step { #expect(c == ExpertChange(control: .gpuLevel, before: nil, after: 50)) } else { Issue.record("\(x.step)") }
        x.open(.cpu); #expect(x.step == .look, "going elsewhere takes it back"); x.apply()
        x.open(.gpuTarget); x.propose(.gpuLevel, 50); if case .review = x.step {} else { Issue.record("asked once in a visit: \(x.step)") }; x.gone(); x.apply()
        x.propose(.gpuLevel, 50); x.leave(); x.apply(); await e.wait(0.6)
        #expect(e.helper.sent.count == n && e.m.config.gpuLevel == 100 && !x.warned)
    }
    @Test func applyGoesOutOnceIsReadBackAndGoesBack() async {
        let e = Expedition(), x = e.x; await e.limiting(); x.enter(); x.open(.gpuTarget)
        func set(_ c: ExpertControl, _ v: Int?) async { x.propose(c, v); x.savedMyWork(); x.apply(); x.apply(); #expect(x.busy, "\(c) \(x.step)"); await e.finish() }
        var n = e.helper.sent.count; await set(.gpuLevel, 47); #expect(x.step == .done(.init(control: .gpuLevel, before: nil, after: 50)) && e.helper.config.gpuLevel == 50 && e.helper.config.cpuLevel == 70 && e.helper.sent.count == n + 1)
        await set(.gpuLevel, nil); #expect(e.helper.config.gpuLevel == 100 && x.step == .done(.init(control: .gpuLevel, before: 50, after: nil)))
        n = e.helper.sent.count; await set(.fans, 90_000); #expect(e.helper.config.fanRPM == 5750 || e.helper.config.fanRPM == 5777, "never beyond the fan: \(String(describing: e.helper.config.fanRPM))"); if case .done = x.step {} else { Issue.record("\(x.step)") }
        await set(.fans, nil); #expect(e.helper.config.fanRPM == nil); await set(.gpuMemory, 40_000); #expect(e.helper.config.gpuMemoryMB == 39_936 || e.helper.config.gpuMemoryMB == 40_960, "\(String(describing: e.helper.config.gpuMemoryMB)) \(x.step)")
        await set(.gpuMemory, nil); #expect(e.helper.config.gpuMemoryMB == nil); await set(.cpuLevel, 40); #expect(e.helper.config.cpuLevel == 40)
    }
    @Test func aRefusalALostTargetAndAFailedReadback() async {
        let e = Expedition(allowed: []), x = e.x; await e.limiting(); x.enter(); x.open(.gpuTarget); let n = e.helper.sent.count
        x.propose(.gpuLevel, 50); x.savedMyWork(); guard case .review(let c) = x.step else { Issue.record("\(x.step)"); return }
        #expect(x.mustAsk(c)); x.apply(); x.ask(c); #expect(e.m.consentAsked == [.gpuPower]); e.m.answerConsent(.gpuPower, allow: false); x.apply(); await e.wait(0.5); #expect(e.helper.sent.count == n && x.mustAsk(c))
        x.ask(c); e.m.answerConsent(.gpuPower, allow: true); await e.wait(0.5); #expect(e.helper.sent.count == n && e.m.config.gpuLevel == 100, "allowing is not applying")
        // Changed elsewhere while the review stands open.
        e.m.setGPU(80); await e.wait(0.5); let k = e.helper.sent.count; x.apply(); if case .failed(let w) = x.step { #expect(w.contains("somewhere else")) } else { Issue.record("\(x.step)") }; #expect(e.helper.sent.count == k)
        // The helper went away.
        x.propose(.gpuLevel, 50); e.m.helperReachable = false; x.apply(); if case .failed = x.step {} else { Issue.record("\(x.step)") }; e.m.helperReachable = true; await e.wait(0.5); #expect(e.helper.sent.count == k)
        // It takes the request, and nothing is there when it is read back.
        e.helper.takes = false; x.propose(.gpuLevel, 50); x.apply(); await e.finish(); if case .failed(let w) = x.step { #expect(w.contains("did not confirm")) } else { Issue.record("\(x.step)") }
        // What cannot be given back yet is said, with the usual way to try again.
        #expect(!x.owed); e.helper.pending = true; e.m.helperStatus = e.helper.status; #expect(x.owed)
    }
    @Test func whatIsInTheWayIsNamedAndNothingElseIsSwitched() async {
        let e = Expedition(), x = e.x; x.enter(); x.open(.gpuTarget); await e.wait(0.2); let n = e.helper.sent.count
        for c in [ExpertControl.gpuLevel, .cpuLevel] { #expect(x.block(c)?.page == "limits"); x.propose(c, 50); if case .failed = x.step {} else { Issue.record("\(x.step)") } }
        e.m.config.enabled = true; e.m.optimizeOn = true; #expect(x.block(.gpuLevel)?.page == "optimize"); e.m.optimizeOn = false
        e.m.config.linked = true; #expect(x.block(.cpuLevel)?.why.contains("linked") == true); e.m.config.linked = false; #expect(x.block(.gpuLevel) == nil)
        e.m.helperStatus?.undocumentedHeld = true; #expect(x.block(.fans)?.page == "check" && x.block(.fans, handingBack: true) == nil); e.m.helperStatus?.undocumentedHeld = nil
        e.m.fans = []; #expect(x.block(.fans)?.why.contains("no fan range") == true && x.range(.fans) == nil)
        e.m.helperStatus?.gpuMemoryRange = nil; #expect(x.block(.gpuMemory) != nil); #expect(e.helper.sent.count == n)
    }

    // MARK: on screen

    private func page(_ e: Expedition, dark: Bool = true) -> some View {
        HardwarePageBody(link: e.m.inside, replay: e.m.replay) { EmptyView() }.environmentObject(e.m).appAccessibility(.standard).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light)
    }
    @Test func theInspectorAndTheRowSpeak() async {
        let e = Expedition(), x = e.x; e.m.hardware = Made.seen().devices; e.m.battery = Made.seen().battery; e.m.battery.takenAt = Date()
        func said<V: View>(_ v: V, _ h: CGFloat = 1700) -> String { spoken(v, width: 760, height: h).map { "\($0.label) \($0.value) \($0.said)" }.joined(separator: "\n") }
        let row = said(ExpertRow(expert: x).environmentObject(e.m), 300); #expect(row.contains("Expert Mode") && !row.contains("Leave"))
        #expect(!said(page(e)).contains("Expert inspector"))
        x.enter(); x.open(.cpuUse); x.open(.inputPower)
        let s = said(page(e))
        for w in ["Expert inspector", "Leave Expert Mode", "Input power", "CPU clusters", "Voltage of the supply rail", "Adapter", "Power management", "Voltage tables and supply rails", "Everything on the map"] { #expect(s.contains(w), "\(w)") }
        #expect(s.contains("\nClose "), "the picture opened the same part")
        x.open(.gpuTarget); let g = said(page(e)); #expect(g.contains("GPU level") && g.contains("Limits are switched off") && !g.contains("Apply\n"))
        #expect(e.helper.sent.isEmpty)
    }
    @Test(.enabled(if: folder != nil)) func pictures() async {
        let e = Expedition(), x = e.x; e.m.hardware = Made.seen().devices; e.m.battery = Made.seen().battery; e.m.battery.takenAt = Date()
        for i in 0..<90 { e.m.cpuHistory.push(0.3 + 0.1 * sin(Double(i) / 6)) }
        await e.limiting(); x.enter(); x.open(.cpuUse); x.hover(.battery, true)
        picture(page(e).frame(height: 1500), "expert-cpu", width: 860, dark: true, pointer: .away)
        x.hover(.battery, false); x.open(.inputPower); picture(page(e).frame(height: 1500), "expert-input", width: 860, dark: true, pointer: .away)
        x.open(.gpuTarget); x.propose(.gpuLevel, 50); x.savedMyWork(); picture(page(e, dark: false).frame(height: 1500), "expert-review", width: 860, dark: false, pointer: .away)
        x.unfolded = true; picture(ExpertRow(expert: x).environmentObject(e.m).appAccessibility(.standard).padding(14), "expert-row", width: 360, dark: true, pointer: .away)
    }
} }
