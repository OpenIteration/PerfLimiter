// The new look: its gate, its springs, that it sleeps when nothing moves, and that Off gives the cards from before.
// Every view here sits in a window that is never put on screen.
import Testing
import SwiftUI
import AppKit
import Combine
@testable import PerfLimiter

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

@MainActor private final class Stage<V: View> {
    let host: NSHostingView<V>, window: NSWindow
    init(_ view: V, dark: Bool = true, size: CGSize? = nil) {
        _ = NSApplication.shared
        host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: size ?? host.fittingSize)
        window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = host.appearance
        window.contentView = host
        wait(0.2)
    }
    func wait(_ s: Double) { pass(s, for: host) }
    var pixels: Data {
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return Data() }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.tiffRepresentation ?? Data()
    }
    var sensors: [PointerSensor.Tracker] {
        func all(_ v: NSView) -> [PointerSensor.Tracker] { (v as? PointerSensor.Tracker).map { [$0] } ?? v.subviews.flatMap(all) }
        return all(host)
    }
}

/// The card exactly as it was in 2.5.0.
private struct CardBefore<Content: View>: View {
    @ViewBuilder var content: Content
    var strong = false
    var body: some View {
        content
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.background.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(strong ? AnyShapeStyle(.primary.opacity(0.7)) : AnyShapeStyle(.separator.opacity(0.6)), lineWidth: strong ? 1 : 0.5))
    }
}
private var words: some View { VStack(alignment: .leading) { Text("CPU").bold(); Text("Same words, 42 %") }.frame(width: 200, alignment: .leading) }
@MainActor private func onWindow<V: View>(_ v: V, dark: Bool) -> some View {
    v.padding(20).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light)
}
@MainActor private func state(_ wanted: Bool = true, lowPower: Bool = false) -> FeelState { FeelState(saved: wanted, lowPower: lowPower, save: { _ in }) }
@MainActor private var macReducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

@Suite struct FeelFigures {
    private struct File: Decodable {
        struct Spring: Decodable { var duration, bounce, rest: Double }
        struct Limits: Decodable { var downMs, leaveMs, tiltDegrees, perspective, plateScale, platePressed, arriveFrom: Double; var iconPressed: [Double] }
        var springs: [String: Spring], limits: Limits
    }
    @Test func areThoseOfTheSharedFile() throws {
        let f = try JSONDecoder().decode(File.self, from: Data(contentsOf: root.appendingPathComponent("web/feel.json")))
        let here = ["press": Feel.press, "pop": Feel.pop, "glide": Feel.glide, "lean": Feel.lean, "calm": Feel.calm]
        #expect(Set(here.keys) == Set(f.springs.keys))
        for (name, s) in here { #expect(s.duration == f.springs[name]?.duration && s.bounce == f.springs[name]?.bounce, "\(name)") }
        #expect(Feel.tiltDegrees == f.limits.tiltDegrees && Feel.perspective == f.limits.perspective && Feel.plateScale == f.limits.plateScale)
        #expect(Feel.platePressed == f.limits.platePressed && Feel.arriveFrom == f.limits.arriveFrom)
        #expect([Feel.iconPressed.width, Feel.iconPressed.height].map(Double.init) == f.limits.iconPressed)
        #expect(Feel.down == .easeOut(duration: f.limits.downMs / 1000) && Feel.leave == .easeOut(duration: f.limits.leaveMs / 1000))
    }
    @Test func aPlateNeverGrowsIntoTheNextCard() {
        #expect(Feel.plateScale(width: 160) == 1.015)
        for w in [300.0, 820, 1200] { #expect((Feel.plateScale(width: w) - 1) * w / 2 <= 3.001) }
    }
    /// What makes the kit cheap is what it does not contain.
    @Test func nothingInItRunsByItself() throws {
        for file in ["Feel.swift", "FeelLook.swift", "PanelLook.swift", "OverviewLook.swift", "FanLook.swift", "ModelLook.swift"] {
            let text = try String(contentsOf: root.appendingPathComponent("Sources/PerfLimiter/" + file), encoding: .utf8)
            let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            for word in ["TimelineView", "Canvas", "repeatForever", "Timer", "CVDisplayLink", "displayLink", "SceneKit", "RealityKit", "Metal", ".blur(", "Material", "asyncAfter", "Task {", "addGlobalMonitor", "addLocalMonitor", "NSSound"] {
                #expect(!code.contains(word), "\(file): \(word)")
            }
        }
    }
}

@Suite struct FeelGateTests {
    private func level(_ wanted: Bool = true, motion: Bool = false, saving: Bool = false, shown: Bool = true, strong: Bool = false) -> FeelLevel {
        FeelGate.level(wanted: wanted, reduceMotion: motion, saving: saving, shown: shown, strongContrast: strong)
    }
    @Test func anyReasonToRestIsEnough() {
        #expect(level() == .full)
        #expect(level(false) == .still, "Off")
        #expect(level(motion: true) == .still, "Reduce Motion")
        #expect(level(saving: true) == .still, "saving power")
        #expect(level(shown: false) == .still, "hidden")
        #expect(level(strong: true) == .light, "Increase Contrast: no depth")
        for wanted in [true, false] { for motion in [true, false] { for saving in [true, false] { for shown in [true, false] {
            if !wanted || motion || saving || !shown { #expect(level(wanted, motion: motion, saving: saving, shown: shown, strong: true) == .still) }
        } } } }
    }
    @Test func theOldSurfacesStayWithOffAndWithIncreaseContrast() {
        #expect(FeelGate.look(wanted: true, strongContrast: false))
        #expect(!FeelGate.look(wanted: false, strongContrast: false) && !FeelGate.look(wanted: true, strongContrast: true))
    }
}

@MainActor @Suite struct FeelStateTests {
    @Test func isOnUntilSwitchedOffAndRemembersIt() {
        var saved: [Bool] = []
        let s = FeelState(saved: nil, lowPower: false, save: { saved.append($0) })
        #expect(s.wanted && saved.isEmpty)
        s.wanted = false; s.wanted = false
        #expect(saved == [false])
        #expect(!FeelState(saved: false, lowPower: false, save: { _ in }).wanted)
    }
    @Test func savesPowerInBothWaysAndSpeaksOnlyOfChanges() {
        let s = state()
        var told = 0
        let c = s.objectWillChange.sink { told += 1 }
        for _ in 0..<100 { s.set(readingLess: false); s.set(lowPower: false) }     // once a second, all day
        #expect(told == 0 && !s.saving)
        s.set(readingLess: true); #expect(s.saving && told == 1)
        s.set(readingLess: false); s.set(lowPower: true); #expect(s.saving && told == 3)
        c.cancel()
    }
}

@MainActor @Suite struct OffIsTheLookFromBefore {
    /// Dot for dot, in light and dark, and also for a view that no window has told anything.
    @Test(arguments: [true, false]) func theCardIsTheSamePicture(dark: Bool) {
        let before = Stage(onWindow(CardBefore { words }, dark: dark), dark: dark).pixels
        #expect(!before.isEmpty)
        #expect(Stage(onWindow(Card(depth: true) { words }, dark: dark).appAccessibility(.standard, feel: state(false)), dark: dark).pixels == before, "Off")
        #expect(Stage(onWindow(Card(depth: true) { words }, dark: dark), dark: dark).pixels == before, "no window around it")
        #expect(Stage(onWindow(Card(depth: true) { words }.environment(\.feelLook, true), dark: dark), dark: dark).pixels != before, "the comparison can tell them apart")
    }
    @Test func increaseContrastKeepsItsBorder() {
        let before = Stage(onWindow(CardBefore(content: { words }, strong: true), dark: true)).pixels
        #expect(Stage(onWindow(Card(depth: true) { words }.environment(\.strongContrast, true), dark: true)).pixels == before)
    }
    @Test func theCardTakesTheSameRoomEitherWay() {
        let sizes = [false, true].map { on in NSHostingView(rootView: Card(depth: true) { words }.environment(\.feelLook, on).environment(\.feelLevel, on ? .full : .still)).fittingSize }
        #expect(sizes[0] == sizes[1])
    }
}

/// One after the other: the steps of a leaning plate are counted for all plates together.
@MainActor @Suite(.serialized) struct DepthTests {
    private func card(_ level: FeelLevel) -> some View { Card(depth: true) { words }.environment(\.feelLook, true).environment(\.feelLevel, level) }

    @Test func onlyAnOpenGateAsksForThePointer() {
        #expect(Stage(card(.full)).sensors.count == 1)
        #expect(Stage(card(.light)).sensors.isEmpty && Stage(card(.still)).sensors.isEmpty)
        #expect(Stage(Card { words }.environment(\.feelLook, true).environment(\.feelLevel, .full)).sensors.isEmpty, "a card with controls")
    }
    /// The whole way from the reasons to the card, through the modifier every window has.
    @Test func reasonsToRestReachTheCard() {
        func sensors(_ s: FeelState, shown: Bool = true) -> Int { Stage(Card(depth: true) { words }.appAccessibility(.standard, shown: shown, feel: s)).sensors.count }
        #expect(sensors(state()) == (macReducesMotion ? 0 : 1))
        #expect(sensors(state(false)) == 0 && sensors(state(lowPower: true)) == 0 && sensors(state(), shown: false) == 0)
        let onBattery = state(); onBattery.set(readingLess: true)
        #expect(sensors(onBattery) == 0)
    }
    @Test func theGateFallsAtOnceWhileThePlateLeans() {
        let s = state()
        let stage = Stage(Card(depth: true) { words }.appAccessibility(.standard, feel: s))
        stage.sensors.first?.take(PointerPlace(x: 1, y: 1, inside: true)); stage.wait(0.05)
        s.set(lowPower: true); stage.wait(0.1)
        #expect(stage.sensors.isEmpty)
        #expect(stage.pixels == Stage(card(.still)).pixels, "nothing of the leaning plate is left")
    }
    @Test func aTremblingHandChangesNothing() {
        let size = CGSize(width: 200, height: 60)
        #expect(PointerPlace.at(CGPoint(x: 100, y: 30), in: size) == PointerPlace(x: 0, y: 0, inside: true))
        #expect(PointerPlace.at(CGPoint(x: 101, y: 30.4), in: size) == PointerPlace.at(CGPoint(x: 100, y: 30), in: size))
        #expect(PointerPlace.at(CGPoint(x: 900, y: -50), in: size) == PointerPlace(x: 1, y: -1, inside: true))
        #expect(PointerPlace.at(.zero, in: .zero) == .away)
        let t = PointerSensor.Tracker(frame: NSRect(origin: .zero, size: size))
        var told = 0
        t.onChange = { _ in told += 1 }
        for i in 0..<1000 { t.take(.at(CGPoint(x: 100 + Double(i % 3) * 0.4, y: 30), in: size)) }
        #expect(told == 1)
    }
    @Test func clicksPassAndAnotherWindowEndsTheDepth() {
        let stage = Stage(card(.full))
        guard let t = stage.sensors.first else { Issue.record("no sensor"); return }
        #expect(t.hitTest(NSPoint(x: 5, y: 5)) == nil && !t.isAccessibilityElement())
        #expect(t.trackingAreas.count == 1 && t.trackingAreas.allSatisfy { $0.options.contains(.activeInKeyWindow) && !$0.options.contains(.activeAlways) })
        t.take(PointerPlace(x: 1, y: 0, inside: true))
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: stage.window)
        #expect(t.last == .away)
    }
    /// The pointer rests on a card: the plate comes to rest, and from then on nothing is worked out for it.
    @Test func sleepsWhenThePointerRests() async throws {
        let stage = Stage(card(.full))
        guard let t = stage.sensors.first else { Issue.record("no sensor"); return }
        let middle = stage.pixels, before = PlateTilt.steps
        t.take(PointerPlace(x: 1, y: -1, inside: true))
        await comes(stage.host, "it did lean") { stage.pixels != middle }
        let leaning = try await atRest(stage.host) { stage.pixels }, settled = PlateTilt.steps
        #expect(settled > before && leaning != middle, "and it stays so")
        stage.wait(1.0)
        #expect(PlateTilt.steps == settled && stage.pixels == leaning)
        t.take(.away)
        await comes(stage.host, "it leaves") { stage.pixels != leaning }
        let last = try await atRest(stage.host) { stage.pixels }
        #expect(last == middle, "back in the middle, with nothing left over")
        let home = PlateTilt.steps
        stage.wait(1.0)
        #expect(PlateTilt.steps == home)
        print("depth: \(settled - before) steps to lean, \(home - settled) back, 0 at rest")
    }
    @Test func wordsAreNotWorkedOutAgainForThePointer() {
        final class Count { var n = 0 }
        struct Counted: View { let c: Count; var body: some View { c.n += 1; return Text("42 %") } }
        let c = Count()
        let stage = Stage(Card(depth: true) { Counted(c: c) }.environment(\.feelLook, true).environment(\.feelLevel, .full))
        let before = c.n
        for i in -20...20 { stage.sensors.first?.take(PointerPlace(x: Double(i) / 20, y: 0, inside: true)); stage.wait(0.005) }
        #expect(c.n == before)
    }
}

@MainActor @Suite struct BubbleTests {
    @Test func aPlateNeverGetsSmallerThanItsWords() {
        #expect(Feel.press.bounce > 0)          // so the way back does pass its goal
        for s in [0.98, 0.995, 1.0] { #expect(Stage(Color.red.frame(width: 80, height: 20).modifier(PlateSwell(scale: s)).padding(10)).pixels == Stage(Color.red.frame(width: 80, height: 20).padding(10)).pixels) }
    }
    @Test func theOldButtonStaysWithoutTheNewLook() {
        let b = { Button("Dashboard") {} }
        let before = Stage(b().buttonStyle(.borderless).padding()).pixels
        #expect(Stage(b().bubbleButton(before: .borderless).padding()).pixels == before)
        #expect(Stage(b().bubbleButton(before: .borderless).padding().environment(\.feelLook, true)).pixels != before)
    }
}

/// WCAG contrast of the colours used for words.
@Suite struct InkTests {
    private func light(_ hex: UInt32) -> Double {
        func part(_ s: UInt32) -> Double { let v = Double(hex >> s & 0xff) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
    }
    private func ratio(_ a: UInt32, _ b: UInt32) -> Double { let x = light(a), y = light(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
    private func over(_ top: UInt32, _ share: Double, _ ground: UInt32) -> UInt32 {
        var out: UInt32 = 0
        for shift: UInt32 in [16, 8, 0] {
            let a = Double((top >> shift) & 0xff), b = Double((ground >> shift) & 0xff)
            let mixed: Double = a * share + b * (1 - share)
            out |= UInt32(mixed.rounded()) << shift
        }
        return out
    }
    @Test func canBeReadOnEveryGround() {
        #expect(Set(Ink.pairs.keys) == ["cpu", "gpu", "ane", "temp", "limited", "free", "muted", "faint", "button"])
        for (name, p) in Ink.pairs {
            #expect(ratio(p.light, 0xececec) >= 4.5, "\(name) on light: \(ratio(p.light, 0xececec))")
            #expect(ratio(p.dark, 0x323234) >= 5.2, "\(name) on dark: \(ratio(p.dark, 0x323234))")
            // Where the light of the pointer is strongest. On a light window it is white and only helps.
            let lit = over(0xe4af65, LightTint.darkStrength, 0x323234)
            #expect(ratio(p.dark, lit) >= 4.5, "\(name) in the light: \(ratio(p.dark, lit))")
        }
    }
}
