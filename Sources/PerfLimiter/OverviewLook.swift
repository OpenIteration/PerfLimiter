// OverviewLook.swift — the parts of the new look around readings and levels: bubbles behind signs, buttons made of words,
// the drop above a held slider and the bars of the cores.
//
// Every part is painted once and drawn again only with a new reading or while a hand moves something. With the new look
// off, or with Increase Contrast, none of them is there.
import SwiftUI

// MARK: - bubbles

/// A small lit bubble behind a sign. It lies in the free room around the sign, so that nothing beside it moves.
struct SignBubble: ViewModifier {
    /// The gap to the name does not grow with the text, so neither does the edge around the sign.
    static func size(scale: CGFloat) -> CGFloat { 11 * scale + 10 }
    let tint: Color
    @Environment(\.feelLook) private var look
    @Environment(\.textScale) private var textScale
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let size = Self.size(scale: textScale)
        content.background {
            if look {
                Circle().fill(RadialGradient(colors: [tint.opacity(0.10), tint.opacity(0.24)], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: size * 0.57))
                    .overlay(Circle().strokeBorder(Rim.light(dark: scheme == .dark), lineWidth: 1))
                    .frame(width: size, height: size)
            }
        }
    }
}

enum Rim {
    /// One lamp, at the upper left.
    static func light(dark: Bool) -> LinearGradient {
        LinearGradient(colors: [.white.opacity(dark ? 0.28 : 0.9), .white.opacity(0)], startPoint: .topLeading, endPoint: .center)
    }
}

extension View {
    func signBubble(_ tint: Color) -> some View { modifier(SignBubble(tint: tint)) }
    /// The panel's own sign and its state: a rim, and nothing without the new look.
    func rimmed<S: InsettableShape>(_ shape: S) -> some View { modifier(Rimmed(shape: shape)) }
}

private struct Rimmed<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.feelLook) private var look
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.overlay { if look { shape.strokeBorder(Rim.light(dark: scheme == .dark), lineWidth: 1).allowsHitTesting(false).accessibilityHidden(true) } }
    }
}

/// Swells once when `event` becomes something else, and then stands still. For plates only: words do not grow.
struct SwellsOnce<E: Equatable>: ViewModifier {
    let event: E
    @Environment(\.feelLevel) private var level
    @Environment(\.feelLook) private var look
    func body(content: Content) -> some View {
        if look, level > .still {
            content.phaseAnimator([1.0, 1.08], trigger: event) { plate, size in plate.scaleEffect(size) } animation: { size in
                size > 1 ? Feel.down : Feel.pop.animation
            }
        } else { content }
    }
}

// MARK: - buttons in a row of words

/// Whether the pointer is on a button. Kept by that button alone.
@MainActor private final class ButtonHover: ObservableObject { @Published var on = false }

private struct QuietPressedKey: EnvironmentKey { static let defaultValue = false }
private extension EnvironmentValues {
    var quietPressed: Bool {
        get { self[QuietPressedKey.self] }
        set { self[QuietPressedKey.self] = newValue }
    }
}
private struct GivesWay: ViewModifier {
    @Environment(\.quietPressed) private var pressed
    func body(content: Content) -> some View { content.scaleEffect(pressed ? Feel.iconPressed : CGSize(width: 1, height: 1)) }
}

/// Grows by at most one point on each side: between two plates in a row there are two points.
struct QuietSwell: GeometryEffect {
    static let most = 1.0
    /// 0 at rest, 1 pressed. A spring that passes its goal does not make the plate smaller than its words.
    var amount: Double
    var animatableData: Double { get { amount } set { amount = newValue } }
    static func scale(width: CGFloat) -> CGFloat { min(Feel.platePressed, 1 + 2 * most / max(width, 1)) }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let s = 1 + (Self.scale(width: size.width) - 1) * min(1, max(0, amount))
        return ProjectionTransform(CGAffineTransform(translationX: size.width / 2 * (1 - s), y: 0).scaledBy(x: s, y: 1))
    }
}

/// For buttons made of words only, which stand too close for a strong plate at rest. The plate comes up behind the words for
/// the pointer, for the keyboard and for a press, and gives way when pressed. The row takes the room it always had.
struct QuietBubbleStyle: ButtonStyle {
    /// How far the plate goes past the words. A click on it counts, and it stays clear of the next button's plate.
    static let outset = 3.0
    var resting = false
    func makeBody(configuration: Configuration) -> some View { Quiet(configuration: configuration, resting: resting) }

    private struct Quiet: View {
        let configuration: Configuration, resting: Bool
        @StateObject private var hover = ButtonHover()
        @Environment(\.feelLevel) private var level
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        var body: some View {
            let pressed = configuration.isPressed, moving = level > .still, lit = enabled && (hover.on || focused || pressed)
            configuration.label
                .environment(\.quietPressed, pressed && moving)
                .foregroundStyle(lit ? Color.primary : Ink.button)
                .modifier(QuietPlate(lit: lit, pressed: pressed, moving: moving, focused: focused, resting: resting && enabled) { [hover] in hover.on = $0 })
                .opacity(enabled ? 1 : 0.5)
                .animation(moving ? (pressed ? Feel.down : Feel.press.animation) : nil, value: pressed)
                .animation(moving ? Feel.leave : nil, value: lit)
        }
    }
}

/// The plate, the click area and the area that notices the pointer are one and the same, three points past the words. The
/// row does not count these points, so nothing in it moves.
struct QuietPlate: ViewModifier {
    let lit: Bool, pressed: Bool, moving: Bool
    /// A line in the accent colour for the keyboard, and a faint plate at rest for a button that stands beside a note.
    var focused = false, resting = false
    var onHover: (Bool) -> Void = { _ in }
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: LookSize.control, style: .continuous)
        content
            .padding(QuietBubbleStyle.outset)
            .background {
                shape.fill(.primary.opacity(pressed ? 0.16 : 0.08))
                    .overlay(shape.strokeBorder(focused ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.10)), lineWidth: focused ? 1.5 : 0.5))
                    .modifier(QuietSwell(amount: pressed && moving ? 1 : 0))
                    .opacity(lit ? 1 : resting ? 0.55 : 0)
            }
            .contentShape(Rectangle())
            .onHover(perform: onHover)
            .padding(-QuietBubbleStyle.outset)
    }
}

private struct QuietBubble: ViewModifier {
    let resting: Bool
    @Environment(\.feelLook) private var look
    func body(content: Content) -> some View {
        if look { content.buttonStyle(QuietBubbleStyle(resting: resting)) } else { content.foregroundStyle(Ink.button).buttonStyle(.borderless) }
    }
}
private struct EndsTheRow: ViewModifier {
    @Environment(\.feelLook) private var look
    func body(content: Content) -> some View { content.padding(.trailing, look ? QuietBubbleStyle.outset : 0) }
}
extension View {
    /// For the sign in a quiet button: it gives way when the button is pressed. Any label style and its gaps stay.
    func givesWay() -> some View { modifier(GivesWay()) }
    /// `resting`: a faint plate also at rest, for a button that stands beside a note.
    func quietBubble(resting: Bool = false) -> some View { modifier(QuietBubble(resting: resting)) }
    /// For a button whose plate is there at rest and that ends a row: the plate meets the margin, not the word.
    func endsTheRow() -> some View { modifier(EndsTheRow()) }
}

// MARK: - the drop above a slider that is held

/// Where the words and the slider of a level are, for the drop to keep clear of them.
struct LevelParts: PreferenceKey {
    enum Part { case sign, title, figure, slider }
    static let defaultValue: [Part: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Part: Anchor<CGRect>], nextValue: () -> [Part: Anchor<CGRect>]) { value.merge(nextValue()) { _, b in b } }
}
extension View {
    func levelPart(_ p: LevelParts.Part) -> some View { anchorPreference(key: LevelParts.self, value: .bounds) { [p: $0] } }
}

/// Whether the thumb of a slider is held, and whether the drop then stands right beside the figure. Kept by that slider alone.
@MainActor final class SliderHold: ObservableObject { @Published var held = false; @Published var beside = false }

enum DropPlace {
    static let size = CGSize(width: 40, height: 20)
    /// From the edge of a small slider to the middle of its thumb at the end (seen in pictures on macOS 27).
    static let thumb = 5.0
    /// Between the head and the name, and between the head and the figure, which gives way while the two are neighbours.
    static let afterTitle: CGFloat = 6, beforeFigure: CGFloat = 2
    /// From the lower edge of the head to the slider.
    static let neck: CGFloat = 5
    /// How far the head may stand from the thumb and still belong to it, at the standard text size.
    static let apart: CGFloat = 84
    /// The head says what the figure says. At the end these are words, and they need more room.
    static func words(level: Int) -> String { level >= 100 ? "No limit" : "\(level) %" }
    static func width(level: Int) -> CGFloat { level >= 100 ? 60 : size.width }
    /// The middle of the thumb, from the left edge of the slider.
    static func thumbX(level: Int, width: CGFloat) -> CGFloat {
        let share = CGFloat(min(100, max(0, level))) / 100, way: CGFloat = max(0, width - 2 * thumb)
        return thumb + share * way
    }
    /// Whether the head has room straight above the thumb: it never covers the name or the figure.
    static func fits(x: CGFloat, width: CGFloat, after title: CGFloat, before figure: CGFloat) -> Bool {
        x - width / 2 >= title + afterTitle && x + width / 2 <= figure - beforeFigure
    }
    /// The middle of the head. Near the ends it waits beside the word and its neck reaches to the thumb, so that one drop
    /// lasts for the whole hold. None where there is no room at all, or where the two would part too far.
    static func head(x: CGFloat, width: CGFloat, after title: CGFloat, before figure: CGFloat, apart: CGFloat = apart) -> CGFloat? {
        let low = title + afterTitle + width / 2, high = figure - beforeFigure - width / 2
        guard low <= high else { return nil }
        let middle = min(high, max(low, x))
        // The wider gap after the name does not count against it.
        return abs(x - middle) <= apart - (middle < x ? afterTitle - beforeFigure : 0) ? middle : nil
    }
    /// How far the root of the neck leans toward a thumb that is to one side, from -1 to 1.
    static func lean(aside: CGFloat) -> CGFloat { max(-1, min(1, aside / 12)) }
}

/// Head and neck in one outline. `aside`: how far to the right of the head's middle the thumb is.
struct DropShape: Shape {
    let aside: CGFloat
    func path(in r: CGRect) -> Path {
        let radius = r.height / 2, flat = r.width / 2 - radius, foot = CGPoint(x: r.midX + aside, y: r.maxY + DropPlace.neck)
        let lean = DropPlace.lean(aside: aside), root = r.maxY - 0.5
        var p = Path()
        if abs(aside) <= r.width / 2 {
            // The thumb is under the head: a short point.
            let x = r.midX + max(-flat, min(flat, aside))
            p.move(to: CGPoint(x: x - 5, y: root)); p.addLine(to: CGPoint(x: x + 5, y: root)); p.addLine(to: foot)
        } else {
            // It is beside it: a neck that leaves the round end and runs below the letters, two points high.
            let end = r.midX + lean * flat, low = foot.y - 2, gap = lean < 0 ? DropPlace.afterTitle : DropPlace.beforeFigure
            p.move(to: CGPoint(x: end, y: root))
            p.addLine(to: CGPoint(x: end + lean * radius * 0.5, y: r.midY + radius * 0.86))
            p.addQuadCurve(to: CGPoint(x: end + lean * (radius + gap), y: low), control: CGPoint(x: end + lean * radius * 0.8, y: low))
            p.addLine(to: CGPoint(x: foot.x, y: low))
            p.addQuadCurve(to: foot, control: CGPoint(x: foot.x + lean * 4, y: low))
            p.addLine(to: CGPoint(x: end + lean * radius, y: foot.y - 0.25))
            p.addQuadCurve(to: CGPoint(x: end, y: root), control: CGPoint(x: end + lean * 3, y: foot.y - 0.25))
        }
        p.closeSubpath()
        return Path(roundedRect: r, cornerRadius: radius).union(p)
    }
}

/// The chosen level in a drop above the thumb, while a hand holds it. It moves as one piece. A picture only: the slider,
/// its name and what it does are the same with and without it. The figure beside the slider fades while the head stands
/// right next to it, so that the level is not shown twice.
struct LevelDrop: View {
    let level: Int
    let tint: Color
    @ObservedObject var hold: SliderHold
    let parts: [LevelParts.Part: Anchor<CGRect>]
    @Environment(\.feelLook) private var look
    @Environment(\.feelLevel) private var feel
    @Environment(\.textScale) private var textScale
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if look, let title = parts[.title], let figure = parts[.figure], let slider = parts[.slider] {
            GeometryReader { g in
                let bar = g[slider], x = bar.minX + DropPlace.thumbX(level: level, width: bar.width), moving = feel > .still
                let width = DropPlace.width(level: level) * textScale, height = DropPlace.size.height * textScale, end = g[figure].minX
                let middle = DropPlace.head(x: x, width: width, after: g[title].maxX, before: end, apart: DropPlace.apart * textScale), at = middle ?? x
                let shown = hold.held && middle != nil, beside = middle.map { $0 + width / 2 + 8 > end } ?? false
                head(width: width, height: height, aside: x - at)
                    .position(x: at, y: bar.minY - DropPlace.neck - height / 2)
                    // Never past its goal: the neck stays at the thumb.
                    .animation(moving ? Feel.calm.animation : nil, value: level)
                    .scaleEffect(hold.held ? 1 : Feel.arriveFrom, anchor: UnitPoint(x: x / max(g.size.width, 1), y: bar.minY / max(g.size.height, 1)))
                    .opacity(shown ? 1 : 0)
                    .animation(moving ? (shown ? Feel.pop.animation : Feel.leave) : nil, value: shown)
                    .onChange(of: beside, initial: true) { [hold] _, new in if hold.beside != new { hold.beside = new } }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
    private func head(width: CGFloat, height: CGFloat, aside: CGFloat) -> some View {
        Text(DropPlace.words(level: level)).scaledFont(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(scheme == .dark ? Color.black : .white)          // on the word colours, which are light on dark and dark on light
            .lineLimit(1).frame(width: width, height: height)
            .background(DropShape(aside: aside).fill(tint))
            .background(Capsule().fill(tint).shadow(color: .black.opacity(0.30), radius: 1, y: 1))          // the neck has none: it would lie on the letters
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0)], startPoint: .topLeading, endPoint: .center), lineWidth: 1))
    }
}

// MARK: - cores

/// One core on the Monitor page. With the new look it stands in a groove as tall as full use, so that a low bar says how low.
struct CoreBar: View {
    let use: Double
    @Environment(\.feelLook) private var look
    var body: some View {
        let bar = RoundedRectangle(cornerRadius: look ? 3 : 2).fill(Palette.cpu.opacity(0.25 + 0.75 * use)).frame(height: max(3, 40 * use))
        Group {
            if look { RoundedRectangle(cornerRadius: 3).fill(.primary.opacity(0.06)).frame(height: 40).overlay(alignment: .bottom) { bar } } else { bar }
        }
        .accessibilityHidden(true)
    }
}
