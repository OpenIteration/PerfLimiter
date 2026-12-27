// One instant in every picture: Replay's moment inside the Mac, the step from a reading to its part and back, and the
// way from a part to its lane. Made-up readings, in windows that are never put on screen.
import Testing
import SwiftUI
import AppKit
import SceneKit
import PerfLimiterShared
@testable import PerfLimiter
@testable import PerfLimiterCore

private let end = ReplayExample.end
@MainActor private func wait(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
@MainActor private func find<V: NSView>(_ v: NSView, _ t: V.Type) -> V? { if let c = v as? V { return c }; for x in v.subviews { if let c = find(x, t) { return c } }; return nil }

@MainActor @Suite struct InsideLinkTests {
    @Test func thePastEndsWithBackToLiveFromWhicheverPage() {
        let d = ReplayExample.desk(), link = InsideLink(d)
        #expect(!link.past)
        d.move(to: end.addingTimeInterval(-300)); #expect(!link.past)               // only when it was asked for
        link.showPast(); #expect(link.past)
        d.step(-1); #expect(link.past)
        d.backToLive(); #expect(!link.past)
        d.move(to: end.addingTimeInterval(-300)); #expect(!link.past)               // and not again by itself
    }
    @Test func aReadingOfNowIsNeverShownInThePast() {
        let d = ReplayExample.desk(), link = InsideLink(d)
        d.move(to: end.addingTimeInterval(-300)); link.showPast()
        link.ask(.gpuUse, from: .panel)
        #expect(!link.past && !d.isLive && link.asked?.reading == .gpuUse)           // Replay keeps its place
        #expect(link.take()?.origin == .panel && link.asked == nil && link.take() == nil)
    }
    @Test func aReadingOnItsWayIsGoneInTheEndAndWhenAnythingElseIsDone() async {
        let link = InsideLink(ReplayExample.desk()), r = CGRect(x: 0, y: 0, width: 90, height: 42)
        link.leave("GPU", "71 %", from: r, to: "hardware"); link.stop(); #expect(link.flight == nil)
        link.land(at: r); #expect(link.flight == nil)                                // it does not come back
        link.leave("GPU", "71 %", from: r, to: "hardware"); for _ in 0..<300 where link.flight != nil { try? await Task.sleep(nanoseconds: 100_000_000) }; #expect(link.flight == nil, "nobody said where to")
        link.leave("GPU", "71 %", from: r, to: "hardware"); link.leave("Memory", "3 GB", from: r, to: "hardware"); try? await Task.sleep(nanoseconds: 200_000_000); #expect(link.flight?.title == "Memory")
    }
    /// The plate starts exactly over the place it left, wherever that is in the window, and lands exactly on the other.
    @Test func thePlateIsDrawnWhereItLeftAndWhereItLands() async throws {
        struct Two: View {
            let link: InsideLink, a: Place, b: Place
            var body: some View {
                ZStack(alignment: .topLeading) {
                    Color.white
                    PlaceProbe(place: a).frame(width: 100, height: 40).offset(x: 20, y: 30)
                    PlaceProbe(place: b).frame(width: 100, height: 40).offset(x: 240, y: 200)
                }.overlay { ReadingFlight(link: link) }.environment(\.colorScheme, .light)
            }
        }
        let link = InsideLink(ReplayExample.desk()), a = Place(), b = Place(), host = NSHostingView(rootView: Two(link: link, a: a, b: b))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let w = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; host.layoutSubtreeIfNeeded(); wait(0.1)
        /// How dark the darkest point of a stretch across the middle of the place is.
        func ink(_ x: ClosedRange<Int>, _ y: Int) throws -> CGFloat {
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds)); host.cacheDisplay(in: host.bounds, to: rep)
            let k = Double(rep.pixelsWide) / 400
            return x.map { rep.colorAt(x: Int(Double($0) * k), y: Int(Double(y) * k))?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 1 }.min() ?? 1
        }
        #expect(try ink(22...118, 58) > 0.98 && ink(242...338, 228) > 0.98)
        link.leave("GPU", "71 %", from: try #require(a.rect), to: "hardware"); wait(0.05)
        #expect(try ink(22...118, 58) < 0.5 && ink(242...338, 228) > 0.98)
        link.land(at: try #require(b.rect))
        try await comes(host, "the plate is still where it left") { try ink(22...118, 58) > 0.98 }
    }
    /// Pages come and go in either order.
    @Test func theReadingsStayWhileOneOfTheTwoPagesIsThere() {
        let d = ReplayExample.desk()
        d.move(to: end.addingTimeInterval(-300)); d.show(.picture); d.rest(.page)
        #expect(!d.timeline.isEmpty && d.change == nil && d.moment[.gpuPower] != nil)
        d.move(to: end.addingTimeInterval(-200)); #expect(d.change == nil)           // the comparison is worked out for its own page only
        d.show(.page); d.rest(.picture); #expect(!d.timeline.isEmpty && d.change != nil)
        d.rest(.page); #expect(d.timeline.isEmpty && !d.isLive)
    }
    @Test func everyLaneAPartNamesExists() {
        let titles = Set(ReplayLane.all.map(\.title))
        for p in [MachinePart.cpu, .gpu, .memory, .sensor, .fan(0), .battery, .power] { #expect(MachinePast.lane(p).map(titles.contains) == true, "\(p)") }
    }
}

@MainActor @Suite struct PastPartsTests {
    private func moment(_ ago: Double) -> ReplayMoment { let d = ReplayExample.desk(); d.move(to: end.addingTimeInterval(-ago)); return d.moment }

    @Test func noPartOfThePastHasAWayToASettingOrAReadingOfNow() {
        for s in [Made.seen(), Made.seen(laptop: false, fans: 1), Made.seen(fans: 0)] {
            let live = HardwareFacts.items(s), past = HardwareFacts.past(live, at: moment(120), fans: s.fans.count)
            #expect(past.map(\.id) == live.map(\.id))
            for (a, b) in zip(live, past) {
                #expect(b.way == nil && b.graph == nil && b.updated == nil && b.source.contains("history") && b.note != nil)
                #expect(b.facts.allSatisfy { $0.quality == nil && !a.facts.contains($0) }, "\(b.id) repeats a reading of now")
            }
        }
    }
    @Test func theFiguresAreReplaysOwn() {
        let m = moment(120), s = Made.seen(), past = HardwareFacts.past(HardwareFacts.items(s), at: m, fans: 2)
        func at(_ id: String) -> ExplorerItem { past.first { $0.id == id }! }
        #expect(at("gpu-1").now == ReplayWords.value(m.readings[.gpuUsage]!, .gpuUsage) && at("power").now == ReplayWords.value(m.readings[.systemPower]!, .systemPower))
        #expect(at("fan-0").now.hasPrefix("fastest of 2: ") && at("ane").now == MachinePast.nothing && at("display-1").now == MachinePast.nothing)
        let gap = HardwareFacts.past(HardwareFacts.items(s), at: moment(700), fans: 2)
        #expect(gap.first { $0.id == "gpu-1" }!.now == "Not read then" && gap.first { $0.id == "fan-1" }!.now == "Not read then")
    }
    @Test func aPowerSupplyOnTheDeskIsNotTheWholeMac() {
        var s = Made.seen(laptop: false, fans: 1)
        s.devices.append(HardwareItem(id: "power-1", symbol: "powerplug", name: "Desk UPS", detail: "UPS", control: .readOnly("")))
        #expect(HardwareFacts.past(HardwareFacts.items(s), at: moment(120), fans: 1).first { $0.id == "power-1" }!.now == MachinePast.nothing)
        #expect(HardwareFacts.item(for: .macPower, in: HardwareFacts.items(s), s)?.id == "power")
    }
    @Test func aReadingFindsItsPart() {
        let s = Made.seen(), items = HardwareFacts.items(s)
        let ids = MachineReading.allCases.map { HardwareFacts.item(for: $0, in: items, s)?.id }
        #expect(ids == ["cpu", "cpu", "gpu-1", "gpu-1", "ane", "mem", "sensor", "power", "power", "fan-1", "power-1"])        // the right fan is the faster one
        for r in MachineReading.allCases { if let l = HardwareFacts.lead(r) { #expect(HardwareFacts.item(for: r, in: items, s)!.facts.contains { $0.name == l }, "\(r)") } }
        #expect(HardwareFacts.item(for: .chipPower, in: items, s)!.figure(HardwareFacts.lead(.chipPower)).hasPrefix("55"))
        let none = Made.seen(fans: 0); #expect(HardwareFacts.item(for: .fans, in: HardwareFacts.items(none), none)?.id == "fan-none")
        #expect(HardwareFacts.item(for: .gpuUse, in: [], s) == nil)
    }
    @Test func theTableOfThePastSaysNothingAboutControl() {
        let i = HardwareFacts.past(HardwareFacts.items(Made.seen()), at: moment(120), fans: 2)[0]
        #expect(!ExplorerTable.words(i, past: true).contains(DeviceCapability.Question.allCases[0].title) && ExplorerTable.words(i, past: true).contains("history"))
    }
    /// The files of the past name no way to change anything.
    @Test func itsSourceNamesNoWayToAct() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["Sources/PerfLimiter/HardwarePast.swift", "Sources/PerfLimiterCore/MachineReading.swift", "Sources/PerfLimiter/InsideLink.swift"] {
            let text = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            for word in ["HelperClient", "LimitConfig", "UserDefaults", "logEvent", ".update {", "setCPU", "setGPU", "switchLimits", "Timer", "config."] { #expect(!text.contains(word), "\(name): \(word)") }
        }
    }
}

// MARK: - the picture

@MainActor @Suite(.serialized, .enabled(if: MachineView.hasMetal)) struct PastPicture {
    /// The explorer over a desk of Replay, as the Hardware page has it.
    private struct Follows: View {
        @ObservedObject var replay: ReplayDesk
        let desk: ExplorerDesk
        var body: some View {
            Form { Section { ReplayStrip(desk: replay, lane: ReplayLane.all[1]); ExplorerView(desk: desk, seen: Made.seen(), past: replay.moment) { _ in Issue.record("a way to a setting") } } }
                .formStyle(.grouped).frame(width: 740, height: 700).appAccessibility(.standard)
        }
    }
    private func shown(_ d: ReplayDesk, _ desk: ExplorerDesk) -> (NSWindow, NSView) {
        _ = NSApplication.shared
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Follows(replay: d, desk: desk)); w.contentView = host; pass(0.8, for: host)
        return (w, host)
    }
    @Test func movingTheCursorDrawsAtMostOneFrameEach() async throws {
        let d = ReplayExample.desk(), desk = ExplorerDesk(asTable: false, keep: { _ in })
        d.move(to: end.addingTimeInterval(-500)); desk.choose("gpu-1")
        let (w, host) = shown(d, desk), canvas = find(host, MachineCanvas.self)!
        await until(host) { canvas.frames.value > 0 }
        let first = try await framesAtRest(canvas), stage = canvas.stage
        #expect(first > 0 && stage != nil)
        for i in 0..<40 { d.drag(to: 0.4 + Double(i) * 0.012); wait(0.02) }
        d.letGo(); pass(0.5, for: host)
        let more = canvas.frames.value - first
        print("FRAMES for 40 moves of the cursor: \(more)")
        #expect(more <= 40 && canvas.stage === stage)
        w.contentView = NSView()
    }
    @Test func hiddenItBuildsNothingForAMovedCursor() async throws {
        let d = ReplayExample.desk(), desk = ExplorerDesk(asTable: false, keep: { _ in })
        d.move(to: end.addingTimeInterval(-500))
        let (w, host) = shown(d, desk), canvas = find(host, MachineCanvas.self)!
        canvas.isHidden = true
        let n = try await framesAtRest(canvas)
        for i in 0..<10 { d.drag(to: 0.3 + Double(i) * 0.02); wait(0.02) }
        desk.choose("cpu"); pass(0.5, for: host)
        #expect(canvas.stage == nil && canvas.scene == nil && canvas.frames.value == n)
        w.contentView = NSView()
    }
    @Test func aPartIsLeftHalfWayForAnotherOne() async {
        let desk = ExplorerDesk(asTable: false, keep: { _ in }), d = ReplayExample.desk(); d.move(to: end.addingTimeInterval(-500))
        let (w, host) = shown(d, desk), canvas = find(host, MachineCanvas.self)!
        desk.arrive("gpu-1", .init(reading: .gpuUse, origin: .panel, id: 1)); pass(0.2, for: host)
        desk.choose("cpu"); await until(host) { canvas.stage?.chosen == .cpu && (canvas.stage?.height(of: .gpu, shown: true) ?? 1) < 0.001 }
        #expect(desk.came == nil && canvas.stage?.chosen == .cpu && canvas.stage!.height(of: .gpu, shown: true)! < 0.001)
        w.contentView = NSView()
    }
}

// MARK: - what it looks like

@MainActor @Suite struct PastPictures {
    private struct Page: View {
        @ObservedObject var d: ReplayDesk; let desk: ExplorerDesk, chosen: String?
        var body: some View {
            VStack(spacing: 0) {
                ReplayBanner(desk: d, now: end)
                Form { Section {
                    ReplayStrip(desk: d, lane: ReplayLane.all[chosen == "gpu-1" ? 1 : 2])
                    ExplorerView(desk: desk, seen: Made.seen(), still: true, past: d.moment, lane: { _ in }) { _ in }
                } header: { Text("Inside this Mac") } }.formStyle(.grouped).scrollDisabled(true)
            }
        }
    }
    @Test(.enabled(if: MachineView.hasMetal), arguments: [true, false]) func thePast(dark: Bool) {
        func draw(_ ago: Double, _ chosen: String?, _ name: String, table: Bool = false, size: TextSize = .standard, width: CGFloat = 740) {
            let d = ReplayExample.desk(), desk = ExplorerDesk(asTable: table, keep: { _ in })
            d.move(to: end.addingTimeInterval(-ago)); desk.choose(chosen)
            #expect(render(Page(d: d, desk: desk, chosen: chosen).padding(-16).appAccessibility(size), width: width, name: "past-\(name)-\(dark ? "dark" : "light")", dark: dark).width == width)
        }
        draw(420, nil, "whole"); draw(120, "gpu-1", "gpu"); draw(120, "fan-0", "fan"); draw(700, "gpu-1", "gap"); draw(120, "gpu-1", "table", table: true)
        if dark { draw(120, "gpu-1", "largest", size: .largest, width: 1040) }
    }
    @Test(.enabled(if: MachineView.hasMetal)) func followedHere() {
        let desk = ExplorerDesk(asTable: false, keep: { _ in }); desk.arrive("power", .init(reading: .chipPower, origin: .now, id: 1))
        #expect(render(Form { Section { ExplorerView(desk: desk, seen: Made.seen(), still: true, lane: { _ in }) { _ in } } }.formStyle(.grouped).scrollDisabled(true).appAccessibility(.standard), width: 740, name: "inside-chip-power").height > 400)
    }
}

/// The computer alone, from every side the page shows it from, and how much geometry it takes.
@MainActor @Suite(.enabled(if: MachineView.hasMetal)) struct SceneLook {
    @Test func theComputerInItsPoses() throws {
        var most = 0
        for (form, fans) in [(MachineShape.Form.laptop, 2), (.laptop, 0), (.desktop, 1), (.desktop, 2)] {
            let shape = MachineShape(form: form, fans: fans), stage = MachineScene(MachineLayout(shape), dark: true), r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
            r.scene = stage.scene; r.pointOfView = stage.cameraNode
            _ = r.snapshot(atTime: 0, with: CGSize(width: 540, height: 400), antialiasingMode: .none)        // the merged meshes exist once they were drawn
            let n = stage.triangles
            print("TRIANGLES \(form) with \(fans) fans: \(n)"); most = max(most, n)
        }
        #expect(most <= 249_000)                  // what the first version of the picture had: 248,882
        guard let dir = ProcessInfo.processInfo.environment["PERFLIMITER_RENDER_DIR"] else { return }
        for (form, fans, part, dark) in [(MachineShape.Form.laptop, 2, MachinePart?.none, true), (.laptop, 2, nil, false), (.laptop, 2, .gpu, true), (.laptop, 2, .fan(1), true), (.laptop, 2, .battery, false), (.laptop, 2, .power, true), (.laptop, 2, .sensor, false),
                                         (.laptop, 2, .display, true), (.laptop, 0, nil, true), (.desktop, 1, nil, true), (.desktop, 2, .power, false), (.desktop, 1, .fan(0), true)] {
            let shape = MachineShape(form: form, fans: fans), l = MachineLayout(shape)
            let pose = MachinePose(camera: part.flatMap { l.place($0) }.map { MachineCamera.on($0, in: l) } ?? .overview(l, aspect: 1.35), chosen: part)
            let image = try #require(MachineView.still(shape, pose, dark: dark, size: CGSize(width: 540, height: 400)))
            let rep = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("scene-\(form)-\(fans)-\(part?.id ?? "whole")-\(dark ? "dark" : "light").png"))
        }
    }
}
