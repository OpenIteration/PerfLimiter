// LivelyLook.swift: the lively look: slim sliders with stars in them, a name for each level, and the switch for both.
//
// It keeps the rules of Feel.swift. The stars are small layers that Core Animation moves by itself. They twinkle once when a
// slider comes up or its level changes, and go on only while the pointer is on it or a hand holds it. At rest nothing is drawn.
// With Reduce Motion, in Low Power Mode and in a window that is not on screen nothing moves at all. With the lively look off,
// or with Increase Contrast, the slider of macOS is there as before.
import SwiftUI
import AppKit

private struct LivelyLookKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Set once per window by `appAccessibility`.
    var livelyLook: Bool {
        get { self[LivelyLookKey.self] }
        set { self[LivelyLookKey.self] = newValue }
    }
}

/// Settings → General → How PerfLimiter looks.
struct LivelyToggle: View {
    @ObservedObject var feel = FeelState.shared
    var body: some View {
        Toggle("Honeycomb and star sliders", isOn: $feel.lively)
            .help("The readings of the menu-bar window stand in a honeycomb, and the sliders have stars in them. Off: the cards and thin sliders from before. Nothing moves with Reduce Motion or in Low Power Mode, and Increase Contrast keeps the plain controls.")
            .disabled(!feel.wanted)
    }
}

// MARK: - the names of the levels

/// How strong a limit is, in one word. It says how much is taken away, never what the Mac gains from it.
enum LevelName {
    static func of(_ level: Int) -> String {
        switch level {
        case 100...: return "Free"
        case 80...: return "Light"
        case 50...: return "Balanced"
        case 30...: return "Strong"
        case 10...: return "Very strong"
        default: return "Strongest"
        }
    }
}

// MARK: - colours

/// The two ends of a filled track. The colour belongs to the place on the track, so a higher level shows more of the second one.
struct StarTint: Equatable {
    let from: UInt32, to: UInt32
    static let cpu = StarTint(from: 0x1f6bff, to: 0x8a3ffc), gpu = StarTint(from: 0x7b3ff2, to: 0xe0449a), both = StarTint(from: 0xf08a00, to: 0xe0447a)
    static let fan = StarTint(from: 0x0a9c8f, to: 0x2a7bff), budget = StarTint(from: 0xe88a00, to: 0xe2533a)
    static func cg(_ hex: UInt32) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1) }
    /// For the name of the level: the ends as they can be read on a light and on a dark window.
    func words(dark: Bool) -> LinearGradient {
        func mixed(_ hex: UInt32) -> Color {
            func part(_ s: UInt32) -> Double { let v = Double(hex >> s & 0xff) / 255; return dark ? v + (1 - v) * 0.45 : v * 0.72 }
            return Color(.sRGB, red: part(16), green: part(8), blue: part(0), opacity: 1)
        }
        return LinearGradient(colors: [mixed(from), mixed(to)], startPoint: .leading, endPoint: .trailing)
    }
}

// MARK: - sizes and places

enum StarSize {
    static let track: CGFloat = 10, knob: CGFloat = 16, height: CGFloat = 28
    /// Slim to look at, as easy to take as before: this much around the middle of the knob belongs to it.
    static let grab: CGFloat = 24
    /// The middle of the knob for a share of the way, and back again.
    static func x(share: Double, width: CGFloat) -> CGFloat { knob / 2 + CGFloat(min(1, max(0, share))) * max(0, width - knob) }
    static func share(x: CGFloat, width: CGFloat) -> Double { width > knob ? min(1, max(0, Double((x - knob / 2) / (width - knob)))) : 0 }
    /// The nearest step, counted from the lower end. Without a step the value stays as it is.
    static func value(share: Double, range: ClosedRange<Double>, step: Double?) -> Double {
        let raw = range.lowerBound + min(1, max(0, share)) * (range.upperBound - range.lowerBound)
        guard let step, step > 0 else { return raw }
        return min(range.upperBound, max(range.lowerBound, range.lowerBound + ((raw - range.lowerBound) / step).rounded() * step))
    }
}

/// Where the stars stand, as shares of the track. The same ones each time, so that a slider looks the same whenever it is drawn.
struct Star: Equatable {
    let x: CGFloat, y: CGFloat, size: CGFloat, large: Bool, delay: Double
    static let all: [Star] = {
        var seed: UInt64 = 0x9E37_79B9
        func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) }
        return (0..<26).map { i in
            let large = i % 5 == 2
            return Star(x: (CGFloat(i) + 0.2 + 0.6 * next()) / 26, y: 0.18 + 0.64 * next(), size: large ? 4 + 1.5 * next() : 1 + 0.6 * next(), large: large, delay: next())
        }
    }()
}

// MARK: - the slider

/// A slider of macOS in every way but its looks: VoiceOver, the arrow keys and the click go to a real `NSSlider`.
final class StarSliderView: NSSlider {
    var onChange: ((Double) -> Void)?, onHold: ((Bool) -> Void)?
    var step: Double?, name = "", spoken = ""
    /// How far an arrow key and VoiceOver go.
    var keyStep = 1.0
    /// Where so many steps from a place lead, for a track whose steps are not all of the same length.
    var keyed: ((Double, Double) -> Double)?
    var tint = StarTint.cpu { didSet { if tint != oldValue { paint() } } }
    /// Twinkling is allowed: the gate of Feel.swift.
    var moves = false { didSet { if moves != oldValue, !moves { rest() } } }
    /// The sign at the far end of the track, for a slider whose end means "no limit".
    var endSign: String? { didSet { if endSign != oldValue { paint() } } }

    private let groove = CALayer(), fill = CALayer(), colours = CAGradientLayer(), sheen = CAGradientLayer(), knob = CALayer(), sign = CALayer()
    private var stars: [CAShapeLayer] = []
    private(set) var held = false, hovered = false
    /// Where the hand has the knob. It follows the hand and goes to the nearest step when let go.
    private var handX: CGFloat?
    private var grip: CGFloat = 0, laid = CGSize.zero, shown: Double?

    override init(frame: NSRect) {
        super.init(frame: frame)
        cell = StarCell()
        isContinuous = true
        wantsLayer = true
        layer?.masksToBounds = false
        fill.masksToBounds = true
        fill.addSublayer(colours); fill.addSublayer(sheen)
        for s in Star.all {
            let l = CAShapeLayer()
            l.path = s.large ? Self.star(s.size) : CGPath(ellipseIn: CGRect(x: -s.size / 2, y: -s.size / 2, width: s.size, height: s.size), transform: nil)
            l.fillColor = CGColor(gray: 1, alpha: 1); l.opacity = Self.quiet(s)
            stars.append(l); fill.addSublayer(l)
        }
        knob.backgroundColor = CGColor(gray: 1, alpha: 1)
        knob.shadowColor = CGColor(gray: 0, alpha: 1); knob.shadowOpacity = 0.32; knob.shadowRadius = 1.75; knob.shadowOffset = CGSize(width: 0, height: 0.75)
        for l in [groove, sign, fill, knob] { layer?.addSublayer(l) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: StarSize.height) }
    /// Older versions of macOS keep room around the picture of their own slider. This one draws its own, in the room it asks for.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override var allowsVibrancy: Bool { false }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); paint() }
    override func layout() { super.layout(); if bounds.size != laid { laid = bounds.size; paint(); place(moving: false) } }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { twinkleOnce() } else { rest() } }

    static func quiet(_ s: Star) -> Float { s.large ? 0.75 : 0.5 }
    /// Four points with hollow sides.
    static func star(_ size: CGFloat) -> CGPath {
        let p = CGMutablePath(), r = size / 2, c = r * 0.16
        p.move(to: CGPoint(x: 0, y: -r))
        p.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: c, y: -c)); p.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: c, y: c))
        p.addQuadCurve(to: CGPoint(x: -r, y: 0), control: CGPoint(x: -c, y: c)); p.addQuadCurve(to: CGPoint(x: 0, y: -r), control: CGPoint(x: -c, y: -c))
        return p
    }

    // MARK: painting

    private func still(_ work: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); work(); CATransaction.commit() }
    private var share: Double { maxValue > minValue ? (doubleValue - minValue) / (maxValue - minValue) : 0 }

    /// Colours and everything that does not depend on the level.
    private func paint() {
        let w = bounds.width, dark = effectiveAppearance.isDark, scale = window?.backingScaleFactor ?? 2
        guard w > 0 else { return }
        let y = (bounds.height - StarSize.track) / 2
        still {
            groove.frame = CGRect(x: 0, y: y, width: w, height: StarSize.track); groove.cornerRadius = StarSize.track / 2
            groove.backgroundColor = CGColor(gray: dark ? 1 : 0, alpha: dark ? 0.12 : 0.07)
            groove.borderColor = CGColor(gray: dark ? 1 : 0, alpha: 0.08); groove.borderWidth = 0.5
            colours.frame = CGRect(x: 0, y: 0, width: w, height: StarSize.track)
            colours.startPoint = CGPoint(x: 0, y: 0.5); colours.endPoint = CGPoint(x: 1, y: 0.5)
            colours.colors = [StarTint.cg(tint.from), StarTint.cg(tint.to)]
            sheen.frame = colours.frame; sheen.colors = [CGColor(gray: 1, alpha: 0.26), CGColor(gray: 1, alpha: 0), CGColor(gray: 0, alpha: 0.10)]
            sheen.startPoint = CGPoint(x: 0.5, y: 0); sheen.endPoint = CGPoint(x: 0.5, y: 1)
            fill.cornerRadius = StarSize.track / 2
            for (l, s) in zip(stars, Star.all) { l.position = CGPoint(x: s.x * w, y: s.y * StarSize.track); l.contentsScale = scale }
            knob.bounds = CGRect(x: 0, y: 0, width: StarSize.knob, height: StarSize.knob); knob.cornerRadius = StarSize.knob / 2
            knob.shadowPath = CGPath(ellipseIn: knob.bounds, transform: nil)
            sign.contents = nil
            if let endSign, let image = NSImage(systemSymbolName: endSign, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 7.5, weight: .bold).applying(.init(hierarchicalColor: NSColor(white: dark ? 1 : 0, alpha: 0.5)))) {
                sign.contents = image.layerContents(forContentsScale: scale); sign.contentsScale = scale
                sign.frame = CGRect(x: w - StarSize.knob / 2 - image.size.width / 2, y: (bounds.height - image.size.height) / 2, width: image.size.width, height: image.size.height)
            }
        }
        place(moving: false)
    }

    /// The knob and the filled part. With a movement both run on the same spring, so that they stay together.
    private func place(moving: Bool) {
        let w = bounds.width
        guard w > 0 else { return }
        let x = handX ?? StarSize.x(share: share, width: w), y = (bounds.height - StarSize.track) / 2
        let from = (knob.presentation() ?? knob).position.x
        still {
            knob.position = CGPoint(x: x, y: bounds.height / 2)
            fill.anchorPoint = .zero; fill.position = CGPoint(x: 0, y: y)
            fill.bounds = CGRect(x: 0, y: 0, width: x + StarSize.track / 2, height: StarSize.track)
            fill.opacity = isEnabled ? 1 : 0.45
            knob.opacity = isEnabled ? 1 : 0.8
        }
        guard moving, moves, abs(from - x) > 0.5 else { return }
        func spring(_ key: String, _ a: CGFloat, _ b: CGFloat, on l: CALayer) {
            let s = CASpringAnimation(perceptualDuration: Feel.glide.duration, bounce: Feel.glide.bounce)
            s.keyPath = key; s.fromValue = a; s.toValue = b; s.duration = s.settlingDuration
            l.add(s, forKey: "place")
        }
        spring("position.x", from, x, on: knob)
        spring("bounds.size.width", from + StarSize.track / 2, x + StarSize.track / 2, on: fill)
    }

    // MARK: stars

    /// Each star goes up and comes back. `count`: how often. They end by themselves, or when the hand and the pointer are gone.
    private func twinkle(_ count: Float) {
        guard moves, window != nil else { return }
        for (l, s) in zip(stars, Star.all) {
            let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = Self.quiet(s); a.toValue = s.large ? 1 : 0.95
            let b = CABasicAnimation(keyPath: "transform.scale"); b.fromValue = 1; b.toValue = s.large ? 1.45 : 1.25
            let c = CABasicAnimation(keyPath: "position.x"); c.byValue = s.large ? 3 : 6
            let g = CAAnimationGroup(); g.animations = [a, b, c]; g.duration = 0.55 + 0.5 * s.delay
            g.beginTime = l.convertTime(CACurrentMediaTime(), from: nil) + 0.35 * s.delay
            g.autoreverses = true; g.repeatCount = count; g.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            l.add(g, forKey: "twinkle")
        }
    }
    func twinkleOnce() { if !held, !hovered { twinkle(1) } }
    private func attend() { if held || hovered { twinkle(.infinity) } else { rest() } }
    private func rest() { for l in stars { l.removeAnimation(forKey: "twinkle") } }
    /// For the tests: how many seconds the stars go on, 0 at rest and infinity while a hand or the pointer is there.
    var twinklesFor: Double {
        stars.compactMap { l in l.animation(forKey: "twinkle").map { $0.beginTime + $0.duration * 2 * Double($0.repeatCount) - l.convertTime(CACurrentMediaTime(), from: nil) } }.reduce(0, max)
    }
    var knobX: CGFloat { knob.position.x }

    // MARK: the hand

    override func mouseEntered(with e: NSEvent) { hovered = isEnabled; attend() }
    override func mouseExited(with e: NSEvent) { hovered = false; attend() }
    override func mouseDown(with e: NSEvent) {
        guard isEnabled else { return }
        let x = convert(e.locationInWindow, from: nil).x, k = knob.position.x
        grip = abs(x - k) <= StarSize.grab / 2 ? x - k : 0          // taken beside its middle the knob does not jump
        held = true; onHold?(true); attend(); swell(1.12)
        follow(x)
    }
    override func mouseDragged(with e: NSEvent) { if held { follow(convert(e.locationInWindow, from: nil).x) } }
    override func mouseUp(with e: NSEvent) { letGo() }
    private func letGo() {
        guard held else { return }
        held = false; handX = nil
        place(moving: true); swell(1); attend(); onHold?(false)
    }
    /// A slider that is taken away while it is held must not leave the hold behind.
    override func viewWillMove(toWindow w: NSWindow?) { super.viewWillMove(toWindow: w); if w == nil { letGo(); hovered = false } }

    private func follow(_ x: CGFloat) {
        let w = bounds.width, at = StarSize.x(share: StarSize.share(x: x - grip, width: w), width: w)
        let jump = abs(at - knob.position.x) > StarSize.grab          // a click far from the knob: it glides there
        handX = at
        set(StarSize.value(share: StarSize.share(x: at, width: w), range: minValue...max(minValue, maxValue), step: step), byHand: true)
        place(moving: jump)
    }
    private func swell(_ s: CGFloat) {
        let from = (knob.presentation() ?? knob).value(forKeyPath: "transform.scale") as? CGFloat ?? 1
        still { knob.transform = CATransform3DMakeScale(s, s, 1) }
        guard moves else { still { knob.transform = CATransform3DIdentity }; return }
        let a = CASpringAnimation(perceptualDuration: Feel.pop.duration, bounce: Feel.pop.bounce); a.keyPath = "transform.scale"
        a.fromValue = from; a.toValue = s; a.duration = a.settlingDuration
        knob.add(a, forKey: "swell")
    }

    /// The one way a value goes out: from the hand, a key or VoiceOver.
    private func set(_ v: Double, byHand: Bool = false) {
        guard v != doubleValue else { return }
        doubleValue = v; shown = v
        if byHand, step != nil { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default) }
        onChange?(v)
    }
    func go(_ steps: Double) {
        guard isEnabled else { return }
        set(min(maxValue, max(minValue, keyed?(doubleValue, steps) ?? doubleValue + steps * keyStep)))
        place(moving: true); twinkleOnce()
    }

    override func keyDown(with e: NSEvent) {
        switch e.specialKey {
        case .leftArrow, .downArrow: go(-1)
        case .rightArrow, .upArrow: go(1)
        case .home: go(-.greatestFiniteMagnitude)
        case .end: go(.greatestFiniteMagnitude)
        default: super.keyDown(with: e)
        }
    }
    override func accessibilityPerformIncrement() -> Bool { go(1); return true }
    override func accessibilityPerformDecrement() -> Bool { go(-1); return true }
    override func accessibilityLabel() -> String? { name }
    override func accessibilityValueDescription() -> String? { spoken }
    override var focusRingMaskBounds: NSRect { groove.frame }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: groove.frame, xRadius: StarSize.track / 2, yRadius: StarSize.track / 2).fill() }

    /// A new value from the app. While a hand holds the knob it stays with the hand.
    func show(_ v: Double, enabled: Bool) {
        let first = shown == nil, changed = shown != v
        shown = v
        if doubleValue != v { doubleValue = v }
        let turned = isEnabled != enabled
        if turned { isEnabled = enabled; if !enabled { hovered = false; letGo(); rest() } }
        guard changed || turned, handX == nil else { return }
        place(moving: !first && window != nil)
        if changed, !first { twinkleOnce() }
    }
}

/// Draws nothing: the layers are the picture. It is what VoiceOver meets, so it has the words and the steps of its slider.
private final class StarCell: NSSliderCell {
    private var slider: StarSliderView? { controlView as? StarSliderView }
    override func accessibilityLabel() -> String? { slider?.name }
    override func accessibilityValueDescription() -> String? { slider?.spoken }
    override func accessibilityPerformIncrement() -> Bool { slider?.accessibilityPerformIncrement() ?? false }
    override func accessibilityPerformDecrement() -> Bool { slider?.accessibilityPerformDecrement() ?? false }
    override func draw(withFrame f: NSRect, in v: NSView) {}
    override func drawInterior(withFrame f: NSRect, in v: NSView) {}
}

struct StarSlider: NSViewRepresentable {
    let label: String, spoken: String, value: Double, range: ClosedRange<Double>
    var step: Double? = nil, keyStep: Double, tint: StarTint, endSign: String? = nil
    var keyed: ((Double, Double) -> Double)? = nil
    var onHold: (Bool) -> Void = { _ in }
    let onChange: (Double) -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.feelLevel) private var level

    func makeNSView(context: Context) -> StarSliderView { let v = StarSliderView(frame: .zero); update(v); return v }
    func updateNSView(_ v: StarSliderView, context: Context) { update(v) }
    private func update(_ v: StarSliderView) {
        v.minValue = range.lowerBound; v.maxValue = range.upperBound
        v.step = step; v.keyStep = keyStep; v.keyed = keyed; v.tint = tint; v.endSign = endSign
        v.name = label; v.spoken = spoken
        v.onChange = onChange; v.onHold = onHold
        v.moves = level > .still
        v.show(min(range.upperBound, max(range.lowerBound, value)), enabled: enabled)
    }
    func sizeThatFits(_ p: ProposedViewSize, nsView: StarSliderView, context: Context) -> CGSize? { CGSize(width: max(60, p.width ?? 200), height: StarSize.height) }
}
