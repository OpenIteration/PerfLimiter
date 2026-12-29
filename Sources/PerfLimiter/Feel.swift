// Feel.swift — how PerfLimiter's own controls and cards move: springs, one gate, and depth that follows the pointer.
//
// The rules, so that it stays cheap: words, controls and click areas never move, only the plate behind them. Something
// moves only while a hand moves it, and Core Animation ends it by itself: no timer, no clock, no loop, no Canvas and no
// 3D view. A card reads the pointer only while its window has the keyboard and the gate says `full`; otherwise that part
// of the card does not exist. The figures are those of web/feel.json, which the website shares.
import SwiftUI
import AppKit

enum Feel {
    struct Spring: Equatable {
        let duration: Double, bounce: Double
        var animation: Animation { .spring(duration: duration, bounce: bounce) }
    }
    /// Letting go of a button.
    static let press = Spring(duration: 0.30, bounce: 0.50)
    /// Something small arrives.
    static let pop = Spring(duration: 0.34, bounce: 0.35)
    /// A selected plate or something large moves.
    static let glide = Spring(duration: 0.30, bounce: 0.18)
    /// A picture turns to the pointer.
    static let lean = Spring(duration: 0.45, bounce: 0.30)
    /// Plates and light. Never goes past its goal, so it is also the only one for a reading.
    static let calm = Spring(duration: 0.28, bounce: 0)

    static let down = Animation.easeOut(duration: 0.08)
    static let leave = Animation.easeOut(duration: 0.12)
    static let tiltDegrees = 2.0, perspective = 900.0, plateScale = 1.015, platePressed = 1.03, arriveFrom = 0.94
    static let iconPressed = CGSize(width: 1.10, height: 0.88)

    /// A plate grows by at most three points on each side, so that a wide card stays clear of the next one.
    static func plateScale(width: CGFloat) -> CGFloat {
        let most = CGFloat(plateScale), three: CGFloat = 1 + 6 / max(width, 1)
        return min(most, three)
    }
}

// MARK: - the gate

enum FeelLevel: Int, Comparable {
    /// Nothing moves; a state changes at once.
    case still
    /// Buttons give way and things arrive. No depth.
    case light
    case full
    static func < (a: FeelLevel, b: FeelLevel) -> Bool { a.rawValue < b.rawValue }
}

enum FeelGate {
    static func level(wanted: Bool, reduceMotion: Bool, saving: Bool, shown: Bool, strongContrast: Bool) -> FeelLevel {
        guard wanted, !reduceMotion, !saving, shown else { return .still }
        return strongContrast ? .light : .full
    }
    /// The new surfaces. Increase Contrast keeps its solid border, and Off keeps the cards from before.
    static func look(wanted: Bool, strongContrast: Bool) -> Bool { wanted && !strongContrast }
    /// The honeycomb and the star sliders are a part of the new surfaces with a switch of their own.
    static func lively(look: Bool, chosen: Bool) -> Bool { look && chosen }
}

/// What the gate asks besides the window: the switch in Settings and the two ways of saving power.
@MainActor final class FeelState: ObservableObject {
    static let shared = FeelState(saved: UserDefaults.standard.object(forKey: key) as? Bool,
                                  lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                  lively: UserDefaults.standard.object(forKey: livelyKey) as? Bool,
                                  save: { if !HelperClient.readOnly { UserDefaults.standard.set($0, forKey: key) } },
                                  saveLively: { if !HelperClient.readOnly { UserDefaults.standard.set($0, forKey: livelyKey) } })
    nonisolated static let key = "depthFollowsPointer", livelyKey = "livelyLook"

    @Published var wanted: Bool { didSet { if wanted != oldValue { store(wanted) } } }
    /// Honeycomb and star sliders, on unless they were switched off.
    @Published var lively: Bool { didSet { if lively != oldValue { storeLively(lively) } } }
    @Published private(set) var lowPower: Bool
    /// "Read less often on battery" is on, and the Mac runs on its battery.
    @Published private(set) var readingLess = false
    /// Low Power Mode counts whoever switched it on, PerfLimiter's own CPU limit included.
    var saving: Bool { lowPower || readingLess }

    private let store: (Bool) -> Void, storeLively: (Bool) -> Void
    private var token: NSObjectProtocol?

    init(saved: Bool?, lowPower: Bool, lively: Bool? = nil, save: @escaping (Bool) -> Void, saveLively: @escaping (Bool) -> Void = { _ in }) {
        wanted = saved ?? true
        self.lively = lively ?? true
        self.lowPower = lowPower
        store = save; storeLively = saveLively
        token = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.set(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled) }
        }
    }
    deinit { if let token { NotificationCenter.default.removeObserver(token) } }

    // Published only when something changed: a window is not worked out again for the same answer.
    func set(lowPower v: Bool) { if lowPower != v { lowPower = v } }
    func set(readingLess v: Bool) { if readingLess != v { readingLess = v } }
}

/// Settings → General → How PerfLimiter looks.
struct DepthToggle: View {
    @ObservedObject var feel = FeelState.shared
    var body: some View {
        Toggle("Depth that follows the pointer", isOn: $feel.wanted)
            .help("Cards stand a little higher and lean toward the pointer. They rest with Reduce Motion, with Increase Contrast, in Low Power Mode, and on battery with “Read less often on battery”. Off: the flat cards from before.")
    }
}

private struct FeelLevelKey: EnvironmentKey { static let defaultValue = FeelLevel.still }
private struct FeelLookKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Set once per window by `appAccessibility`. A view outside of it stays still.
    var feelLevel: FeelLevel {
        get { self[FeelLevelKey.self] }
        set { self[FeelLevelKey.self] = newValue }
    }
    var feelLook: Bool {
        get { self[FeelLookKey.self] }
        set { self[FeelLookKey.self] = newValue }
    }
}

// MARK: - the pointer

/// Where the pointer is on a card, from -1 to 1 each way, in twentieths. A tenth of a degree is the smallest turn, so a
/// hand that trembles changes nothing and nothing is drawn for it.
struct PointerPlace: Equatable {
    var x = 0.0, y = 0.0, inside = false
    static let away = PointerPlace()
    static func at(_ p: CGPoint, in size: CGSize) -> PointerPlace {
        guard size.width > 0, size.height > 0 else { return .away }
        func part(_ v: CGFloat, _ whole: CGFloat) -> Double { (min(1, max(-1, Double(v / whole) * 2 - 1)) * 20).rounded() / 20 }
        return PointerPlace(x: part(p.x, size.width), y: part(p.y, size.height), inside: true)
    }
}

/// Tells where the pointer is, and only when that changed. Clicks pass through it.
struct PointerSensor: NSViewRepresentable {
    let onChange: (PointerPlace) -> Void
    func makeNSView(context: Context) -> Tracker { let v = Tracker(); v.onChange = onChange; return v }
    func updateNSView(_ v: Tracker, context: Context) { v.onChange = onChange }

    final class Tracker: NSView {
        var onChange: ((PointerPlace) -> Void)?
        private(set) var last = PointerPlace.away
        private var token: NSObjectProtocol?

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Only in the window that has the keyboard: behind another one nothing asks for the pointer.
            // One area for good: .inVisibleRect follows the size and scrolling by itself.
            if trackingAreas.isEmpty { addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)) }
            if let token { NotificationCenter.default.removeObserver(token) }
            token = window.map { w in
                NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: w, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.take(.away) }
                }
            }
        }
        override func mouseEntered(with e: NSEvent) { take(.at(convert(e.locationInWindow, from: nil), in: bounds.size)) }
        override func mouseMoved(with e: NSEvent) { take(.at(convert(e.locationInWindow, from: nil), in: bounds.size)) }
        override func mouseExited(with e: NSEvent) { take(.away) }
        func take(_ p: PointerPlace) {
            guard p != last else { return }
            last = p
            onChange?(p)
        }
        deinit { if let token { NotificationCenter.default.removeObserver(token) } }
    }
}

// MARK: - buttons

/// The size of a pressed plate. Letting go swings past its goal, and a plate never gets smaller than its words.
struct PlateSwell: ViewModifier, Animatable {
    var scale: CGFloat
    var animatableData: CGFloat { get { scale } set { scale = newValue } }
    func body(content: Content) -> some View { content.scaleEffect(x: max(1, scale), y: 1) }
}

/// For the app's own buttons: the plate and the sign give way, the words and the click area stay. The action is the
/// button's own and runs as ever.
struct BubbleButtonStyle: ButtonStyle {
    var tint: Color? = nil
    func makeBody(configuration: Configuration) -> some View { Bubble(configuration: configuration, tint: tint) }

    private struct Bubble: View {
        let configuration: Configuration
        let tint: Color?
        @Environment(\.feelLevel) private var level
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            let pressed = configuration.isPressed, moving = level > .still
            configuration.label
                .labelStyle(BubbleLabelStyle(pressed: pressed && moving))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background {
                    RoundedRectangle(cornerRadius: LookSize.control, style: .continuous)
                        .fill(tint.map { AnyShapeStyle($0.opacity(pressed ? 0.28 : 0.18)) } ?? AnyShapeStyle(.primary.opacity(pressed ? 0.16 : 0.08)))
                        .modifier(PlateSwell(scale: pressed && moving ? Feel.platePressed : 1))
                }
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.5)
                .animation(moving ? (pressed ? Feel.down : Feel.press.animation) : nil, value: pressed)
        }
    }
}

private struct BubbleLabelStyle: LabelStyle {
    let pressed: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.scaleEffect(pressed ? Feel.iconPressed : CGSize(width: 1, height: 1))
            configuration.title
        }
    }
}

private struct BubbleButton<Before: PrimitiveButtonStyle>: ViewModifier {
    let tint: Color?, before: Before
    @Environment(\.feelLook) private var look
    func body(content: Content) -> some View {
        if look { content.buttonStyle(BubbleButtonStyle(tint: tint)) } else { content.buttonStyle(before) }
    }
}

private struct Arrives: ViewModifier {
    let from: UnitPoint, before: AnyTransition
    @Environment(\.feelLevel) private var level
    @Environment(\.feelLook) private var look
    func body(content: Content) -> some View {
        content.transition(!look ? before : level == .still ? .identity : .asymmetric(
            insertion: .scale(scale: Feel.arriveFrom, anchor: from).combined(with: .opacity).animation(Feel.pop.animation),
            removal: .opacity.animation(Feel.leave)))
    }
}

extension View {
    /// `before` is the style the button has without the new look.
    func bubbleButton<S: PrimitiveButtonStyle>(tint: Color? = nil, before: S) -> some View { modifier(BubbleButton(tint: tint, before: before)) }
    /// Grows out of the control that opened it. `before` is the transition without the new look.
    func arrives(from: UnitPoint, before: AnyTransition) -> some View { modifier(Arrives(from: from, before: before)) }
}
