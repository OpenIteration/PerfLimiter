// The lively look: star sliders and the honeycomb. Every view sits in a window that is never put on screen.
import Testing
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private extension View {
    func lively(_ on: Bool = true, _ level: FeelLevel = .full) -> some View { environment(\.feelLook, true).environment(\.livelyLook, on).environment(\.feelLevel, level) }
}
@MainActor private final class Case<V: View> {
    let host: NSHostingView<V>, window: NSWindow
    init(_ view: V, width: CGFloat = 312) {
        _ = NSApplication.shared
        host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: width, height: max(40, host.fittingSize.height))
        window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        settle(0.2)
    }
    func settle(_ s: Double) { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(s)) }
    var slider: StarSliderView? { find(host) }
    private func find(_ v: NSView) -> StarSliderView? { if let s = v as? StarSliderView { return s }; for c in v.subviews { if let s = find(c) { return s } }; return nil }
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat) {
        guard let s = slider else { return }
        let p = s.convert(NSPoint(x: x, y: s.bounds.midY), to: nil)
        let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        switch type { case .leftMouseDown: s.mouseDown(with: e); case .leftMouseDragged: s.mouseDragged(with: e); default: s.mouseUp(with: e) }
    }
}
@MainActor private func level(_ v: Int, enabled: Bool = true, _ change: @escaping (Int) -> Void = { _ in }) -> LevelSlider {
    LevelSlider(title: "CPU", symbol: "cpu", color: Palette.cpu, ink: Ink.cpu, value: v, subtitle: "Example", enabled: enabled, onChange: change)
}

@MainActor @Suite struct StarSliderTests {
    @Test func placesAndSharesAreTheSameThing() {
        for s in stride(from: 0.0, through: 1, by: 0.05) { #expect(abs(StarSize.share(x: StarSize.x(share: s, width: 312), width: 312) - s) < 1e-9) }
        #expect(StarSize.share(x: -50, width: 312) == 0 && StarSize.share(x: 900, width: 312) == 1 && StarSize.share(x: 5, width: 10) == 0)
        #expect(StarSize.value(share: 0.549, range: 0...100, step: 10) == 50 && StarSize.value(share: 0.551, range: 0...100, step: 10) == 60)
        #expect(StarSize.value(share: 1, range: 1200...5777, step: nil) == 5777 && StarSize.value(share: 1, range: 0...95, step: 10) == 95, "never past the end")
    }
    @Test func theHandMovesItInSteps() throws {
        var out: [Int] = []
        let c = Case(level(60) { out.append($0) }.lively()), s = try #require(c.slider)
        let w = s.bounds.width
        c.mouse(.leftMouseDown, StarSize.x(share: 0.6, width: w))
        #expect(out.isEmpty && s.held, "taking it changes nothing")
        for share in [0.62, 0.68, 0.71, 0.74] { c.mouse(.leftMouseDragged, StarSize.x(share: share, width: w)) }
        #expect(out == [70], "\(out)")
        #expect(abs(s.knobX - StarSize.x(share: 0.74, width: w)) < 0.5, "it follows the hand")
        c.mouse(.leftMouseDragged, w + 400)
        #expect(out == [70, 100])
        c.mouse(.leftMouseUp, w + 400)
        #expect(!s.held && abs(s.knobX - StarSize.x(share: 1, width: w)) < 0.5)
    }
    /// Taken at its edge the knob does not jump, and no level is changed.
    @Test func takenAtItsEdgeItStays() throws {
        var out: [Int] = []
        let c = Case(level(50) { out.append($0) }.lively()), s = try #require(c.slider), x = StarSize.x(share: 0.5, width: s.bounds.width)
        c.mouse(.leftMouseDown, x + 11); c.mouse(.leftMouseUp, x + 11)
        #expect(out.isEmpty && abs(s.knobX - x) < 0.5)
    }
    /// Slim to look at, with the room of before for the hand.
    @Test func slimButAsEasyToTake() throws {
        #expect(StarSize.track == 10 && StarSize.knob == 16 && StarSize.height == 28 && StarSize.grab == 24)
        #expect(Star.all.allSatisfy { ($0.large ? $0.size * 1.45 : $0.size * 1.25) <= StarSize.track }, "a star that twinkles stays in the track")
        for off in [-11.5, 11.5] as [CGFloat] {
            var out: [Int] = []
            let c = Case(level(50) { out.append($0) }.lively()), s = try #require(c.slider), x = StarSize.x(share: 0.5, width: s.bounds.width)
            #expect(s.bounds.height == 28)
            c.mouse(.leftMouseDown, x + off); #expect(s.held && abs(s.knobX - x) < 0.5)
            c.mouse(.leftMouseDragged, x + off + 6); #expect(abs(s.knobX - x - 6) < 0.5, "it goes on from where it was taken"); c.mouse(.leftMouseUp, x + off)
            #expect(out.isEmpty)
        }
        let c = Case(level(50).lively()), s = try #require(c.slider), x = StarSize.x(share: 0.5, width: s.bounds.width)
        c.mouse(.leftMouseDown, x + 20); #expect(abs(s.knobX - x - 20) < 0.5, "beside it the knob comes to the pointer"); c.mouse(.leftMouseUp, x + 20)
    }
    @Test func aClickBesideTheKnobGoesThere() throws {
        var out: [Int] = []
        let c = Case(level(90) { out.append($0) }.lively()), s = try #require(c.slider)
        c.mouse(.leftMouseDown, StarSize.x(share: 0.2, width: s.bounds.width)); c.mouse(.leftMouseUp, 0)
        #expect(out == [20])
    }
    @Test func switchedOffItTakesNothing() throws {
        var out: [Int] = []
        let c = Case(level(60, enabled: false) { out.append($0) }.lively()), s = try #require(c.slider)
        #expect(!s.isEnabled)
        c.mouse(.leftMouseDown, 5); c.mouse(.leftMouseDragged, 100); c.mouse(.leftMouseUp, 100); s.go(1)
        #expect(out.isEmpty && !s.held)
    }
    @Test func keysAndVoiceOverGoOneStep() throws {
        var out: [Int] = []
        let c = Case(level(60) { out.append($0) }.lively()), s = try #require(c.slider)
        _ = s.cell?.accessibilityPerformIncrement(); #expect(out == [70], "what VoiceOver meets is the cell")
        _ = s.accessibilityPerformDecrement(); #expect(out == [70, 60])
        s.go(-.greatestFiniteMagnitude); s.go(.greatestFiniteMagnitude); s.go(1)
        #expect(out == [70, 60, 0, 100], "the ends hold: \(out)")
    }
    /// The figure can be heard in both looks, and there is one slider with one name.
    @Test func theSameIsSaid() {
        for v in [0, 60, 100] {
            func said(_ on: Bool) -> [String] { spoken(level(v).lively(on)).filter { $0.role == "AXSlider" }.map { "\($0.label)|\($0.said)" } }
            #expect(said(true) == said(false) && said(true).count == 1, "\(v): \(said(true)) \(said(false))")
        }
        let fan = spoken(FanSlider(label: "Left fan speed", value: 3000, range: 1000...6000, onChange: { _ in }).lively()).filter { $0.role == "AXSlider" }
        #expect(fan.map(\.label) == ["Left fan speed"] && fan.map(\.said) == ["3000 rpm"])
    }
    /// Stars move for a hand and rest by themselves. With the gate closed they never move.
    @Test func theStarsComeToRest() throws {
        let c = Case(level(60).lively()), s = try #require(c.slider)
        #expect(s.twinklesFor > 0 && s.twinklesFor < 2.6, "the greeting ends by itself: \(s.twinklesFor)")
        c.mouse(.leftMouseDown, StarSize.x(share: 0.6, width: s.bounds.width)); #expect(s.twinklesFor == .infinity)
        c.mouse(.leftMouseUp, StarSize.x(share: 0.6, width: s.bounds.width)); #expect(s.twinklesFor == 0)
        let calm = Case(level(60).lively(true, .still)), q = try #require(calm.slider)
        calm.mouse(.leftMouseDown, 5); #expect(q.twinklesFor == 0); calm.mouse(.leftMouseUp, 5); #expect(q.twinklesFor == 0)
    }
    /// A window that closes under the hand must not leave the slider held.
    @Test func takenAwayWhileHeld() throws {
        let c = Case(level(60).lively()), s = try #require(c.slider)
        c.mouse(.leftMouseDown, 100); #expect(s.held)
        s.removeFromSuperview()
        #expect(!s.held && s.twinklesFor == 0)
    }
    /// The name of the slider, the name of the level and the figure stand in one row at every text size, none of them made smaller.
    @Test(arguments: TextSize.allCases) func theWordsHaveRoom(size: TextSize) {
        func wide(_ t: String, _ f: ScaledFont) -> CGFloat { NSHostingView(rootView: Text(t).scaledFont(f).fixedSize().environment(\.textScale, size.scale)).fittingSize.width }
        for v in stride(from: 0, through: 100, by: 10) {
            let words = wide("All compute", .system(size: 12, weight: .medium)) + wide(LevelName.of(v), .system(size: 14, weight: .bold, design: .rounded)) + wide(v == 100 ? "No limit" : "\(v) %", .system(size: 12, weight: .semibold))
            #expect(words + 24 * size.scale + 4 * 6 + 8 <= 360 * size.scale - 48, "\(v) at \(size.title): \(words)")
        }
    }
    @Test func withoutItTheSliderOfMacOSIsThere() { #expect(Case(level(60).lively(false)).slider == nil) }
}

@Suite struct LevelNameTests {
    @Test func everyStepHasAName() {
        let names = stride(from: 0, through: 100, by: 10).map(LevelName.of)
        #expect(names == ["Strongest", "Very strong", "Very strong", "Strong", "Strong", "Balanced", "Balanced", "Balanced", "Light", "Light", "Free"])
    }
    @MainActor @Test func theSwitchHasItsOwnGate() {
        #expect(FeelGate.lively(look: true, chosen: true) && !FeelGate.lively(look: false, chosen: true) && !FeelGate.lively(look: true, chosen: false))
        var kept: [Bool] = []
        let s = FeelState(saved: nil, lowPower: false, save: { _ in }, saveLively: { kept.append($0) })
        #expect(s.lively, "on unless it was switched off")
        s.lively = false; s.lively = false; s.lively = true
        #expect(kept == [false, true])
        #expect(!FeelState(saved: nil, lowPower: false, lively: false, save: { _ in }).lively)
    }
}

@Suite struct HoneyPlanTests {
    /// In Settings all cells stand side by side as soon as they have room, and in two rows otherwise.
    @Test func aWideRowNeedsRoom() {
        #expect(HoneyPlan(count: 8, width: 640, wide: true).rows == [8] && HoneyPlan(count: 8, width: 560, wide: true).rows == [4, 4] && HoneyPlan(count: 8, width: 640).rows == [4, 4])
        let p = HoneyPlan(count: 8, width: 640, wide: true); #expect(p.places.allSatisfy { $0.minX >= -0.01 && $0.maxX <= 640.01 && $0.width >= HoneyPlan.narrowest })
        // With larger text the cells grow, and stand in two rows where one has no room for them.
        #expect(HoneyPlan(count: 8, width: 640, wide: true, scale: 1.4).rows == [4, 4])
        #expect(HoneyPlan(count: 8, width: 1000, wide: true, scale: 1.4).cell.width >= HoneyPlan.narrowest * 1.4)
    }
    /// Every page says in one line what it is for, and no two say the same.
    @Test func everyPageHasItsLine() { #expect(Set(SettingsPage.allCases.map(\.purpose)).count == SettingsPage.allCases.count && SettingsPage.allCases.allSatisfy { $0.purpose.count < 60 }) }
    @Test(arguments: 0...9) func cellsNeverTouchAndStayInside(count: Int) {
        for width in [332.0, 465, 664] as [CGFloat] {
            let p = HoneyPlan(count: count, width: width)
            #expect(p.places.count == count && p.rows.reduce(0, +) == count && p.rows.count <= 2)
            for r in p.places { #expect(r.minX >= -0.01 && r.maxX <= width + 0.01 && r.minY >= 0 && r.maxY <= p.size.height + 0.01) }
            let shapes = p.places.map { HexShape(corner: 0).path(in: $0) }
            for i in shapes.indices { for j in shapes.indices where j > i {
                let both = p.places[i].intersection(p.places[j])
                guard !both.isNull else { continue }
                for x in stride(from: both.minX, through: both.maxX, by: 1) { for y in stride(from: both.minY, through: both.maxY, by: 1) {
                    #expect(!(shapes[i].contains(CGPoint(x: x, y: y)) && shapes[j].contains(CGPoint(x: x, y: y))), "\(count): \(i) and \(j)")
                } }
             } }
            if count > 0 { #expect(p.cell.width >= 58 * width / 332, "wide enough for a figure: \(p.cell.width)") }
        }
    }
    @Test func upToFourStandInOneRow() {
        #expect(HoneyPlan(count: 4, width: 332).rows == [4] && HoneyPlan(count: 7, width: 332).rows == [4, 3] && HoneyPlan(count: 8, width: 332).rows == [4, 4])
    }
}

private let folder = ProcessInfo.processInfo.environment["PERFLIMITER_PICTURES"]
@MainActor @Suite(.enabled(if: folder != nil)) struct LivelyPictures {
    @Test func sliders() {
        for dark in [true, false] {
            let all = VStack(spacing: 14) {
                ForEach([0, 20, 50, 80, 100], id: \.self) { level($0) }
                LevelSlider(title: "GPU", symbol: "square.stack.3d.up.fill", color: Palette.gpu, ink: Ink.gpu, value: 70, subtitle: "Example", enabled: true, onChange: { _ in })
                LevelSlider(title: "All compute", symbol: "link", color: Palette.limited, ink: Ink.limited, value: 60, subtitle: "Example", enabled: true, onChange: { _ in })
                FanSlider(label: "Fan", value: 3600, range: 1200...5777, onChange: { _ in })
                level(60, enabled: false)
            }.padding(20).lively()
            picture(all, "stars-\(dark ? "dark" : "light")", width: 352, dark: dark, pointer: .away)
        }
    }
}
