// What VoiceOver is told. The views sit in a window that is never put on screen.
import Testing
import SwiftUI
import AppKit
import PerfLimiterShared
@testable import PerfLimiter

struct Spoken { var role = "", label = "", value = "", said = "" }

@MainActor func spoken<V: View>(_ view: V, width: CGFloat = 320, height: CGFloat = 200) -> [Spoken] {
    let app = NSApplication.shared
    // SwiftUI builds the tree only when something says it will read it.
    for a in ["AXEnhancedUserInterface", "AXManualAccessibility"] { app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: a)) }
    let host = NSHostingView(rootView: view.frame(width: width))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    _ = host.accessibilityChildren()
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    var out: [Spoken] = []
    func walk(_ element: Any, _ depth: Int) {
        guard depth < 20, let e = element as? NSObject else { return }
        func text(_ name: String) -> String {
            let s = NSSelectorFromString(name)
            guard e.responds(to: s), let v = e.perform(s)?.takeUnretainedValue() else { return "" }
            return "\(v)"
        }
        out.append(Spoken(role: text("accessibilityRole"), label: text("accessibilityLabel"), value: text("accessibilityValue"), said: text("accessibilityValueDescription")))
        let children = NSSelectorFromString("accessibilityChildren")
        if e.responds(to: children), let list = e.perform(children)?.takeUnretainedValue() as? [Any] { for c in list { walk(c, depth + 1) } }
    }
    walk(host, 0)
    return out
}
@MainActor private func sliders<V: View>(_ view: V) -> [Spoken] { spoken(view).filter { $0.role == "AXSlider" } }

@MainActor @Suite struct SliderNames {
    @Test func theLevelSlidersSayWhichTheyAre() {
        let cpu = sliders(LevelSlider(title: "CPU", symbol: "cpu", color: .blue, value: 60, subtitle: "", enabled: true, onChange: { _ in }))
        #expect(cpu.map(\.label) == ["CPU limit"] && cpu.map(\.said) == ["60 percent"])
        let gpu = sliders(LevelSlider(title: "GPU", symbol: "cpu", color: .blue, value: 100, subtitle: "", enabled: true, onChange: { _ in }))
        #expect(gpu.map(\.label) == ["GPU limit"] && gpu.map(\.said) == ["No limit"])
    }
    @Test func theFanSlidersSayWhichTheyAre() {
        let fan = sliders(FanSlider(label: "Left fan speed", value: 3000, range: 1000...6000, onChange: { _ in }))
        #expect(fan.map(\.label) == ["Left fan speed"] && fan.map { $0.said.filter(\.isNumber) } == ["3000"])
    }
}

@MainActor @Suite struct StateWithoutColour {
    private func row(_ active: Bool) -> [Spoken] {
        spoken(MechanismRow(m: MechanismStatus(id: "x", title: "GPU power cap", kind: .real, available: true, active: active, detail: "Same words.")))
    }
    @Test func aMechanismSaysWhetherItIsOn() {
        #expect(row(true).contains { $0.value == "On" })
        #expect(row(false).contains { $0.value == "Off" })
    }
    @Test func memoryPressureHasWords() {
        for (level, word) in [(1, "normal"), (2, "warning"), (4, "critical")] {
            #expect(spoken(PressureMark(level: level)).contains { $0.label == "Memory pressure: \(word)" }, "\(level)")
        }
    }
}

/// The new look adds pictures. VoiceOver hears the same words in the same order, and every action still arrives.
@MainActor @Suite struct NewLookIsSilent {
    private let hold = { let h = SliderHold(); h.held = true; return h }()
    private func heard<V: View>(_ v: V, look: Bool) -> [String] {
        spoken(v.environment(\.feelLook, look).environment(\.feelLevel, look ? .full : .still)).dropFirst().filter { !$0.label.isEmpty || !$0.value.isEmpty }.map { "\($0.role)|\($0.label)|\($0.value)|\($0.said)" }
    }
    @Test func theSameIsSaid() {
        let slider = VStack { withDrop(LevelSlider(title: "CPU", symbol: "cpu", color: .blue, value: 50, subtitle: "Example", enabled: true, onChange: { _ in }), hold: hold) }
        #expect(heard(slider, look: true) == heard(slider, look: false) && !heard(slider, look: true).isEmpty)
        let pages = VStack { ForEach(SettingsPage.allCases) { PageLabel(page: $0, chosen: false) } }
        #expect(SettingsPage.allCases.allSatisfy { p in heard(pages, look: true).contains { $0.contains(p.title) } })
        #expect(heard(pages, look: true).count <= heard(pages, look: false).count, "no picture speaks")
        #expect(heard(MarkTile(), look: true).isEmpty)
    }
    @Test func aButtonOfWordsStaysAButtonAndTheSliderAnswersTheKeyboard() {
        var pressed = 0, chosen: [Int] = []
        let host = NSHostingView(rootView: VStack {
            Button("Release everything") { pressed += 1 }.quietBubble()
            withDrop(LevelSlider(title: "CPU", symbol: "cpu", color: .blue, value: 50, subtitle: "Example", enabled: true, onChange: { chosen.append($0) }), hold: hold)
        }.frame(width: 320, height: 80).environment(\.feelLook, true).environment(\.feelLevel, .full))
        for a in ["AXEnhancedUserInterface", "AXManualAccessibility"] { NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: a)) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        _ = host.accessibilityChildren(); RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        // SwiftUI's elements answer the messages without declaring the protocol.
        func act(_ o: NSObject, _ name: String) {
            let sel = NSSelectorFromString(name)
            guard o.responds(to: sel) else { return }
            typealias Call = @convention(c) (NSObject, Selector) -> Bool
            _ = unsafeBitCast(o.method(for: sel), to: Call.self)(o, sel)
        }
        func walk(_ e: Any, _ depth: Int = 0) {
            guard depth < 20, let o = e as? NSObject, o.responds(to: NSSelectorFromString("accessibilityRole")) else { return }
            let role = o.perform(NSSelectorFromString("accessibilityRole"))?.takeUnretainedValue() as? String
            if role == "AXButton" { act(o, "accessibilityPerformPress") }
            if role == "AXSlider" { act(o, "accessibilityPerformIncrement") }
            let children = NSSelectorFromString("accessibilityChildren")
            if o.responds(to: children), let list = o.perform(children)?.takeUnretainedValue() as? [Any] { list.forEach { walk($0, depth + 1) } }
        }
        walk(host)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        #expect(pressed == 1 && chosen == [60], "pressed \(pressed), chosen \(chosen)")
    }
}
