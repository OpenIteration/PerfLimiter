// The steps between Now, Hardware and Replay in the app's own Settings window, pressed the way VoiceOver presses them.
// Like the WholeApp suite: read-only, with a home folder of its own, in a window that is never put on screen.
import Testing
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private let isolated = HelperClient.pictures && HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil

/// Counts what the app wants to have set.
private final class CountingHelper: HelperClient {
    var asked = 0
    override func apply(_ c: LimitConfig, _ done: @escaping (HelperStatus?) -> Void) { asked += 1; done(nil) }
    override func applyAndWait(_ c: LimitConfig) { asked += 1 }
}

@MainActor private final class InsideBench {
    let helper = CountingHelper(), model: AppModel, window: NSWindow, host: NSHostingView<AnyView>
    init(size: NSSize = NSSize(width: 960, height: 900), dark: Bool = true, text: TextSize = .standard) {
        _ = NSApplication.shared
        for a in ["AXEnhancedUserInterface", "AXManualAccessibility"] { NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: a)) }
        model = AppModel(helper: helper); model.stopMonitoring()
        model.helperInstalled = true; model.helperReachable = true; model.helperOutdated = false; model.helperStatus = HelperStatus()
        model.textSize = text; model.settingsTab = "monitor"
        var t = TelemetrySample()
        t.cpuUsage = 0.21; t.gpuUsage = 0.71; t.totalCores = 16; t.onlineCores = 16; t.cpuPowerW = 7.8; t.gpuPowerW = 28; t.socPowerW = 36; t.systemPowerW = 52
        t.gpuMHz = 1300; t.pClusterMHz = 2900; t.eClusterMHz = 1700; t.socTempC = 71; t.memUsedGB = 24; t.memTotalGB = 48; t.fanRPM = [2300, 2500]; t.batteryPercent = 0.8; t.onAC = true
        model.sample = t
        for x in 0..<90 { let v = 0.2 + 0.08 * sin(Double(x) * 0.35); model.cpuHistory.push(v); model.gpuHistory.push(v + 0.45); model.memHistory.push(0.5); model.aneHistory.push(0.05) }
        var b = BatteryReading.notYet; b.takenAt = Date(); b.facts.hasBattery = true; b.facts.chargePercent = 80; b.onAC = true; model.battery = b
        let now = Date()
        for i in 0..<900 { model.history.add(HistorySample(time: now.addingTimeInterval(Double(i) - 900), values: [.gpuPower: i < 600 ? 31 : 12, .gpuUsage: i < 600 ? 97 : 40, .cpuUsage: 20, .systemPower: 60, .temperature: 66, .fanSpeed: 3100])) }
        host = NSHostingView(rootView: AnyView(SettingsView().environmentObject(model).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light)))
        host.frame = NSRect(origin: .zero, size: size)
        window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); window.contentView = host
    }
    func turn(_ s: Double = 0.5) async { for _ in 0..<4 { host.layoutSubtreeIfNeeded(); try? await Task.sleep(nanoseconds: UInt64(s / 4 * 1e9)) }; _ = host.accessibilityChildren() }
    /// At least the given time, and on a slow Mac as long as it takes, up to half a minute. What is asked for is still checked afterwards.
    func turn(_ s: Double, until ready: () -> Bool) async {
        // Counted in looks, not in seconds: on a build machine one drawing of the 3D page alone can take longer than any limit in seconds.
        let start = Date(); await turn(s); var looks = 1, longest = Date().timeIntervalSince(start)
        while !ready(), looks < 60 { let t = Date(); await turn(0.3); looks += 1; longest = max(longest, Date().timeIntervalSince(t)) }
        print(String(format: "WAITED %.1f s in %d looks, the longest %.1f s", Date().timeIntervalSince(start), looks, longest))
    }
    /// Everything VoiceOver finds.
    var elements: [NSObject] {
        var out: [NSObject] = []
        func walk(_ x: Any, _ depth: Int) {
            guard depth < 40, let e = x as? NSObject else { return }
            out.append(e)
            let c = NSSelectorFromString("accessibilityChildren")
            if e.responds(to: c), let list = e.perform(c)?.takeUnretainedValue() as? [Any] { for x in list { walk(x, depth + 1) } }
        }
        walk(host, 0); return out
    }
    static func text(_ e: NSObject, _ name: String) -> String { let s = NSSelectorFromString(name); return e.responds(to: s) ? (e.perform(s)?.takeUnretainedValue()).map { "\($0)" } ?? "" : "" }
    var buttons: [String] { elements.filter { Self.text($0, "accessibilityRole") == "AXButton" }.map { Self.text($0, "accessibilityLabel") } }
    @discardableResult func press(_ label: String) -> Bool {
        guard let e = elements.first(where: { Self.text($0, "accessibilityRole") == "AXButton" && Self.text($0, "accessibilityLabel") == label }) else { return false }
        let s = NSSelectorFromString("accessibilityPerformPress")
        typealias Call = @convention(c) (NSObject, Selector) -> Bool
        return e.responds(to: s) && unsafeBitCast(e.method(for: s), to: Call.self)(e, s)
    }
    /// Where a plate is really drawn, in the window: two copper lines above each other, as long as a plate is wide. Looks
    /// only between the two places, which is quicker than the travel.
    func plate(among places: [CGRect]) -> CGRect? {
        let size = places[0].size, area = host.convert(places.dropFirst().reduce(places[0]) { $0.union($1) }.insetBy(dx: -30, dy: -30), from: nil).intersection(host.bounds).integral
        host.layoutSubtreeIfNeeded()
        // Always two dots to a point: a plate may stand on half a point, and on a screen of scale 1 its lines are then too pale to find.
        guard let rep = paper(area.size, scale: 2) else { return nil }
        host.cacheDisplay(in: area, to: rep)
        guard let d = rep.bitmapData, rep.bitsPerSample == 8, !rep.bitmapFormat.contains(.alphaFirst) else { Issue.record("another kind of picture"); return nil }
        let k = Double(rep.pixelsWide) / area.width, long = Int((size.width - 14) * k), tall = Int(size.height * k), n = rep.samplesPerPixel
        func copper(_ x: Int, _ y: Int) -> Bool { let p = d + y * rep.bytesPerRow + x * n; return Int(p[0]) > Int(p[1]) + 30 && Int(p[1]) > Int(p[2]) + 10 }
        func line(_ y: Int) -> Int? {
            var run = 0
            for x in 0..<rep.pixelsWide { run = copper(x, y) ? run + 1 : 0; if run >= long { return x - run + 1 } }
            return nil
        }
        for y in 0..<max(0, rep.pixelsHigh - tall) {
            guard let x = line(y), (tall - 3...tall + 1).contains(where: { y + $0 < rep.pixelsHigh && line(y + $0) != nil }) else { continue }
            return host.convert(CGRect(x: area.minX + Double(x) / k - 7, y: area.minY + Double(y) / k, width: size.width, height: size.height), to: nil)
        }
        return nil
    }
    func shoot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PERFLIMITER_RENDER_DIR"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }
}

/// GitHub's virtual Macs have no GPU of Apple's in their list of devices, and a part that is not there cannot be opened. There the CPU takes its place.
@MainActor private func part(_ m: AppModel) -> (name: String, reading: String) {
    HardwareFacts.items(m.hardwareSeen).contains { $0.part == .gpu } ? ("GPU", "71 %") : ("CPU", "21 %")
}

extension WholeApp { @MainActor @Suite(.serialized, .enabled(if: isolated)) struct WholeAppInside {
    @Test func fromAGraphToThePartAndBackToTheSameGraph() async {
        let b = InsideBench(), m = b.model
        await b.turn(); b.shoot("app-now")
        let first = b.window.firstResponder
        let (name, reading) = part(m)
        let went = b.press("\(name): show inside this Mac"); #expect(went, "\(b.buttons)")
        if FeelState.shared.wanted, !FeelState.shared.saving, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { #expect(m.inside.flight?.value == reading) }
        await b.turn(1.2) { m.settingsTab == "hardware" && m.inside.flight == nil && b.buttons.contains("In Replay") }; b.shoot("app-inside")
        #expect(m.settingsTab == "hardware" && m.inside.asked == nil && m.inside.flight == nil && !m.inside.past, "page \(m.settingsTab), asked \(String(describing: m.inside.asked)), flight \(String(describing: m.inside.flight)), past \(m.inside.past)")
        #expect(b.buttons.contains("Back to Now") && b.buttons.contains("In Replay"), "\(b.buttons)")
        #expect(b.press("Back to Now"))
        await b.turn(1.5) { m.settingsTab == "monitor" && m.inside.back == nil && m.inside.flight == nil && b.window.firstResponder !== b.window && b.window.firstResponder !== first }
        #expect(m.settingsTab == "monitor" && m.inside.back == nil && m.inside.flight == nil)
        #expect(b.window.firstResponder !== first && b.window.firstResponder !== b.window, "the graph's button has the keyboard: \(String(describing: b.window.firstResponder))")
        #expect(b.helper.asked == 0)
    }
    /// The panel is another window: from there "Close" stays in Settings.
    @Test func fromThePanelCloseStaysOnThePage() async {
        let b = InsideBench(), m = b.model
        await b.turn()
        m.inside.ask(.memory, from: .panel); m.settingsTab = "hardware"
        await b.turn(1) { b.buttons.contains("Close") }
        #expect(b.buttons.contains("Close") && !b.buttons.contains("Back to Now"))
        #expect(b.press("Close")); await b.turn(0.5) { !b.buttons.contains("Close") }
        #expect(m.settingsTab == "hardware" && m.inside.back == nil && !b.buttons.contains("Close"))
    }
    @Test func aMomentOfReplayInsideTheMacChangesNothingAndLeadsToNoSetting() async throws {
        let b = InsideBench(), m = b.model, before = m.config, own = OwnSettings.values(m)
        m.settingsTab = "replay"; await b.turn()
        #expect(m.replay.isLive); m.showMomentInside(); #expect(m.settingsTab == "replay" && !m.inside.past, "Live has no moment to show")
        m.replay.move(to: Date().addingTimeInterval(-600)); await b.turn(); b.shoot("app-replay")
        #expect(b.press("Show this moment inside the Mac"), "\(b.buttons)")
        await b.turn(1) { m.settingsTab == "hardware" && b.buttons.contains("Back to Live") }; b.shoot("app-past")
        #expect(m.settingsTab == "hardware" && m.inside.past && m.replay.moment[.gpuUsage] == 97)
        #expect(b.elements.contains { e in ["accessibilityLabel", "accessibilityValue"].map { InsideBench.text(e, $0) }.contains { $0.contains("REPLAY, the past") || $0.contains("Replay, the past") } })
        // Every part opened, and nothing on the page but looking.
        let looking = Set(["", "Find anything", "Back to Live", "In Replay", "Close", "Previous note", "Next note", "Turn to the left", "Turn to the right"])
        let parts = Set(HardwareFacts.items(m.hardwareSeen).map(\.name))
        #expect(parts.contains { $0.hasPrefix("CPU") } && parts.contains { $0.hasPrefix("Memory") })
        for part in ["CPU", "GPU", "Memory", "Battery"] where parts.contains(where: { $0.hasPrefix(part) }) {      // a virtual Mac has no GPU and no battery
            guard let row = b.buttons.first(where: { $0.hasPrefix(part) }) else { Issue.record("\(part) is not on the page: \(b.buttons)"); continue }
            b.press(row); await b.turn(0.3)
            #expect(m.settingsTab == "hardware")
            let others = b.buttons.filter { !looking.contains($0) && !parts.contains($0) }
            #expect(others.isEmpty, "\(part): \(others)")
        }
        #expect(m.config == before && OwnSettings.values(m) == own && b.helper.asked == 0)
        #expect(b.press("Back to Live")); await b.turn()
        #expect(!m.inside.past && m.replay.isLive && m.settingsTab == "hardware")
    }
    @Test func fromAPartToItsLaneAndTheMomentStays() async {
        let b = InsideBench(), m = b.model
        m.inside.ask(.temperature, from: .now); m.settingsTab = "hardware"; await b.turn(1)
        #expect(b.press("In Replay"), "\(b.buttons)"); await b.turn()
        #expect(m.settingsTab == "replay" && m.replay.lane == MachinePast.lane(.sensor) && m.replay.isLive)
        b.shoot("app-lane")
        m.settingsTab = "history"; await b.turn(); #expect(m.replay.lane == nil && !m.replay.shown)
        // From a moment of the past it is the same moment there.
        m.settingsTab = "replay"; await b.turn(); m.replay.move(to: Date().addingTimeInterval(-300)); let at = m.replay.instant
        m.showMomentInside(); await b.turn(); m.showLane("GPU"); await b.turn()
        #expect(m.replay.instant == at && m.replay.lane == "GPU")
    }
    /// The switch for motion gives the pages the same level as Reduce Motion (FeelGate), which a test cannot turn on.
    @Test func withoutMotionThePartIsThereAtOnce() async {
        let b = InsideBench(), m = b.model
        FeelState.shared.wanted = false; defer { FeelState.shared.wanted = true }
        await b.turn()
        let went = b.press("CPU: show inside this Mac"); #expect(went, "\(b.buttons)")
        #expect(m.inside.flight == nil && m.settingsTab == "hardware")
        await b.turn(); #expect(b.buttons.contains("Back to Now"))
    }
    /// The plate itself, found in the drawn window: over the graph when the page has already changed, in between, and beside
    /// the part; and the same way back.
    @Test func theReadingIsSeenOnItsWayInBothDirections() async throws {
        let b = InsideBench(), m = b.model
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, FeelState.shared.wanted, !FeelState.shared.saving else { return }
        await b.turn()
        func near(_ a: CGRect?, _ c: CGRect) -> Bool { a.map { abs($0.minX - c.minX) < 3 && abs($0.minY - c.minY) < 3 } ?? false }
        /// Presses, and gives where it left, where it landed, and whether it was seen between the two.
        func travel(_ button: String, to page: String) async throws -> (from: CGRect, to: CGRect, between: Bool) {
            #expect(b.press(button), "\(b.buttons)")
            let from = try #require(m.inside.flight).from
            #expect(m.settingsTab == page)
            let first = b.plate(among: [from])
            if m.inside.flight?.to == nil { #expect(near(first, from), "it is not where it left: \(String(describing: first)), not \(from)") }
            var to: CGRect?, between = false, seen: [CGRect] = []
            let start = Date()
            while let f = m.inside.flight, Date().timeIntervalSince(start) < 6 {
                if let t = f.to {
                    to = t
                    if let p = b.plate(among: [from, t]) { seen.append(p); if !near(p, from), !near(p, t), CGRect(x: min(from.minX, t.minX), y: min(from.minY, t.minY), width: abs(from.minX - t.minX), height: abs(from.minY - t.minY)).insetBy(dx: -3, dy: -3).contains(p.origin) { between = true } }
                }
                try? await Task.sleep(nanoseconds: 8_000_000)
            }
            let end = try #require(to, "nobody said where to land")
            print("TRAVEL to \(page): \(Int(from.minX)),\(Int(from.minY)) to \(Int(end.minX)),\(Int(end.minY)), seen at \(seen.map { "\(Int($0.minX)),\(Int($0.minY))" })")
            return (from, end, between)
        }
        var there = false, back = false, landed: CGRect?
        // At least twice: the page scrolls its graph to the middle on the way back, so where the reading leaves the second time says where it had to land.
        for round in 0..<8 where !there || !back || round < 2 {                        // on a busy Mac a whole travel can pass between two pictures
            let a = try await travel("\(part(m).name): show inside this Mac", to: "hardware")
            if let landed { #expect(near(a.from, landed), "it landed at \(landed), and its graph is at \(a.from)") }
            #expect(near(b.plate(among: [a.to]), a.to), "at once, without a gap")
            await b.turn(0.4)
            #expect(near(b.plate(among: [a.to]), a.to), "the plate beside the part stands where the travelling one landed: \(String(describing: b.plate(among: [a.to])))")
            await b.turn(0.4)
            let c = try await travel("Back to Now", to: "monitor")
            #expect(near(c.from, a.to) && abs(c.to.minX - a.from.minX) < 3 && c.to.size == a.from.size); landed = c.to
            await b.turn(0.8); #expect(b.plate(among: [c.to]) == nil)
            there = there || a.between; back = back || c.between
        }
        #expect(there && back, "never seen on the way: there \(there), back \(back)")
    }
    @Test func anotherPageEndsTheTravelAndTheTableHasNone() async {
        let b = InsideBench(), m = b.model, r = CGRect(x: 300, y: 300, width: 84, height: 42), old = UserDefaults.standard.object(forKey: ExplorerDesk.key)
        defer { UserDefaults.standard.set(old, forKey: ExplorerDesk.key) }
        await b.turn()
        m.inside.leave("GPU", "71 %", from: r, to: "hardware"); m.settingsTab = "hardware"; #expect(m.inside.flight != nil)
        m.settingsTab = "general"; #expect(m.inside.flight == nil)
        m.inside.leave("GPU", "71 %", from: r, to: "hardware"); m.showLane("GPU"); #expect(m.inside.flight == nil && m.settingsTab == "replay")
        m.settingsTab = "monitor"; await b.turn()
        UserDefaults.standard.set(true, forKey: ExplorerDesk.key)
        #expect(b.press("\(part(m).name): show inside this Mac")); #expect(m.inside.flight == nil && m.settingsTab == "hardware")
        await b.turn(); #expect(b.press("Back to Now"), "\(b.buttons)"); #expect(m.inside.flight == nil && m.settingsTab == "monitor")
    }
    /// Whoever comes to Hardware later, or searches for something there, finds the Mac as it is, with its rows.
    @Test func thePastEndsWhenThePageIsLeftOrSearchedFor() async throws {
        let b = InsideBench(), m = b.model
        func past() async { m.settingsTab = "replay"; if m.replay.isLive { m.replay.move(to: Date().addingTimeInterval(-600)) }; m.showMomentInside(); await b.turn() }
        await past(); #expect(m.inside.past && !b.buttons.contains("Look again"))
        m.settingsTab = "replay"; await b.turn(); m.settingsTab = "hardware"; await b.turn(); #expect(m.inside.past, "Replay and the picture belong together")
        m.settingsTab = "monitor"; #expect(!m.inside.past && !m.replay.isLive)
        m.settingsTab = "hardware"; await b.turn(); #expect(b.buttons.contains("Look again") || b.buttons.contains("Fan settings…"), "\(b.buttons)")
        await past()
        let item = try #require(m.paletteItems.first { $0.id == "page.hardware" })
        m.run(item); await b.turn(); #expect(!m.inside.past && !m.replay.isLive && m.settingsTab == "hardware")
        #expect(b.buttons.contains("Look again") || b.buttons.contains("Fan settings…"), "\(b.buttons)")
    }
    @Test func thePagesInLightAndWithTheLargestText() async {
        for (dark, text) in [(false, TextSize.standard), (true, .largest)] {
            let b = InsideBench(size: NSSize(width: dark ? 1250 : 960, height: dark ? 1100 : 900), dark: dark, text: text), m = b.model, t = dark ? "largest" : "light"
            await b.turn(); b.shoot("app-now-\(t)")
            m.settingsTab = "replay"; await b.turn(); m.replay.move(to: Date().addingTimeInterval(-600)); m.replay.look(at: "GPU"); await b.turn(); b.shoot("app-replay-\(t)")
            m.textSize = .standard
        }
    }
} }
