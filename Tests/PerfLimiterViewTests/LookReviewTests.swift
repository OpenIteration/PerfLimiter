// What the review of the new look found, each with a test. Nothing here is put on screen.
import Testing
import SwiftUI
import AppKit
@testable import PerfLimiter

private let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/PerfLimiter")

@MainActor private final class Bench<V: View> {
    let host: NSHostingView<V>, window: NSWindow
    init(_ view: V, dark: Bool = false) {
        _ = NSApplication.shared
        host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = host.appearance
        window.contentView = host
        wait(0.2)
    }
    func wait(_ s: Double) { pass(s, for: host) }
    func picture() throws -> NSBitmapImageRep {
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }
    func picture(scale: Int) throws -> NSBitmapImageRep {
        let rep = try #require(paper(host.bounds.size, scale: scale))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }
    /// The colour at a place in points, from the upper left.
    func colour(_ rep: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) -> NSColor? {
        let k = CGFloat(rep.pixelsWide) / host.bounds.width
        return rep.colorAt(x: min(rep.pixelsWide - 1, Int(x * k)), y: min(rep.pixelsHigh - 1, Int(y * k)))?.usingColorSpace(.sRGB)
    }
}
private func light(_ c: NSColor) -> Double {
    func part(_ v: CGFloat) -> Double { v <= 0.04045 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
    return 0.2126 * part(c.redComponent) + 0.7152 * part(c.greenComponent) + 0.0722 * part(c.blueComponent)
}
private func ratio(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
private extension View {
    func feel(_ look: Bool, _ level: FeelLevel) -> some View { environment(\.feelLook, look).environment(\.feelLevel, level) }
}

@MainActor @Suite struct ChosenAppRow {
    /// The signs for a budget, for one that does not work and for a memory alert, on the colour of a chosen row that has the
    /// keyboard: the usual blue in light and dark, and whatever this Mac uses.
    @Test(arguments: [true, false]) func theSignsCanBeSeen(dark: Bool) throws {
        let blue = dark ? NSColor(srgbRed: 0, green: 0.35, blue: 0.82, alpha: 1) : NSColor(srgbRed: 0, green: 0.39, blue: 0.88, alpha: 1)
        for (name, ink) in [("gauge.with.dots.needle.33percent", Ink.limited), ("exclamationmark.circle", Ink.warning), ("exclamationmark.triangle.fill", Ink.warning), ("bell.fill", Color.secondary)] {
            for (ground, usual) in [(blue, true), (NSColor.selectedContentBackgroundColor, false)] {
                func strongest(_ p: BackgroundProminence) throws -> (sign: Double, ground: Double) {
                    let b = Bench(RuleSign(name: name, color: ink).environment(\.textScale, 4).padding(6).foregroundStyle(.white).background(Color(nsColor: ground)).environment(\.backgroundProminence, p).environment(\.colorScheme, dark ? .dark : .light), dark: dark)
                    let rep = try b.picture(), under = light(try #require(b.colour(rep, 1, 1)))
                    var best = under
                    for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide { if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.99, ratio(light(c), under) > ratio(best, under) { best = light(c) } } }
                    return (best, under)
                }
                let chosen = try strongest(.increased)
                #expect(chosen.sign > 0.8, "\(name): as white as the name, \(chosen.sign)")
                if usual { #expect(ratio(chosen.sign, chosen.ground) >= 3, "\(name): \(ratio(chosen.sign, chosen.ground))") }
                if usual, !dark, name != "bell.fill" { let s = try strongest(.standard); #expect(ratio(s.sign, s.ground) < 1.5, "what was wrong: \(name) \(ratio(s.sign, s.ground))") }
            }
        }
    }
    @Test func theRowUsesThatSign() throws {
        let text = try String(contentsOf: sources.appendingPathComponent("AppsViews.swift"), encoding: .utf8)
        let row = try #require(text.components(separatedBy: "struct AppRowView").last?.components(separatedBy: "\n}\n").first)
        #expect(row.contains("RuleSign(") && !row.contains("foregroundStyle(look?.color"))
    }
}

@Suite struct ValuesInForms {
    /// A LabeledContent paints its value in the system's grey unless the words say otherwise, and so do footers.
    @Test func everyValueNamesItsColour() throws {
        var seen = 0
        for f in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil) where f.pathExtension == "swift" {
            let lines = try String(contentsOf: f, encoding: .utf8).components(separatedBy: "\n")
            for (n, line) in lines.enumerated() where line.contains("LabeledContent(") || line.contains("footer: {") {
                #expect(!line.contains(", value:"), "\(f.lastPathComponent):\(n + 1)")
                // The block: this line, and those below that are indented further.
                let indent = line.prefix { $0 == " " }.count
                let block = [line.components(separatedBy: line.contains("footer: {") ? "footer: {" : "LabeledContent(").last ?? ""] + lines[(n + 1)...].prefix { $0.prefix { $0 == " " }.count > indent }
                let text = block.joined(separator: "\n")
                for piece in text.components(separatedBy: " Text(").dropFirst() {
                    seen += 1
                    #expect(piece.contains(".foregroundStyle("), "\(f.lastPathComponent):\(n + 1): \(piece.prefix(60))")
                }
            }
        }
        #expect(seen >= 12, "\(seen)")
    }
    @Test func theHeadsOfTheAppsListCanBeRead() throws {
        let text = try String(contentsOf: sources.appendingPathComponent("AppsViews.swift"), encoding: .utf8)
        #expect(text.contains("apps.sort == s ? Color.primary : Ink.muted") && !text.contains(".primary : .secondary"))
    }
}

@MainActor @Suite struct FanBarStandsStill {
    private final class Speed: ObservableObject { @Published var rpm = 2000.0 }
    private struct Bar: View { @ObservedObject var s: Speed; var body: some View { FanGauge(actual: s.rpm, held: nil, top: 6000).feel(true, .full) } }
    @Test func aReadingMovesNothing() throws {
        let s = Speed(), b = Bench(Bar(s: s)), before = try b.picture().tiffRepresentation
        s.rpm = 2600
        var seen: Set<Data> = []
        for _ in 0..<15 { b.wait(0.02); if let d = try b.picture().tiffRepresentation { seen.insert(d) } }
        seen.remove(before ?? Data())
        #expect(seen.count == 1, "\(seen.count) places on the way")
    }
}

@MainActor @Suite struct OrbAndPicture {
    @Test func aFileHasNoOrb() {
        #expect(ModelOrb.shown(billions: 32, fromFile: false) == .medium && ModelOrb.shown(billions: 32, fromFile: true) == nil)
    }
    /// The shadow below the picture ends before its frame does: no straight edge.
    @Test func theShadowFadesOut() throws {
        let empty = NSImage(size: NSSize(width: 9, height: 1), flipped: false) { _ in true }
        let b = Bench(FanView(strip: empty, x: 0).padding(20)), rep = try b.picture()
        func strength(_ y: Int) -> CGFloat { (0..<rep.pixelsWide).map { rep.colorAt(x: $0, y: y)?.alphaComponent ?? 0 }.max() ?? 0 }
        let rows = (0..<rep.pixelsHigh).map(strength), painted = rows.indices.filter { rows[$0] > 0.004 }
        #expect(!painted.isEmpty && (rows.max() ?? 0) > 0.1)
        #expect(rows[painted.first ?? 0] < 0.08 && rows[painted.last ?? 0] < 0.08, "\(painted.map { rows[$0] })")
    }
}

@MainActor @Suite struct OneDrop {
    /// From the head to the thumb without a gap, and flat enough to pass below the letters.
    @Test func headAndNeckAreOneShape() {
        for w in [40.0, 60, 80, 120] { for aside in stride(from: -170.0, through: 170, by: 1) {
            let r = CGRect(x: 0, y: 0, width: w, height: w >= 80 ? 40 : 20), p = DropShape(aside: aside).path(in: r), x = r.midX + aside
            func holds(_ x: CGFloat) -> Bool { stride(from: r.minY, through: r.maxY + DropPlace.neck, by: 0.1).contains { p.contains(CGPoint(x: x, y: $0)) } }
            let foot = stride(from: -3, through: 3, by: 0.1).contains { p.contains(CGPoint(x: x + $0, y: r.maxY + DropPlace.neck - 0.7)) }
            #expect(foot, "\(w) \(aside): not at the thumb")
            for at in stride(from: min(x + 2, r.midX), through: max(x - 2, r.midX), by: 0.5) { #expect(holds(at), "\(w) \(aside): a gap at \(at)") }
            // Over the name, which begins six points after the head, only the lowest two points.
            let after = aside < 0 ? r.minX - DropPlace.afterTitle : r.maxX + DropPlace.beforeFigure
            if abs(aside) > r.width / 2 + 8 { #expect(!p.contains(CGPoint(x: after, y: r.maxY + 2.7)), "\(w) \(aside)") }
        } }
    }
    /// In the real slider: the head is six points or more from the name, and the figure is not shown beside the same words.
    @Test(arguments: TextSize.allCases) func theLevelIsShownOnce(size: TextSize) throws {
        for title in ["CPU", "All compute"] { for level in [10, 50, 90, 100] {
            let f = measured(title, level, size), name = try #require(f[.title]), figure = try #require(f[.figure]), bar = try #require(f[.slider])
            let width = DropPlace.width(level: level) * size.scale, x = bar.minX + DropPlace.thumbX(level: level, width: bar.width)
            let middle = try #require(DropPlace.head(x: x, width: width, after: name.maxX, before: figure.minX, apart: DropPlace.apart * size.scale), "\(title) \(level)")
            #expect(middle - width / 2 >= name.maxX + 5.99)
            let hold = SliderHold(), b = Bench(heldSlider(title, level, hold: hold).frame(width: 360 * size.scale - 48).environment(\.textScale, size.scale).feel(true, .still))
            func inked() throws -> Int {
                let rep = try b.picture(), k = CGFloat(rep.pixelsWide) / b.host.bounds.width
                var n = 0
                for y in Int(figure.minY * k)..<Int((figure.maxY - 4) * k) { for x in Int((figure.minX + 1) * k)..<Int(figure.maxX * k) where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 { n += 1 } }
                return n
            }
            let rest = try inked()
            hold.held = true; b.wait(0.2)
            let left = try inked()
            #expect(rest > 20 && (left == 0) == (level >= 90), "\(title) \(level) at \(size): \(left) of \(rest)")
            hold.held = false; b.wait(0.2)
            let back = try inked()
            #expect(back == rest, "the figure is back")
        } }
    }
    @Test func theWordsFitInTheHead() {
        for level in stride(from: 0, through: 100, by: 10) {
            let w = NSHostingView(rootView: Text(DropPlace.words(level: level)).font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())).fittingSize.width
            #expect(w + 8 <= DropPlace.width(level: level), "\(level): \(w)")
        }
    }
}

@MainActor @Suite struct PanelEdges {
    private final class Seen { var frames: [String: CGRect] = [:] }
    /// Cards of the panel with few and with many words, in a column as wide as the panel's.
    @Test(arguments: [true, false]) func theCardsShareBothEdges(look: Bool) throws {
        let seen = Seen()
        func edge(_ n: String, _ v: some View) -> some View { v.background(GeometryReader { g in let _ = { seen.frames[n] = g.frame(in: .global) }(); Color.clear }) }
        _ = Bench(VStack(alignment: .leading, spacing: 12) {
            edge("install", WideCard { Text("A small background service runs with administrator rights, because macOS only lets root set these three.").fixedSize(horizontal: false, vertical: true) })
            edge("short", WideCard { Text("Short") })
            edge("meter", MetricCard(title: "CPU", symbol: "cpu", color: Palette.cpu, usage: 0.4, history: [0.1, 0.2], power: "1 W"))
            edge("slider", Card { heldSlider("CPU", 60, hold: SliderHold()) })
            edge("question", ControlsStepCard(hasGPUCap: true, fans: 2, helperInstalled: false, install: {}, skip: {}))
            edge("change", ActivationCard(changes: ["One"], cancel: {}, proceed: {}))
        }.frame(width: 332).feel(look, look ? .full : .still))
        #expect(seen.frames.count == 6)
        for (n, f) in seen.frames { #expect(f.minX == 0 && f.maxX == 332, "\(n): \(f)") }
        let panel = try String(contentsOf: sources.appendingPathComponent("PopoverView.swift"), encoding: .utf8)
        let card = try #require(panel.components(separatedBy: "var installCard").last)
        #expect(card.prefix(60).contains("WideCard {"))
    }
    @Test func aRestingPlateEndsAtTheMargin() throws {
        func beyond(_ ends: Bool) throws -> Bool {
            let button = Button("Release now") {}.quietBubble(resting: true)
            let b = Bench(HStack { Text("Budget"); Spacer(); if ends { button.endsTheRow() } else { button } }.frame(width: 200).padding(10).feel(true, .still)), rep = try b.picture()
            return (b.colour(rep, 211.5, b.host.bounds.midY)?.alphaComponent ?? 0) > 0.01
        }
        let before = try beyond(false), now = try beyond(true)
        #expect(before && !now)
        let row = Button("Release now") {}
        #expect(NSHostingView(rootView: row.endsTheRow()).fittingSize == NSHostingView(rootView: row).fittingSize, "nothing without the look")
        let apps = try String(contentsOf: sources.appendingPathComponent("AppsViews.swift"), encoding: .utf8)
        #expect(apps.components(separatedBy: "quietBubble(resting: true)").count == apps.components(separatedBy: "quietBubble(resting: true).endsTheRow()").count)
    }
    /// Every sign that names a control or a reading of the panel has a bubble, and it stays off the slider below.
    @Test func theSignsOfTheControlsHaveBubblesToo() throws {
        for (file, symbol) in [("Components", "symbol"), ("PopoverView", "symbol"), ("GPUMemoryControl", "\"memorychip.fill\""), ("OverclockViews", "\"flame.fill\""), ("ExtraBrightness", "\"sun.max.fill\"")] {
            let lines = try String(contentsOf: sources.appendingPathComponent(file + ".swift"), encoding: .utf8).components(separatedBy: "\n")
                .filter { $0.contains("Image(systemName: \(symbol))") && $0.contains("signColumn()") && !$0.contains("size: 10.5") }
            #expect(!lines.isEmpty && lines.allSatisfy { $0.contains(".signColumn().signBubble(") }, "\(file)")
        }
        // The fan's sign is a wheel that turns.
        let fan = try String(contentsOf: sources.appendingPathComponent("FanViews.swift"), encoding: .utf8).components(separatedBy: "\n").filter { $0.contains("FanRotor(") && $0.contains("signColumn()") }
        #expect(fan.count == 1 && fan.allSatisfy { $0.contains(".signColumn().signBubble(") })
        for size in TextSize.allCases {
            let f = measured("CPU", 0, size), sign = try #require(f[.sign]), name = try #require(f[.title]), bar = try #require(f[.slider]), half = SignBubble.size(scale: size.scale) / 2
            #expect(sign.midX + half <= name.minX - 1, "\(size): \(name.minX - sign.midX - half) before the name")
            #expect(sign.midY + half <= bar.minY + 2, "\(size): \(sign.midY + half - bar.minY) into the slider's row")
            if size == .largest { #expect(sign.midY + half <= bar.minY) }
        }
    }
}

@MainActor @Suite struct PlatesOnLight {
    /// Each edge is darker than the window beside it, the upper and the left one, too.
    /// Drawn for a screen of scale 1 and of scale 2, whatever this Mac has.
    @Test(arguments: [PlateKind.raised, .grouped], [1, 2]) func allFourEdgesCanBeSeen(kind: PlateKind, scale: Int) throws {
        let b = Bench(PlateSurface().frame(width: 100, height: 60).padding(20).background(.white).environment(\.plateSurface, kind).environment(\.colorScheme, .light).environment(\.displayScale, CGFloat(scale)))
        let rep = try b.picture(scale: scale), k = CGFloat(scale)
        for (name, x, y, dx, dy) in [("left", 20.0, 50.0, 1, 0), ("top", 70, 20, 0, 1), ("right", 120, 50, -1, 0), ("bottom", 70, 80, 0, -1)] as [(String, CGFloat, CGFloat, Int, Int)] {
            let edge = (0...2).compactMap { i in rep.colorAt(x: Int(x * k) - (dx < 0 ? 1 : 0) + dx * i, y: Int(y * k) - (dy < 0 ? 1 : 0) + dy * i)?.usingColorSpace(.sRGB)?.greenComponent }.min() ?? 1
            #expect(edge <= 0.94, "\(name): \(edge)")
        }
    }
    @Test func onlyMonitorHasTheGroundOfAForm() throws {
        let text = try String(contentsOf: sources.appendingPathComponent("SettingsView.swift"), encoding: .utf8)
        let page = try #require(text.components(separatedBy: "struct MonitorTab").last?.components(separatedBy: "\n}\n").first)
        #expect(page.contains(".environment(\\.plateSurface, .grouped)"))
    }
}
