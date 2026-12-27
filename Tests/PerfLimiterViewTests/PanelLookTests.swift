// The new look of the panel and of Settings: same places, same words for VoiceOver, and still when it should be.
import Testing
import SwiftUI
import AppKit
@testable import PerfLimiter

@MainActor private func size<V: View>(_ v: V, look: Bool) -> CGSize {
    _ = NSApplication.shared
    return NSHostingView(rootView: v.environment(\.feelLook, look).environment(\.feelLevel, look ? .full : .still)).fittingSize
}
@MainActor private func hosted<V: View>(_ v: V) -> (NSWindow, NSView) {
    _ = NSApplication.shared
    let host = NSHostingView(rootView: v)
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false; w.contentView = host
    pass(0.1, for: host)
    return (w, host)
}
@MainActor private func all<T: NSView>(_ v: NSView, _ kind: T.Type) -> [T] { ((v as? T).map { [$0] } ?? []) + v.subviews.flatMap { all($0, kind) } }

@MainActor @Suite struct PanelLookTests {
    @Test func theLowerButtonsTakeTheSameRoom() {
        let row = HStack { Button {} label: { Label("Settings…", systemImage: "gearshape") }; Button("Release everything") {}; Button("Quit & restore") {} }.scaledFont(.system(size: 12))
        #expect(size(row.quietBubble(), look: true) == size(row.buttonStyle(.borderless), look: false))
        #expect(QuietBubbleStyle.outset * 2 < 8, "two plates do not touch")
    }
    @Test func theSliderAndTheSignTakeTheSameRoom() {
        let slider = LevelSlider(title: "CPU", symbol: "cpu", color: Palette.cpu, ink: Ink.cpu, value: 60, subtitle: "Example", enabled: true, onChange: { _ in }).frame(width: 320)
        #expect(size(slider, look: true) == size(slider, look: false))
        #expect(size(MarkTile(), look: true) == size(MarkTile(), look: false))
        #expect(size(StatusPill(limiting: true), look: true) == size(StatusPill(limiting: true), look: false))
    }
    /// Never over the name or the figure, whatever the text size.
    @Test func theDropLeavesTheWordsFree() {
        func above(_ title: String, _ size: TextSize) -> [Int] { stride(from: 0, through: 100, by: 10).filter { v in
            let d = Self.drop(v, title, size)
            return DropPlace.fits(x: d.x, width: d.width, after: d.name, before: d.figure)
        } }
        for t in ["CPU", "All compute"] { for s in TextSize.allCases { let a = above(t, s); #expect(!a.contains(0) && !a.contains(100) && a.contains(50)) } }
        #expect(DropPlace.thumbX(level: 0, width: 300) == DropPlace.thumb && DropPlace.thumbX(level: 100, width: 300) == 300 - DropPlace.thumb)
    }
    @Test func onlyAnOpenGateWatchesThePointerInTheList() {
        func sensors(_ level: FeelLevel, look: Bool = true) -> Int {
            all(hosted(VStack { ForEach(SettingsPage.allCases) { PageLabel(page: $0, chosen: false) } }.environment(\.feelLook, look).environment(\.feelLevel, level)).1, PointerSensor.Tracker.self).count
        }
        #expect(sensors(.full) == SettingsPage.allCases.count)
        #expect(sensors(.light) == 0 && sensors(.still) == 0 && sensors(.still, look: false) == 0)
    }
    /// The figure in the drop is black on the dark theme's colours and white on the light theme's.
    @Test func theDropCanBeRead() {
        func light(_ hex: UInt32) -> Double {
            func part(_ s: UInt32) -> Double { let v = Double(hex >> s & 0xff) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        }
        for name in ["cpu", "gpu", "limited"] {
            let p = Ink.pairs[name]!
            #expect(1.05 / (light(p.light) + 0.05) >= 4.5 && (light(p.dark) + 0.05) / 0.05 >= 4.5, "\(name)")
        }
    }
    /// The drop is there for the whole drag, clear of the name and the figure, and not far from the thumb.
    @Test func theDropStaysForTheWholeDrag() {
        for s in TextSize.allCases { for t in ["CPU", "GPU", "All compute"] { for v in stride(from: 0, through: 100, by: 10) {
            let d = Self.drop(v, t, s)
            guard let head = d.head else { #expect(t == "All compute" && v == 0, "\(t) \(v) at \(s): none"); continue }
            #expect(head - d.width / 2 >= d.name + 1.99 && head + d.width / 2 <= d.figure - 1.99, "\(t) \(v) covers a word at \(s)")
            if DropPlace.fits(x: d.x, width: d.width, after: d.name, before: d.figure) { #expect(head == d.x) }
        } } }
        #expect(DropPlace.head(x: 60, width: DropPlace.size.width, after: 200, before: 90) == nil, "no room at all")
    }
    /// Where the thumb, the words and the head are in the real slider.
    private static func drop(_ v: Int, _ title: String, _ size: TextSize) -> (x: CGFloat, width: CGFloat, name: CGFloat, figure: CGFloat, head: CGFloat?) {
        let f = measured(title, v, size), bar = f[.slider]!, x = bar.minX + DropPlace.thumbX(level: v, width: bar.width), width = DropPlace.size.width * size.scale
        return (x, width, f[.title]!.maxX, f[.figure]!.minX, DropPlace.head(x: x, width: width, after: f[.title]!.maxX, before: f[.figure]!.minX, apart: DropPlace.apart * size.scale))
    }
    /// A sign at a corner of its bubble, with the pointer in that corner of the row, stays inside the bubble.
    @Test func everySignKeepsAMarginInItsBubble() {
        for page in SettingsPage.allCases {
            // Measured ten times as large: macOS rounds the size of a sign to whole dots, on a screen of scale 1 to a whole point.
            let large = PageSign.drawn(page.symbol, points: PageSign.points(page.symbol) * 10), s = CGSize(width: large.width / 10, height: large.height / 10)
            #expect(s.width > 5 && s.width <= PageSign.box.width + 0.6 && s.height <= PageSign.box.height + 0.6, "\(page): \(s)")
        }
        let apart = (PageSign.bubbleTravel + PageSign.signTravel) * 2.0.squareRoot()
        #expect(hypot(PageSign.box.width / 2, PageSign.box.height / 2) + apart <= PageSign.bubble / 2)
    }
    /// The pointer counts on the whole row, not only on the sign.
    @Test func thePointerIsReadOnTheWholeRow() {
        let row = PageLabel(page: .limits, chosen: false).frame(width: 180).environment(\.feelLook, true).environment(\.feelLevel, .full)
        let t = all(hosted(row).1, PointerSensor.Tracker.self)
        #expect(t.count == 1 && t.first.map { $0.bounds.width } == 180 && t.first?.hitTest(.zero) == nil)
    }
    /// Drawn on the accent colours macOS puts behind the chosen row, where it asks for white words.
    @Test(arguments: [true, false]) func theSignOfTheChosenPageCanBeSeen(dark: Bool) throws {
        func light(_ c: NSColor) -> Double {
            func part(_ v: CGFloat) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * part(c.redComponent) + 0.7152 * part(c.greenComponent) + 0.0722 * part(c.blueComponent)
        }
        let accent = dark ? Color(.sRGB, red: 0, green: 0.35, blue: 0.82, opacity: 1) : Color(.sRGB, red: 0, green: 0.39, blue: 0.88, opacity: 1)
        for page in SettingsPage.allCases {
            let v = PageLabel(page: page, chosen: true).frame(width: 160).padding(6).foregroundStyle(.white).background(accent)
                .environment(\.backgroundProminence, .increased).environment(\.feelLook, true).environment(\.colorScheme, dark ? .dark : .light)
            let host = hosted(v).1
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds)); host.cacheDisplay(in: host.bounds, to: rep)
            let k = CGFloat(rep.pixelsWide) / host.bounds.width, middle = CGPoint(x: 17 * k, y: CGFloat(rep.pixelsHigh) / 2)
            var seen: [Double] = []
            for y in Int(middle.y - 6 * k)...Int(middle.y + 6 * k) { for x in Int(middle.x - 6 * k)...Int(middle.x + 6 * k) { if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) { seen.append(light(c)) } } }
            seen.sort()
            // The sign is one end of the light, the ground the other; a filled sign covers more than half.
            let sign = dark ? seen[seen.count * 98 / 100] : seen[seen.count * 2 / 100], ground = dark ? seen[seen.count * 15 / 100] : seen[seen.count * 85 / 100]
            let ratio = (max(sign, ground) + 0.05) / (min(sign, ground) + 0.05)
            #expect(ratio >= 3, "\(page) \(dark ? "dark" : "light"): \(ratio)")
        }
    }
    /// A heading takes the height it had, so that nothing below it moves.
    @Test func aPageHeadingTakesTheHeightItHad() {
        for f in [ScaledFont.title2, .title3] { for s in TextSize.allCases {
            let h = Text("What is real, what is approximate").pageHeading(f.weight(.semibold)).environment(\.textScale, s.scale)
            #expect(size(h, look: true).height == size(h, look: false).height, "\(s)")
        } }
    }
    @Test func theOtherWordButtonsAndTheSignsTakeTheSameRoom() {
        let words = Button("Release now") {}
        #expect(size(words.quietBubble(resting: true), look: true) == size(words.buttonStyle(.borderless), look: false))
        let plain = Label("Settings…", systemImage: "gearshape"), sign = Label { Text("Settings…") } icon: { Image(systemName: "gearshape").givesWay() }
        #expect(size(sign, look: true) == size(plain, look: true) && size(sign.labelStyle(.iconOnly), look: true) == size(plain.labelStyle(.iconOnly), look: true))
    }
    /// Words use the greys and the warning colour that can be read; the system's reach 3.95:1 and 2.3:1 on white.
    @Test func wordsKeepToTheReadableColours() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/PerfLimiter")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        #expect(files.count > 40)
        for f in files { for (n, line) in try String(contentsOf: f, encoding: .utf8).components(separatedBy: "\n").enumerated() where line.contains("Text(") || line.contains("Label(") {
            #expect(!line.contains(".foregroundStyle(.secondary)") && !line.contains(".foregroundStyle(.orange)") && !line.contains(".foregroundStyle(.tertiary)"), "\(f.lastPathComponent):\(n + 1)")
        } }
    }
}
