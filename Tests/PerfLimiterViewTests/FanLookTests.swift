// The look of the fan control and of Sustained performance. Every view here sits in a window that is never put on screen,
// and no test sets a fan: the views that need the whole app are drawn only in a read-only picture run (see the end).
import Testing
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let stripFile = root.appendingPathComponent("Resources/look/fan-strip.webp")

@MainActor private final class Stage<V: View> {
    let host: NSHostingView<V>, window: NSWindow
    init(_ view: V, dark: Bool = true) {
        _ = NSApplication.shared
        host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        wait(0.2)
    }
    func wait(_ s: Double) { pass(s, for: host) }
    var pixels: Data {
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return Data() }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.tiffRepresentation ?? Data()
    }
    func all<T: NSView>(_ kind: T.Type) -> [T] {
        func find(_ v: NSView) -> [T] { ((v as? T).map { [$0] } ?? []) + v.subviews.flatMap(find) }
        return find(host)
    }
}
private extension View {
    func feel(_ level: FeelLevel, look: Bool = true) -> some View { environment(\.feelLook, look).environment(\.feelLevel, level) }
}

@MainActor @Suite struct FanLookTests {
    @Test func theStripHoldsNineViews() throws {
        let strip = try #require(FanArt.load(stripFile))
        #expect(strip.representations.first?.pixelsWide == 1008)
        #expect(try Data(contentsOf: stripFile).count < 60_000)
        #expect([-1, -0.5, 0, 0.5, 1].map(FanArt.view) == [0, 2, 4, 6, 8])
        #expect(FanArt.view(-1.3) == 0 && FanArt.view(1.3) == 8, "a spring that passes its goal stays inside the strip")
    }
    @Test func theAppIsBuiltWithTheStrip() throws {
        let script = try String(contentsOf: root.appendingPathComponent("scripts/build-app.sh"), encoding: .utf8)
        #expect(script.contains("cp -R Resources/look \"$APP/Contents/Resources/look\""))
    }
    @Test func theHeadingIsPlainWithoutThePictureOrTheLook() throws {
        let strip = try #require(FanArt.load(stripFile))
        let plain = Stage(Text("Fans")).pixels
        #expect(Stage(FanHeading(strip: nil).feel(.full)).pixels == plain)
        #expect(Stage(FanHeading(strip: strip).feel(.still, look: false)).pixels == plain)
        #expect(Stage(FanHeading(strip: strip).feel(.full)).pixels != plain)
    }
    @Test func thePictureTurnsOnlyForThePointerAndRests() async throws {
        let strip = try #require(FanArt.load(stripFile))
        #expect(Stage(FanHeading(strip: strip).feel(.still)).all(PointerSensor.Tracker.self).isEmpty)
        #expect(Stage(FanHeading(strip: strip).feel(.light)).all(PointerSensor.Tracker.self).isEmpty)
        let stage = Stage(FanHeading(strip: strip).feel(.full))
        let t = try #require(stage.all(PointerSensor.Tracker.self).first)
        #expect(t.hitTest(.zero) == nil)
        let middle = stage.pixels
        stage.wait(0.5)
        #expect(stage.pixels == middle, "nothing turns by itself")
        t.take(PointerPlace(x: 1, y: 0, inside: true))
        await comes(stage.host, "it turns") { stage.pixels != middle }
        let right = try await atRest(stage.host) { stage.pixels }
        #expect(right != middle)
        stage.wait(0.5)
        #expect(stage.pixels == right)
        t.take(.away)
        await comes(stage.host, "it turns back") { stage.pixels != right }
        let last = try await atRest(stage.host) { stage.pixels }
        #expect(last == middle)
    }
    /// The heading stands right above the slider, so the speed is read beside it and nothing may come to lie over the title
    /// or the choice of Auto and Custom.
    @Test func nothingStandsOverTheSlider() throws {
        let text = try String(contentsOf: root.appendingPathComponent("Sources/PerfLimiter/FanViews.swift"), encoding: .utf8)
        let slider = try #require(text.components(separatedBy: "struct FanSlider").last?.components(separatedBy: "struct FanPanelRow").first)
        #expect(!slider.contains(".overlay") && !slider.contains(".popover") && slider.contains("Slider(value:"))
    }
    @Test func theSliderKeepsItsPlace() {
        var asked: [Int] = []
        func slider(_ on: Bool) -> some View {
            FanSlider(label: "Fan speed", value: 3000, range: 1200...6000) { asked.append($0) }.frame(width: 240).feel(on ? .full : .still, look: on)
        }
        let old = Stage(slider(false)), new = Stage(slider(true))
        #expect(old.host.fittingSize == new.host.fittingSize && old.pixels == new.pixels)
        #expect(asked.isEmpty, "drawing it asks for nothing")
    }
    /// A pointer on the fan sees it from the front, and it turns to the side the pointer is on.
    @Test func theFanLooksAtThePointer() throws {
        let strip = try #require(FanArt.load(stripFile))
        let stage = Stage(FanHeading(strip: strip).padding(.horizontal, 200).padding(.vertical, 40).feel(.full))
        let t = try #require(stage.all(PointerSensor.Tracker.self).first)
        let end = 200 + Stage(FanHeading(strip: strip).feel(.full)).host.fittingSize.width      // the picture is the last thing in it
        func view(_ x: CGFloat) -> Int { FanArt.view(PointerPlace.at(t.convert(NSPoint(x: x, y: stage.host.bounds.midY), from: stage.host), in: t.bounds.size).x) }
        let middle = end - FanView.side / 2
        #expect(view(middle) == 4)
        #expect(view(middle - 100) < 4 && view(middle + 100) > 4)
        #expect(view(middle - 160) == 0 && view(middle + 160) == 8)
    }
    @Test func theHeadingAndTheReadingTakeNoMoreRoom() throws {
        let strip = try #require(FanArt.load(stripFile))
        #expect(Stage(FanHeading(strip: strip).feel(.full)).host.fittingSize.height == Stage(Text("Fans")).host.fittingSize.height)
        for mode in [0, 1] {
            let f = fan(actual: 2000, target: 1200, mode: mode)
            #expect(Stage(FanReading(fan: f).feel(.full)).host.fittingSize.height == Stage(FanReading(fan: f).feel(.still, look: false)).host.fittingSize.height)
        }
        // Too narrow for both: the words alone, whole.
        let f = fan(actual: 2000, target: 1200, mode: 1), narrow = Stage(FanReading(fan: f).feel(.still, look: false)).host.fittingSize.width + 20
        #expect(Stage(FanReading(fan: f).frame(width: narrow).feel(.full)).pixels == Stage(FanReading(fan: f).frame(width: narrow).feel(.still, look: false)).pixels)
    }
    private func fan(actual: Double, target: Double, mode: Int) -> FanInfo {
        try! JSONDecoder().decode(FanInfo.self, from: Data(#"{"index":0,"minRPM":1200,"maxRPM":6000,"actualRPM":\#(actual),"targetRPM":\#(target),"mode":\#(mode)}"#.utf8))
    }
    /// Counts the painted points of a column, from the bitmap.
    private func painted<V: View>(_ view: V, x: CGFloat) throws -> Int {
        let stage = Stage(view)
        let rep = try #require(NSBitmapImageRep(data: stage.pixels))
        let scale = CGFloat(rep.pixelsWide) / stage.host.bounds.width
        let rows = (0..<rep.pixelsHigh).filter { (rep.colorAt(x: Int(x * scale), y: $0)?.alphaComponent ?? 0) > 0.05 }
        return Int((CGFloat(rows.count) / scale).rounded())
    }
    @Test func theBarIsAsThickWithAMarkAndTheMarkStandsOut() throws {
        let auto = FanGauge(actual: 3000, held: nil, top: 6000).feel(.still), held = FanGauge(actual: 3000, held: 1500, top: 6000).feel(.still)
        #expect(Stage(auto).host.fittingSize == Stage(held).host.fittingSize)
        for x in [10.0, 50, 90] {
            let a = try painted(auto, x: x), h = try painted(held, x: x)
            #expect(a == 5 && h == 5, "at \(x): \(a) and \(h)")
        }
        #expect(try painted(held, x: 30) == 9, "the mark, 2 points above and below")
    }
    @Test func theChosenSpeedHasALineAndNothingMoves() {
        func button(_ chosen: Bool, look: Bool = true) -> some View { Button("Middle") { }.bubbleButton(before: .automatic).overlay { ChosenLine(chosen: chosen) }.feel(.still, look: look) }
        let yes = Stage(button(true)), no = Stage(button(false))
        #expect(yes.host.fittingSize == no.host.fittingSize && yes.pixels != no.pixels)
        #expect(Stage(button(true, look: false)).pixels == Stage(button(false, look: false)).pixels)
    }
    @Test func theBarShowsTheMeasuredShare() {
        #expect(FanGauge(actual: 3000, held: nil, top: 6000).share == 0.5)
        #expect(FanGauge(actual: 3004, held: nil, top: 6000).share == 0.5, "a few turns more or less draw nothing")
        #expect(FanGauge(actual: 0, held: nil, top: 6000).share == 0 && FanGauge(actual: 7000, held: 6000, top: 6000).share == 1)
        #expect(FanGauge(actual: 100, held: 50, top: 0).share == 0, "no known top speed: empty")
        #expect(Feel.calm.bounce == 0, "a reading never swings past its value")
    }
    @Test func theWarningGroundTakesNoRoom() {
        let words = Text("Read this before you turn it on")
        #expect(Stage(words.background { WarningGround().padding(-6) }.feel(.still)).host.fittingSize == Stage(words).host.fittingSize)
        #expect(Stage(words.background { WarningGround().padding(-6) }.feel(.still, look: false)).pixels == Stage(words).pixels)
    }
    @Test func theWordsCanBeRead() {
        func light(_ hex: UInt32) -> Double {
            func part(_ s: UInt32) -> Double { let v = Double(hex >> s & 0xff) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        }
        func ratio(_ a: UInt32, _ b: UInt32) -> Double { let x = light(a), y = light(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
        func over(_ top: UInt32, _ share: Double, _ ground: UInt32) -> UInt32 {
            var out: UInt32 = 0
            for shift: UInt32 in [16, 8, 0] {
                let a = Double((top >> shift) & 0xff), b = Double((ground >> shift) & 0xff)
                let mixed: Double = a * share + b * (1 - share)
                out |= UInt32(mixed.rounded()) << shift
            }
            return out
        }
        for (name, p) in FanInk.pairs {
            #expect(ratio(p.light, over(p.light, 0.05, 0xececec)) >= 4.5, "\(name) on light")
            #expect(ratio(p.dark, over(p.dark, 0.07, 0x323234)) >= 4.5, "\(name) on dark")
        }
        // The line around the chosen speed, against its own tint, and the signs of a warning on its ground.
        let line = FanInk.pairs["fan"]!, sign = Ink.pairs["limited"]!, warn = FanInk.pairs["warn"]!
        #expect(ratio(line.light, over(line.light, 0.18, 0xececec)) >= 3 && ratio(line.dark, over(line.dark, 0.18, 0x323234)) >= 3)
        #expect(ratio(sign.light, over(warn.light, 0.05, 0xececec)) >= 4.5 && ratio(sign.dark, over(warn.dark, 0.07, 0x323234)) >= 4.5)
    }
    @Test func nothingRunsByItself() throws {
        let text = try String(contentsOf: root.appendingPathComponent("Sources/PerfLimiter/FanLook.swift"), encoding: .utf8)
        for word in ["TimelineView", "Canvas", "repeatForever", "Timer", "SceneKit", "RealityKit", "Metal", ".blur(", "asyncAfter", "Task {", "NSSound"] { #expect(!text.contains(word), "\(word)") }
    }
}

// Pictures of the whole controls with made-up fans. They need the app's model, so they are drawn only when the run can
// neither write to nor talk to the helper:
//   PERFLIMITER_SNAPSHOT_DIR=/x PERFLIMITER_SNAPSHOT_ISOLATED=1 PERFLIMITER_PICTURES=/x swift test --filter FanPictures
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["PERFLIMITER_PICTURES"] != nil && HelperClient.readOnly && HelperClient.isolated))
struct FanPictures {
    private func model(custom: Bool, each: Bool = false, asking: Bool = false) -> AppModel {
        let m = Shared.model
        m.stopMonitoring()                         // or this Mac's own fans come between the made-up ones
        m.fans = [0, 1].map { i in
            let more = each ? i * 1200 : 0
            return try! JSONDecoder().decode(FanInfo.self, from: Data(#"{"index":\#(i),"minRPM":1200,"maxRPM":6000,"actualRPM":\#(custom ? 2990 + more : 1800),"targetRPM":\#(3000 + more),"mode":\#(custom ? 1 : 0)}"#.utf8))
        }
        m.sample.fanRPM = m.fans.map(\.actualRPM)
        var st = HelperStatus(); st.perFanSpeeds = each; st.fansAlone = true; st.overclockAvailable = true; st.highPowerSupported = true
        // As the helper reports it once the speed is held.
        st.fields = !custom ? [] : [0, 1].map { i in
            try! JSONDecoder().decode(FieldStatus.self, from: Data(#"{"key":{"field":"fan.speed","scope":"\#(i)"},"title":"Fan speed","unit":"RPM","capability":"direct","method":"","state":"applied","note":""}"#.utf8))
        }
        m.helperStatus = st; m.helperInstalled = true; m.helperReachable = true; m.helperOutdated = false
        m.config.fanRPM = custom && !each ? 3000 : nil
        m.config.fanRPMs = each ? [3000, 4200] : nil
        m.fanMoreShown = each; m.overclockAsking = asking; m.applying = false
        return m
    }
    @Test func controls() throws {
        let strip = try #require(FanArt.load(stripFile))
        for dark in [true, false] {
            let tone = dark ? "dark" : "light"
            for (name, look, scale, width) in [("new", true, 1.0, 360.0), ("off", false, 1.0, 360.0), ("large", true, 1.4, 500.0)] {
                func panel(_ m: AppModel) -> some View {
                    VStack(spacing: 10) { Card { FanPanelRow() }; Card { OverclockRow() } }.padding(14)
                        .environmentObject(m).environment(\.textScale, scale).feel(look ? .full : .still, look: look)
                }
                picture(panel(model(custom: false)), "fan-panel-auto-\(name)-\(tone)", width: width, dark: dark)
                picture(panel(model(custom: true, asking: true)), "fan-panel-custom-\(name)-\(tone)", width: width, dark: dark)
                for each in [false, true] {
                    for wide in name == "new" ? [820.0, 520] : [820] {
                        picture(Form { FanSettingsSection() }.formStyle(.grouped).frame(height: each ? 760 : 560).environmentObject(model(custom: true, each: each))
                            .environment(\.textScale, scale).environment(\.fanStrip, strip).feel(look ? .full : .still, look: look),
                                "fan-settings\(each ? "-each" : "")-\(name)-\(Int(wide))-\(tone)", width: wide, dark: dark)
                    }
                }
            }
            for x in [-1.0, 1] {
                picture(FanHeading(strip: strip).padding(20).feel(.full), "fan-heading-\(x < 0 ? "left" : "right")-\(tone)", width: 300, dark: dark, pointer: PointerPlace(x: x, y: 0, inside: true))
            }
            let full = model(custom: true); full.config.fanRPM = 6000
            picture(Form { FanSettingsSection() }.formStyle(.grouped).frame(height: 560).environmentObject(full).environment(\.fanStrip, strip).feel(.full), "fan-settings-chosen-\(tone)", width: 620, dark: dark)
            picture(Form { FanSettingsSection() }.formStyle(.grouped).frame(height: 420).environmentObject(model(custom: false)).environment(\.fanStrip, strip).feel(.full), "fan-settings-auto-\(tone)", width: 620, dark: dark)
            // The whole row at both ends and in the middle: title, sign and picker stay free.
            for (rpm, scale) in [(1200, 1.0), (3600, 1), (6000, 1), (1200, 2), (6000, 2)] {
                let m = model(custom: true); m.config.fanRPM = rpm
                picture(Card { FanPanelRow() }.padding(14).environmentObject(m).environment(\.textScale, scale).feel(.full), "fan-row-\(rpm)\(scale > 1 ? "-largest" : "")-\(tone)", width: scale > 1 ? 640 : 360, dark: dark)
            }
            picture(VStack(spacing: 8) { ForEach([nil, 1200, 6000], id: \.self) { FanGauge(actual: 2000, held: $0, top: 6000) } }.padding(12).feel(.full), "fan-bar-\(tone)", width: 150, dark: dark)
            for scale in [1.0, 1.4] {
                let boost = ExtraBrightness(); boost.asking = true
                picture(Card { ExtraBrightnessRow(boost: boost) }.padding(14).environment(\.textScale, scale).feel(.full), "extra-brightness\(scale > 1 ? "-large" : "")-\(tone)", width: scale > 1 ? 500 : 360, dark: dark)
            }
        }
    }
    /// The controls stand where they stand without the look.
    @Test func theControlsKeepTheirPlace() throws {
        let strip = try #require(FanArt.load(stripFile))
        func places(_ look: Bool) -> [NSRect] {
            let stage = Stage(Form { FanSettingsSection() }.formStyle(.grouped).frame(width: 820, height: 560).environmentObject(model(custom: true))
                .environment(\.fanStrip, strip).feel(look ? .full : .still, look: look))
            // SwiftUI draws the slider and the buttons itself; the views for their focus rings tell where they are.
            let rings = stage.all(NSView.self).filter { String(describing: type(of: $0)).contains("FocusRing") }
            let page = stage.all(NSScrollView.self).compactMap(\.documentView)
            return (stage.all(NSSegmentedControl.self) + page + rings).map { $0.convert($0.bounds, to: stage.host) }
        }
        let on = places(true), off = places(false)
        #expect(on.count > 10 && on.count == off.count)
        for (a, b) in zip(on, off) {
            // The plates of the three buttons are 2 points higher than the system's, around the same middle.
            #expect(a.midX == b.midX && a.midY == b.midY && a.width == b.width && abs(a.height - b.height) <= 2, "\(a) and \(b)")
        }
        #expect(on[0] == off[0] && on[1] == off[1], "the picker and the length of the page")
    }
}
