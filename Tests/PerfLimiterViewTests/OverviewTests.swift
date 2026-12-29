// The panel and Settings → Monitor in the new look: what is there, what stays the same, and that it comes to rest.
// Every view here sits in a window that is never put on screen.
import Testing
import SwiftUI
import AppKit
import PerfLimiterShared
@testable import PerfLimiter

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

@MainActor private final class Shelf<V: View> {
    let host: NSHostingView<V>, window: NSWindow
    init(_ view: V, dark: Bool = true, settle: Double = 0.2) {
        _ = NSApplication.shared
        host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = host.appearance
        window.contentView = host
        wait(settle)
    }
    func wait(_ s: Double) { pass(s, for: host) }
    var pixels: Data {
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return Data() }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.tiffRepresentation ?? Data()
    }
}
private let wave = (0..<90).map { 0.4 + 0.3 * sin(Double($0) / 9) }
@MainActor private func meter() -> some View {
    MetricCard(title: "CPU", symbol: "cpu", color: Palette.cpu, ink: Ink.cpu, usage: 0.42, history: wave, power: "6.1 W", footnote: "Example").frame(width: 332).padding(10)
}
@MainActor private func slider(_ level: Int = 60) -> LevelSlider {
    LevelSlider(title: "CPU", symbol: "cpu", color: Palette.cpu, ink: Ink.cpu, value: level, subtitle: "Example", enabled: true, onChange: { _ in })
}
private extension View {
    func feel(_ look: Bool, _ level: FeelLevel) -> some View { environment(\.feelLook, look).environment(\.feelLevel, level) }
}

@MainActor @Suite struct OverviewLayout {
    /// The new parts lie behind and between the words: with and without them everything takes the same room.
    @Test(arguments: [1.0, 1.4]) func nothingMovesAway(scale: Double) {
        func size<V: View>(_ v: V, _ on: Bool) -> CGSize { NSHostingView(rootView: v.feel(on, on ? .full : .still).environment(\.textScale, scale)).fittingSize }
        #expect(size(meter(), true) == size(meter(), false))
        #expect(size(slider().frame(width: 312), true) == size(slider().frame(width: 312), false))
        #expect(size(StatusPill(limiting: true), true) == size(StatusPill(limiting: true), false))
        let row = HStack { Button("Dashboard") {}; Button { } label: { Label("Settings…", systemImage: "gearshape") } }.quietBubble()
        #expect(size(row, true) == size(row, false))
        #expect(size(CoreBar(use: 1).frame(width: 12), true) == size(CoreBar(use: 1).frame(width: 12), false))
    }
    @Test func offHasNoneOfIt() {
        let row = { HStack { Button("Dashboard") {}; Button { } label: { Label("Settings…", systemImage: "gearshape") } }.padding(10) }
        #expect(Shelf(row().quietBubble().feel(false, .full)).pixels == Shelf(row().foregroundStyle(Ink.button).buttonStyle(.borderless)).pixels, "as before, in a grey that can be read")
        let sign = { Image(systemName: "cpu").padding(10) }
        #expect(Shelf(sign().signBubble(.red).feel(false, .full)).pixels == Shelf(sign()).pixels)
        #expect(Shelf(CoreBar(use: 0.3).frame(width: 12, height: 40, alignment: .bottom).feel(false, .full)).pixels
                == Shelf(RoundedRectangle(cornerRadius: 2).fill(Palette.cpu.opacity(0.25 + 0.75 * 0.3)).frame(height: 12).frame(width: 12, height: 40, alignment: .bottom)).pixels)
        let line = { (bead: Bool) in Sparkline(values: wave, color: .red, maxValue: 1, bead: bead).frame(width: 100, height: 34).padding(5) }
        #expect(Shelf(line(true).feel(false, .full)).pixels == Shelf(line(false)).pixels)
        #expect(Shelf(line(true).feel(true, .full)).pixels != Shelf(line(false)).pixels)
    }
    /// No reading, no bead: a single point is not a line, and none is not zero.
    @Test func aBeadNeedsReadings() {
        for few in [[], [0.5]] as [[Double]] {
            let line = { (bead: Bool) in Sparkline(values: few, color: .red, maxValue: 1, bead: bead).frame(width: 100, height: 34).padding(5).feel(true, .full) }
            #expect(Shelf(line(true)).pixels == Shelf(line(false)).pixels)
        }
    }
}

@MainActor @Suite struct DropTests {
    private typealias Parts = [LevelParts.Part: Anchor<CGRect>]
    private func held(_ level: Int, hold: SliderHold, look: Bool = true, feel: FeelLevel = .full) -> some View {
        withDrop(slider(level), hold: hold).frame(width: 312).padding(10).feel(look, feel)
    }
    @Test func theThumbIsWhereTheSliderHasIt() {
        #expect(DropPlace.thumbX(level: 0, width: 312) == 5 && DropPlace.thumbX(level: 100, width: 312) == 307 && DropPlace.thumbX(level: 50, width: 312) == 156)
        #expect(DropPlace.thumbX(level: 900, width: 312) == 307 && DropPlace.thumbX(level: 50, width: 4) == 5)
    }
    @Test func itNeverCoversTheWords() {
        #expect(DropPlace.fits(x: 156, width: 32, after: 50, before: 270))
        #expect(!DropPlace.fits(x: 60, width: 32, after: 50, before: 270), "the name")
        #expect(!DropPlace.fits(x: 262, width: 32, after: 50, before: 270), "the figure")
        #expect(DropPlace.lean(aside: 1000) == 1 && DropPlace.lean(aside: -1000) == -1 && DropPlace.lean(aside: 0) == 0)
    }
    @Test func isThereOnlyWhileTheThumbIsHeld() async throws {
        let hold = SliderHold()
        let stage = Shelf(held(60, hold: hold))
        let rest = stage.pixels
        hold.held = true
        await comes(stage.host, "it comes") { stage.pixels != rest }
        let shown = try await atRest(stage.host) { stage.pixels }
        #expect(shown != rest)
        stage.wait(0.6)
        #expect(stage.pixels == shown, "it stands still while the hand does")
        hold.held = false
        await comes(stage.host, "it goes") { stage.pixels != shown }
        let last = try await atRest(stage.host) { stage.pixels }
        #expect(last == rest, "nothing is left of it")
    }
    /// At the ends the drop waits beside the words: see `isPaintedClearOfTheWords`.
    @Test func notWithTheOldLook() {
        for level in [0, 60, 100] {
            let hold = SliderHold()
            let stage = Shelf(held(level, hold: hold, look: false))
            let rest = stage.pixels
            hold.held = true; stage.wait(0.5)
            #expect(stage.pixels == rest, "\(level)")
        }
    }
    /// Reduce Motion and saving power: the drop is there at once, without a spring.
    @Test func stillMeansAtOnce() {
        let hold = SliderHold()
        let stage = Shelf(held(60, hold: hold, feel: .still))
        hold.held = true; stage.wait(0.05)
        let first = stage.pixels
        stage.wait(0.6)
        #expect(stage.pixels == first)
    }
    @Test func theFigureInTheDropCanBeRead() {
        func light(_ hex: UInt32) -> Double {
            func part(_ s: UInt32) -> Double { let v = Double(hex >> s & 0xff) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        }
        for (name, p) in Ink.pairs {
            #expect(1.05 / (light(p.light) + 0.05) >= 4.5, "white on \(name)")
            #expect((light(p.dark) + 0.05) / 0.05 >= 4.5, "black on \(name)")
        }
    }
}

@MainActor @Suite struct PillTests {
    private final class State: ObservableObject { @Published var limiting = false }
    private struct Pill: View { @ObservedObject var s: State; var body: some View { StatusPill(limiting: s.limiting).frame(width: 120).feel(true, .full) } }
    @Test func swellsOnceAndRests() async throws {
        let s = State(), stage = Shelf(Pill(s: s)), free = stage.pixels
        s.limiting = true
        await comes(stage.host, "it changes") { stage.pixels != free }
        let rest = try await atRest(stage.host) { stage.pixels }
        stage.wait(0.8)
        #expect(stage.pixels == rest)
        #expect(rest == Shelf(StatusPill(limiting: true).frame(width: 120).feel(true, .still)).pixels, "the size it had")
    }
}

/// What was put right after the first look at the pictures.
private final class Frames { var all: [LevelParts.Part: CGRect] = [:] }
/// A slider with a second drop that a test can hold: a window that is never shown takes no drag.
@MainActor func withDrop(_ s: LevelSlider, hold: SliderHold) -> some View {
    s.overlayPreferenceValue(LevelParts.self) { LevelDrop(level: s.value, tint: s.ink ?? s.color, hold: hold, parts: $0) }
}
/// The slider as it is in the app, held by the test: here the figure gives way to the drop, too.
@MainActor func heldSlider(_ title: String, _ level: Int, hold: SliderHold) -> LevelSlider {
    LevelSlider(title: title, symbol: title == "CPU" ? "cpu" : "link", color: Palette.cpu, ink: Ink.cpu, value: level, subtitle: "Example", enabled: true, onChange: { _ in }, hold: hold)
}
@MainActor func measured(_ title: String, _ level: Int, _ size: TextSize) -> [LevelParts.Part: CGRect] {
    let frames = Frames()
    let view = LevelSlider(title: title, symbol: title == "CPU" ? "cpu" : "link", color: Palette.cpu, ink: Ink.cpu, value: level, subtitle: "Example", enabled: true, onChange: { _ in })
        .overlayPreferenceValue(LevelParts.self) { parts in GeometryReader { g in let _ = { frames.all = parts.mapValues { g[$0] } }(); Color.clear } }
        // The drop belongs to the thin slider. The thick one names its level instead, see LivelyTests.
        .frame(width: 360 * size.scale - 48).appAccessibility(size, feel: FeelState(saved: true, lowPower: false, lively: false, save: { _ in }))
    _ = Shelf(view, settle: 0.01)          // places are final after the first layout
    return frames.all
}
@MainActor @Suite struct DropAtEveryStep {
    /// The head keeps clear of the words and near the thumb, for the whole way. Measured in the real slider, at the width it has in the panel.
    @Test(arguments: TextSize.allCases) func standsBesideTheWordsNotOver(size: TextSize) throws {
        for title in ["CPU", "GPU", "All compute"] {
            var there: [Int] = []
            for level in stride(from: 0, through: 100, by: 10) {
                let f = measured(title, level, size)
                let name = try #require(f[.title]), figure = try #require(f[.figure]), bar = try #require(f[.slider])
                let x = bar.minX + DropPlace.thumbX(level: level, width: bar.width), width = DropPlace.size.width * size.scale
                let low = name.maxX + 2, high = figure.minX - 2
                guard let middle = DropPlace.head(x: x, width: width, after: name.maxX, before: figure.minX, apart: DropPlace.apart * size.scale) else {
                    #expect(x < low || x > high, "\(title) \(level): hidden though the thumb is between the words")
                    continue
                }
                there.append(level)
                #expect(middle - width / 2 >= low - 0.01 && middle + width / 2 <= high + 0.01, "\(title) \(level): over a word")
                #expect(abs(x - middle) <= DropPlace.apart * size.scale, "\(title) \(level): too far from the thumb")
                if DropPlace.fits(x: x, width: width, after: name.maxX, before: figure.minX) { #expect(x == middle, "\(title) \(level): not above the thumb") }
            }
            print("drop: \(title) at \(size.title): \(there)")
            #expect(there == Array(stride(from: there.first ?? 0, through: there.last ?? 0, by: 10)), "no gap in the middle")
            #expect(Set(there).isSuperset(of: title != "All compute" ? [0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100] : [10, 20, 30, 40, 50, 60, 70, 80, 90, 100]), "\(title) \(size): \(there)")
        }
    }
    /// The same in pictures: held, every level has a drop, and it paints nothing on the name or the figure.
    @Test(arguments: Array(stride(from: 0, through: 100, by: 10))) func isPaintedClearOfTheWords(level: Int) throws {
        func rep(_ held: Bool) throws -> NSBitmapImageRep {
            let hold = SliderHold(); hold.held = held
            let s = Shelf(withDrop(slider(level), hold: hold).frame(width: 312).feel(true, .still))
            return try #require(NSBitmapImageRep(data: s.pixels))
        }
        // The letters and the sign alone: the bubble behind the sign is ground, and the drop may lie on it.
        let bare = try #require(NSBitmapImageRep(data: Shelf(slider(level).frame(width: 312).feel(false, .still)).pixels)), ink = try #require(bare.bitmapData)
        let rest = try rep(false), held = try rep(true), scale = CGFloat(rest.pixelsWide) / 312
        let a = try #require(rest.bitmapData), b = try #require(held.bitmapData), step = rest.bitsPerPixel / 8
        try #require(rest.samplesPerPixel == 4 && !rest.bitmapFormat.contains(.alphaFirst) && rest.bitsPerSample == 8 && held.bytesPerRow == rest.bytesPerRow && bare.bytesPerRow == rest.bytesPerRow)
        let f = measured("CPU", level, .standard), name = try #require(f[.title]), figure = try #require(f[.figure]), bar = try #require(f[.slider])
        var painted = 0, onWords = 0
        for y in 0..<Int(bar.minY * scale) { for x in 0..<rest.pixelsWide {
            let p = y * rest.bytesPerRow + x * step
            guard (0..<4).contains(where: { a[p + $0] != b[p + $0] }) else { continue }
            painted += 1
            // Below the words is the thumb of the slider itself. Nothing on a letter, and in the height of the letters nothing beside them either.
            let letter = ink[p + 3] > 5 && CGFloat(y) / scale < name.maxY, at = CGFloat(x) / scale
            if letter || CGFloat(y) / scale < name.maxY - 3, at < name.maxX || at > figure.minX { onWords += 1 }
        } }
        #expect(painted > 200, "there is one: \(painted)")
        #expect(onWords == 0, "\(onWords) points on the words")
    }
    @Test func theHeadGivesWayOnlyAsFarAsTheThumb() {
        #expect(DropPlace.head(x: 156, width: 32, after: 50, before: 270) == 156)
        #expect(DropPlace.head(x: 60, width: 32, after: 50, before: 270) == 72, "six points after the name")
        #expect(DropPlace.head(x: 262, width: 32, after: 50, before: 270) == 252)
        #expect(DropPlace.head(x: 51, width: 32, after: 50, before: 270) == 72 && DropPlace.head(x: 269, width: 32, after: 50, before: 270) == 252)
        #expect(DropPlace.head(x: -13, width: 32, after: 50, before: 270) == nil && DropPlace.head(x: 333, width: 32, after: 50, before: 270) == nil, "too far to belong to it")
        #expect(DropPlace.head(x: 60, width: 32, after: 50, before: 80) == nil, "no room at all")
    }
}

@MainActor @Suite struct SignTests {
    @Test(arguments: TextSize.allCases) func signsDoNotRunIntoNames(size: TextSize) throws {
        for title in ["CPU", "All compute"] {
            let f = measured(title, 60, size)
            #expect(try #require(f[.sign]).maxX <= (try #require(f[.title])).minX)
        }
        // The other rows: the sign is centred in its column, and six points on is the name.
        for symbol in ["cpu", "link", "square.stack.3d.up.fill", "fanblades.fill", "brain", "memorychip.fill", "flame.fill", "sun.max.fill"] {
            let sign = NSHostingView(rootView: Image(systemName: symbol).font(.system(size: 13 * size.scale))).fittingSize.width
            let column = NSHostingView(rootView: Image(systemName: symbol).signColumn().environment(\.textScale, size.scale)).fittingSize.width
            #expect(abs(column - 16 * size.scale - 4 * (size.scale - 1)) < 1 && (sign - column) / 2 <= 3, "\(symbol) \(size): \(sign)")
        }
        for symbol in ["leaf", "tortoise", "square.stack.3d.up"] {
            let sign = NSHostingView(rootView: Image(systemName: symbol).font(.system(size: 9 * size.scale))).fittingSize.width
            #expect((sign - 16 * size.scale) / 2 <= 2, "\(symbol) \(size): \(sign)")
        }
    }
}

@MainActor @Suite struct EstimateTests {
    private func card(_ estimated: Bool) -> some View {
        MetricCard(title: "Neural Engine", symbol: "brain", color: Palette.ane, ink: Ink.ane, usage: 0.1, history: wave, power: "0.3 W", footnote: "Example", estimated: estimated).frame(width: 332).padding(10).feel(true, .still)
    }
    @Test func anEstimateDoesNotLookMeasured() throws {
        #expect(Shelf(card(true)).pixels != Shelf(card(false)).pixels)
        let line = { (dashed: Bool) in Sparkline(values: [0.5, 0.5], color: .red, maxValue: 1, capacity: 2, dashed: dashed, bead: true).frame(width: 40, height: 34).padding(5).feel(true, .full) }
        func middle(_ v: some View) throws -> CGFloat {
            let rep = try #require(NSBitmapImageRep(data: Shelf(v).pixels)), s = CGFloat(rep.pixelsWide) / 50
            return try #require(rep.colorAt(x: Int(45 * s), y: Int(22 * s))).alphaComponent
        }
        #expect(try middle(line(true)) < 0.5 && (try middle(line(false))) > 0.9, "a ring is open, a bead is filled")
        let panel = try String(contentsOf: root.appendingPathComponent("Sources/PerfLimiter/PopoverView.swift"), encoding: .utf8)
        #expect(panel.contains("footnote: \"Activity is estimated from power\", estimated: true"))
    }
}

@MainActor @Suite struct MutedWordsTests {
    private func light(_ c: NSColor) -> Double {
        func part(_ v: CGFloat) -> Double { v <= 0.04045 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
        return 0.2126 * part(c.redComponent) + 0.7152 * part(c.greenComponent) + 0.0722 * part(c.blueComponent)
    }
    private func hex(_ h: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 0xff) / 255, green: CGFloat(h >> 8 & 0xff) / 255, blue: CGFloat(h & 0xff) / 255, alpha: 1) }
    private func ratio(_ a: NSColor, _ b: NSColor) -> Double { let x = light(a), y = light(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
    @Test func canBeReadOnCardsAndWindows() throws {
        for ground in [0xffffff, 0xececec] as [UInt32] { #expect(ratio(hex(Ink.mutedPair.light), hex(ground)) >= 4.5) }
        // Also where the light of the pointer is strongest.
        let g = hex(0x323234), lamp = hex(0xe4af65), lit = try #require(g.blended(withFraction: LightTint.darkStrength, of: lamp))
        for ground in [hex(0x1e1e1e), g, lit] { #expect(ratio(hex(Ink.mutedPair.dark), ground) >= 4.5, "\(ratio(hex(Ink.mutedPair.dark), ground))") }
    }
    /// The parts of the panel and of Monitor, by file. Giving the grey once at the root would be shorter, but the system's
    /// checkboxes, buttons and slider tracks paint themselves with it, too.
    @Test func noGreyWordOfTheSurfaceWasForgotten() throws {
        let parts: [String: [String]] = [
            "PopoverView": ["PopoverView"],
            "Components": ["MetricCard", "MechanismRow"],
            "AppsViews": ["AppsSection", "WarningRow", "AppsAwareHeader"],
            "ConsentViews": ["ConsentRows"],
            "Onboarding": ["OnboardingCard", "StepCard", "ControlsStepCard", "OptimizeStepCard"],
            "WhatIsBusyViews": ["WhatIsBusyCard"],
            "QuickBudgetViews": ["QuickBudgetRow", "SeveralBudgetsButton", "BudgetPicker", "BudgetForm"],
            "Activation": ["ActivationCard"],
            "ProfilesViews": ["ProfileMenu"],
            "HistoryViews": ["ReminderBanner"],
            "MemoryCard": ["MemoryCard"],
            "SystemMemoryViews": ["SystemMemorySection"],
            "CPUPreviewViews": ["CPUPreviewRows"],
            "OverclockViews": ["OverclockRow"],
            "ExtraBrightness": ["ExtraBrightnessRow", "WarningLine"],
            "FanViews": ["FanPanelRow"],
            "GPUMemoryControl": ["GPUMemoryPanelRow"],
            "SettingsView": ["MonitorTab", "ClusterRows"],
        ]
        for (file, names) in parts {
            let text = try String(contentsOf: root.appendingPathComponent("Sources/PerfLimiter/\(file).swift"), encoding: .utf8)
            for name in names {
                let part = try #require(text.components(separatedBy: "struct \(name)").last?.components(separatedBy: "\n}\n").first, "\(name)")
                #expect(text.contains("struct \(name)") && !part.contains("foregroundStyle(.secondary)") && !part.contains("faintText()"), "\(name)")
            }
        }
    }
    @Test(arguments: [true, false]) func isTheColourItSays(dark: Bool) {
        let block = { (c: Color) in c.frame(width: 20, height: 20) }, p = dark ? Ink.mutedPair.dark : Ink.mutedPair.light
        if !SystemLook.strongContrast { #expect(Shelf(block(Ink.muted), dark: dark).pixels == Shelf(block(Color(nsColor: hex(p))), dark: dark).pixels) }
    }
}

@MainActor @Suite struct QuietButtonTests {
    @Test func twoPlatesNeverMeet() {
        for w in [20.0, 60, 110, 240] { #expect((QuietSwell.scale(width: w) - 1) * w / 2 <= QuietSwell.most + 0.001) }
        #expect(2 * QuietBubbleStyle.outset + QuietSwell.most < 8, "the gap between two buttons in a row")
        let s = QuietSwell(amount: -0.4).effectValue(size: CGSize(width: 100, height: 20))
        #expect(s == QuietSwell(amount: 0).effectValue(size: CGSize(width: 100, height: 20)), "never smaller than its words")
    }
    /// Both plates forced on, one of them pressed: there is ground between them, and the row is no wider for them. A window
    /// that is never shown takes no clicks, so the click area is checked by its place in the source: it is the plate's own frame.
    @Test func thereIsGroundBetweenThePlates() throws {
        let row = { (lit: Bool) in HStack(spacing: 8) { ForEach([true, false], id: \.self) { pressed in Color.clear.frame(width: 60, height: 14).modifier(QuietPlate(lit: lit, pressed: pressed, moving: true)) } } }
        #expect(NSHostingView(rootView: row(true)).fittingSize == CGSize(width: 128, height: 14))
        let rep = try #require(NSBitmapImageRep(data: Shelf(row(true).padding(10)).pixels)), scale = CGFloat(rep.pixelsWide) / 148
        func painted(_ x: CGFloat) -> Bool { (rep.colorAt(x: Int(x * scale), y: rep.pixelsHigh / 2)?.alphaComponent ?? 0) > 0.01 }
        #expect(painted(8) && painted(72) && painted(76) && painted(140), "both plates, past the words")
        #expect(!painted(74.25) && !painted(74.6), "the gap")
        let look = try String(contentsOf: root.appendingPathComponent("Sources/PerfLimiter/OverviewLook.swift"), encoding: .utf8)
        let plate = try #require(look.components(separatedBy: "struct QuietPlate").last?.components(separatedBy: "\n}\n").first)
        let order = [".padding(QuietBubbleStyle.outset)", ".contentShape(Rectangle())", ".onHover(", ".padding(-QuietBubbleStyle.outset)"].map { plate.range(of: $0)?.lowerBound }
        #expect(!order.contains(nil) && zip(order, order.dropFirst()).allSatisfy { $0! < $1! })
    }
    @Test func rowsKeepTheirHeight() {
        for row in [AnyView(Button { } label: { HStack(spacing: 2) { Text("All Apps"); Image(systemName: "chevron.right") } }), AnyView(Button("Release now") { }),
                    AnyView(Button { } label: { Label { Text("Settings…") } icon: { Image(systemName: "gearshape").givesWay() } })] {
            #expect(NSHostingView(rootView: row.quietBubble().feel(true, .full)).fittingSize == NSHostingView(rootView: row.buttonStyle(.borderless)).fittingSize)
        }
    }
}

@MainActor @Suite struct PillTurnTests {
    @Test func onlyALimitStartingOrEndingCounts() {
        let s = PillSwells()
        #expect(s.turn(limiting: false) == 0)
        #expect(s.turn(limiting: true) == 1 && s.turn(limiting: true) == 1, "Auto to Limited, once")
        #expect(s.turn(limiting: nil) == 1 && s.turn(limiting: false) == 1, "Unknown, and back to something else")
        #expect(s.turn(limiting: true) == 2)
    }
    private final class State: ObservableObject { @Published var limiting = true; @Published var unknown = false }
    private struct Pill: View { @ObservedObject var s: State; var body: some View { StatusPill(limiting: s.limiting, unknown: s.unknown).frame(width: 120, height: 40).feel(true, .full) } }
    /// Losing the helper changes the words at once: no picture in between.
    @Test func unknownComesAtOnce() {
        let s = State(), stage = Shelf(Pill(s: s)), limited = stage.pixels
        s.unknown = true; s.limiting = false
        var seen: Set<Data> = []
        for _ in 0..<12 { stage.wait(0.02); seen.insert(stage.pixels) }
        seen.remove(limited)
        #expect(seen == [Shelf(StatusPill(limiting: false, unknown: true).frame(width: 120, height: 40).feel(true, .still)).pixels])
    }
}

@Suite struct OverviewSource {
    @Test func nothingRunsByItself() throws {
        let text = try String(contentsOf: root.appendingPathComponent("Sources/PerfLimiter/OverviewLook.swift"), encoding: .utf8)
        for word in ["TimelineView", "Canvas", "repeatForever", "Timer", "CVDisplayLink", "SceneKit", "RealityKit", "Metal", ".blur(", "Material", "asyncAfter", "Task {", "addGlobalMonitor", "addLocalMonitor", "NSSound"] {
            #expect(!text.contains(word), "\(word)")
        }
        // Phases without a trigger would go round for ever.
        #expect(text.components(separatedBy: "phaseAnimator(").count == text.components(separatedBy: "trigger:").count)
    }
}

/// The whole panel and the whole Monitor page with made-up figures. Needs the environment of a picture run, in which the
/// app sends nothing; only the chip card and the memory breakdown show this Mac:
///   PERFLIMITER_PICTURES=<dir> PERFLIMITER_SNAPSHOT_DIR=<dir> PERFLIMITER_SNAPSHOT_ISOLATED=1 PERFLIMITER_APPS=example swift test --filter OverviewPictures
private let pictures = ProcessInfo.processInfo.environment["PERFLIMITER_PICTURES"] != nil && HelperClient.pictures && HelperClient.isolated
    && ProcessInfo.processInfo.environment["PERFLIMITER_APPS"] == "example"
@MainActor @Suite(.enabled(if: pictures)) struct OverviewPictures {
    private static func model() -> AppModel {
        let m = AppModel()
        var s = TelemetrySample()
        s.cpuUsage = 0.42; s.gpuUsage = 0.71; s.totalCores = 16; s.onlineCores = 16; s.cpuPowerW = 7.8; s.gpuPowerW = 21; s.socPowerW = 30; s.systemPowerW = 41; s.pClusterMHz = 2900; s.eClusterMHz = 1700
        s.gpuMHz = 1120; s.socTempC = 61; s.memUsedGB = 24; s.memTotalGB = 48; s.dramPowerW = 0.7; s.fanRPM = [2310, 2450]; s.batteryPercent = 0.8; s.onAC = true; s.aneActivity = 0.1; s.anePowerW = 0.3
        s.perCoreUsage = (0..<16).map { 0.5 + 0.45 * sin(Double($0) * 1.3) }
        m.sample = s
        for x in 0..<90 {
            let v = 0.42 + 0.2 * sin(Double(x) * 0.18) * cos(Double(x) * 0.05)
            m.cpuHistory.push(v); m.gpuHistory.push(min(1, v + 0.25)); m.aneHistory.push(0.1); m.cpuPowerHistory.push(v * 18); m.gpuPowerHistory.push(v * 40)
            m.tempHistory.push(55 + v * 14); m.memHistory.push(0.5); m.systemPowerHistory.push(20 + v * 40)
        }
        m.config = LimitConfig(); m.config.linked = false; m.config.cpuLevel = 60; m.config.gpuLevel = 80
        m.helperInstalled = true; m.helperReachable = true; m.helperOutdated = false; m.reminderText = nil; m.onboarding = nil
        m.helperStatus = HelperStatus(); m.textSize = .standard
        AppsExample.fill(m.apps, chosen: nil)
        return m
    }
    @Test func panel() {
        let m = Self.model(), feel = FeelState.shared
        for dark in [true, false] {
            let tone = dark ? "dark" : "light"
            for on in [true, false] { feel.wanted = on; picture(PopoverView().environmentObject(m), "overview-panel-\(on ? "new" : "off")-\(tone)", width: 360, dark: dark) }
            feel.wanted = true
            picture(PopoverView().environmentObject(m), "overview-panel-lean-\(tone)", width: 360, dark: dark, pointer: PointerPlace(x: 0.8, y: -0.6, inside: true))
            picture(HStack { ForEach(["Release everything", "Quit & restore"], id: \.self) { w in Text(w).foregroundStyle(Ink.muted).modifier(QuietPlate(lit: true, pressed: w.hasPrefix("R"), moving: true)) } }
                .padding(14), "plates-\(tone)", width: 300, dark: dark)
            let hold = SliderHold(); hold.held = true
            picture(VStack { ForEach([10, 50, 90, 100], id: \.self) { v in
                Card { heldSlider("CPU", v, hold: hold) } } }
                .padding(14).feel(true, .full), "drop-\(tone)", width: 360, dark: dark)
        }
        let pinned = m.panelChoice
        m.panelChoice.pin(.gpu, false); m.panelChoice.pin(.ane, true)
        for i in 0..<90 { m.aneHistory.push(0.3 + 0.25 * sin(Double(i) / 9)) }
        for dark in [true, false] { picture(PopoverView().environmentObject(m), "overview-panel-ane-\(dark ? "dark" : "light")", width: 360, dark: dark) }
        m.panelChoice = pinned
        m.helperInstalled = false; m.helperReachable = false
        picture(PopoverView().environmentObject(m), "overview-panel-no-helper", width: 360, dark: false)
        m.helperInstalled = true; m.helperReachable = true
        m.textSize = .largest
        picture(PopoverView().environmentObject(m), "overview-panel-largest", width: 360 * TextSize.largest.scale, dark: true)
        m.textSize = .standard
        func height(_ on: Bool) -> CGFloat { feel.wanted = on; return NSHostingView(rootView: PopoverView().environmentObject(m)).fittingSize.height }
        #expect(height(true) == height(false), "the panel is as tall as before")
        feel.wanted = true
    }
    @Test func monitor() {
        let m = Self.model(), feel = FeelState.shared
        for dark in [true, false] {
            let tone = dark ? "dark" : "light"
            for on in [true, false] {
                feel.wanted = on
                picture(MonitorTab().frame(height: 1500).environmentObject(m).appAccessibility(.standard), "monitor-\(on ? "new" : "off")-\(tone)", width: 640, dark: dark)
            }
            feel.wanted = true
            picture(MonitorTab().frame(height: 620).environmentObject(m).appAccessibility(.standard), "monitor-lean-\(tone)", width: 460, dark: dark, pointer: PointerPlace(x: -0.8, y: 0.6, inside: true))
        }
        #expect(m.sample.totalCores == 16)
    }
}
