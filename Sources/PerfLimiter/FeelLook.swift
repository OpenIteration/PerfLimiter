// FeelLook.swift — colours for words, sizes, and the plate behind a card.
import SwiftUI
import AppKit

/// Corner radii. An inner radius is the outer one less the padding, never below 5.
enum LookSize { static let small: CGFloat = 5, control: CGFloat = 8, card: CGFloat = 12, cardBefore: CGFloat = 10 }

/// The metric colours for words and small signs. The graph colours of `Palette` are too pale for them: on a light window
/// they reach 1.7:1 to 3.0:1. These reach 4.5:1 there and on a dark one. They hold with the new look off, too.
enum Ink {
    struct Pair { let light: UInt32, dark: UInt32 }
    static let pairs: [String: Pair] = [
        "cpu": Pair(light: 0x1f66c7, dark: 0x6aa8ff), "gpu": Pair(light: 0x8a3fc4, dark: 0xc98aff), "ane": Pair(light: 0x0b7569, dark: 0x21bfad),
        "temp": Pair(light: 0xa84a0c, dark: 0xff8c33), "limited": Pair(light: 0x8a5a00, dark: 0xff9e1a), "free": Pair(light: 0x1d7a3e, dark: 0x33c766),
        // Notes, the smallest notes, and buttons made of words, which are a little stronger than a note beside them.
        "muted": Pair(light: 0x636366, dark: 0xaeaeb2), "faint": Pair(light: 0x6a6a6e, dark: 0xa7a7ab), "button": Pair(light: 0x3f3f44, dark: 0xd6d6db),
    ]
    static let faint = color("faint"), button = color("button")
    /// Words that warn. The system's orange reaches 2.3:1 on white, so it is left to signs and tints.
    static let warning = color("temp")
    static let cpu = color("cpu"), gpu = color("gpu"), ane = color("ane"), temp = color("temp"), limited = color("limited"), free = color("free")
    /// Small grey words. The grey of macOS reaches 3.9:1 on a white card. With Increase Contrast they are as strong as the rest.
    static let mutedPair = pairs["muted"]!
    static let muted = Color(nsColor: NSColor(name: nil) { look in
        if SystemLook.strongContrast { return .labelColor }
        let hex = look.isDark ? mutedPair.dark : mutedPair.light
        func part(_ shift: UInt32) -> Double { Double(hex >> shift & 0xff) / 255 }
        return NSColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
    })
    private static func color(_ name: String) -> Color {
        let p = pairs[name]!
        return Color(nsColor: NSColor(name: nil) { look in
            let hex = look.isDark ? p.dark : p.light
            func part(_ shift: UInt32) -> Double { Palette.shade(Double(hex >> shift & 0xff) / 255, dark: look.isDark) }
            return NSColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
        })
    }
}

extension NSAppearance {
    var isDark: Bool { [.darkAqua, .accessibilityHighContrastDarkAqua].contains(bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])) }
}

/// The plate behind the words of a card, lit from the upper left. With `depth` it turns up to two degrees to the pointer
/// while the gate is open, and the light in it follows. The words stand in front of it and do not move.
struct CardPlate: View {
    var depth = false
    @Environment(\.strongContrast) private var strong
    @Environment(\.feelLook) private var look
    @Environment(\.feelLevel) private var level

    var body: some View {
        if !look { before } else if depth, level == .full { LeaningPlate() } else { PlateSurface() }
    }
    /// The card as it was before the new look, and as Increase Contrast keeps it.
    private var before: some View {
        let shape = RoundedRectangle(cornerRadius: LookSize.cardBefore, style: .continuous)
        return shape.fill(.background.opacity(0.55))
            .overlay(shape.strokeBorder(strong ? AnyShapeStyle(.primary.opacity(0.7)) : AnyShapeStyle(.separator.opacity(0.6)), lineWidth: strong ? 1 : 0.5))
    }
}

/// What a card stands on. In Settings it has the ground of the groups on the other pages and rises only for the pointer.
enum PlateKind { case raised, grouped }
private struct PlateSurfaceKey: EnvironmentKey { static let defaultValue = PlateKind.raised }
extension EnvironmentValues {
    var plateSurface: PlateKind {
        get { self[PlateSurfaceKey.self] }
        set { self[PlateSurfaceKey.self] = newValue }
    }
}

/// Ground, rim and, for a raised one, a shadow. Painted once.
struct PlateSurface: View {
    /// The ground of a grouped form, over the window: #F7F7F7 on white and #252525 on #1E1E1E (measured in pictures on macOS 27).
    static let grouped = 0.037
    @Environment(\.colorScheme) private var scheme
    @Environment(\.plateSurface) private var kind
    @Environment(\.displayScale) private var displayScale
    /// Half a point, but never less than one dot: on a screen of scale 1 half a dot left the edges too pale to see.
    private var line: CGFloat { max(0.5, 1 / max(1, displayScale)) }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: LookSize.card, style: .continuous), dark = scheme == .dark
        let rim = shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.20 : 0.95), .white.opacity(0)], startPoint: .topLeading, endPoint: .center), lineWidth: 1)
        Group {
            if kind == .grouped { shape.fill(.primary.opacity(Self.grouped)) }
            else { shape.fill(.background.opacity(0.72)).background { PlateShadow(kind: dark ? .restDark : .restLight) } }
        }
        // On a light window the lit rim is white on white, so the line goes over it and all four edges can be seen.
        .overlay { if dark { shape.strokeBorder(.separator.opacity(0.6), lineWidth: line) } else { rim } }
        .overlay { if dark { rim } else { shape.strokeBorder(.black.opacity(0.14), lineWidth: line) } }
    }
}

/// Kept by the plate alone: when the pointer moves, neither the card's words nor the window is worked out again.
@MainActor private final class PointerSeat: ObservableObject { @Published var place = PointerPlace.away }

private struct LeaningPlate: View {
    @StateObject private var seat = PointerSeat()
    var body: some View {
        let place = seat.place
        GeometryReader { g in
            PlateSurface()
                .background { RaisedShadow().opacity(place.inside ? 1 : 0) }
                .overlay { PlateLight(place: place, size: g.size) }
                .modifier(PlateTilt(x: place.x, y: place.y, lift: place.inside ? 1 : 0))
                .animation(Feel.calm.animation, value: place)
        }
        .background(PointerSensor { [seat] in seat.place = $0 })
        .accessibilityHidden(true)
    }
}

/// The shadow of the raised plate, painted once and faded in.
private struct RaisedShadow: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        RoundedRectangle(cornerRadius: LookSize.card, style: .continuous)
            .fill(.background.opacity(0.72))
            .background { PlateShadow(kind: scheme == .dark ? .raisedDark : .raisedLight) }
    }
}

/// White on light, so that words on it get clearer; a little warm on dark.
private struct PlateLight: View {
    let place: PointerPlace, size: CGSize
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let tint = scheme == .dark ? LightTint.dark : LightTint.light
        Circle().fill(RadialGradient(colors: [tint, tint.opacity(0)], center: .center, startRadius: 0, endRadius: 77))
            .frame(width: 220, height: 220)
            .offset(x: place.x * size.width / 2, y: place.y * size.height / 2)
            .opacity(place.inside ? 1 : 0)
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: LookSize.card, style: .continuous))
    }
}
enum LightTint {
    static let darkStrength = 0.07
    static let light = Color.white.opacity(0.45), dark = Color(.sRGB, red: 228 / 255, green: 175 / 255, blue: 101 / 255, opacity: darkStrength)
}

/// The turn is worked out as a flat picture of a turned plate, without real depth: Core Animation sorts layers that have
/// depth, and the near half of a turned plate would come to lie over the words in front of it.
struct PlateTilt: GeometryEffect {
    var x: Double, y: Double, lift: Double
    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(x, AnimatablePair(y, lift)) }
        set { x = newValue.first; y = newValue.second.first; lift = newValue.second.second; PlateTilt.steps &+= 1 }
    }
    /// Steps of a movement so far, for the tests: it stands still when nothing moves.
    nonisolated(unsafe) static var steps = 0

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard x != 0 || y != 0 || lift != 0 else { return ProjectionTransform() }
        let turn = Feel.tiltDegrees * .pi / 180, grown = 1 + (Feel.plateScale(width: size.width) - 1) * lift
        var t = CATransform3DIdentity
        t.m34 = -1 / Feel.perspective
        t = CATransform3DRotate(t, -y * turn, 1, 0, 0)
        t = CATransform3DRotate(t, x * turn, 0, 1, 0)
        t = CATransform3DScale(t, grown, grown, 1)
        let toMiddle = ProjectionTransform(CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2))
        return toMiddle.concatenating(ProjectionTransform(t)).concatenating(ProjectionTransform(CGAffineTransform(translationX: size.width / 2, y: size.height / 2)))
    }
}
