// PanelLook.swift: the new look of the menu-bar panel and the Settings window, made of the kit in Feel.swift.
//
// Everything here keeps the size and place it had before, so nothing people reach for moves. Without the new look (Off, or
// Increase Contrast) each part is the one from before. Nothing runs by itself: a part moves for a hand and comes to rest.
import SwiftUI
import AppKit

/// Kept outside the views, because the Command Line Tools have no @State.
@MainActor private final class Seat<Value: Equatable>: ObservableObject {
    @Published private(set) var value: Value
    init(_ v: Value) { value = v }
    func set(_ v: Value) { if v != value { value = v } }
}

// MARK: - headings

extension View {
    /// The title of a page, one style for all pages: rounded with the new look, never larger or higher than before.
    func pageHeading(_ font: ScaledFont) -> some View { modifier(PageHeading(font: font)) }
}
private struct PageHeading: ViewModifier {
    let font: ScaledFont
    @Environment(\.feelLook) private var look
    func body(content: Content) -> some View { content.scaledFont(look ? font.rounded() : font) }
}

// MARK: - PerfLimiter's own sign

/// The tile with the gauge at the top of the panel: with the new look a lit, rounded piece of enamel.
struct MarkTile: View {
    var size: CGFloat = 26
    @Environment(\.feelLook) private var look
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 7 / 26, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [Palette.cpu, Palette.gpu], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { if look { gloss(shape) } }
                .background { if look { shape.fill(.black.opacity(0.28)).offset(x: 0.5, y: 1.5) } }
                .frame(width: size, height: size)
            Image(systemName: "gauge.with.dots.needle.33percent").foregroundStyle(.white).scaledFont(.system(size: size / 2, weight: .semibold))
        }
        .accessibilityHidden(true)          // decoration
    }
    private func gloss(_ shape: RoundedRectangle) -> some View {
        shape.fill(LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0)], startPoint: .topLeading, endPoint: .center))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: max(0.75, size / 40)))
    }
}

// MARK: - the Settings list

/// The sign of a page on a clear bubble. The pointer anywhere on the row leans the bubble one point toward it and the sign
/// half a point away; the chosen page's bubble is a little larger. The name beside it and the row do not move.
struct PageLabel: View {
    let title: String, symbol: String, chosen: Bool
    init(page: SettingsPage, chosen: Bool) { title = page.title; symbol = page.symbol; self.chosen = chosen }
    init(title: String, symbol: String) { self.title = title; self.symbol = symbol; chosen = false }
    @Environment(\.feelLook) private var look
    @Environment(\.feelLevel) private var level
    // Held, not watched: only the bubble is worked out again for the pointer.
    @StateObject private var pointer = Unwatched(Seat(PointerPlace.away))
    var body: some View {
        if look {
            Label { Text(title) } icon: { PageBubble(symbol: symbol, chosen: chosen, pointer: pointer.value) }
                .labelStyle(PageLabelStyle())
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { if level == .full { PointerSensor { [pointer] in pointer.value.set($0) } } }
        } else { Label(title, systemImage: symbol) }
    }
}
private final class Unwatched<Value>: ObservableObject { let value: Value; init(_ v: Value) { value = v } }
/// The gap grows with the words. At the standard size the name stands where a list puts it.
private struct PageLabelStyle: LabelStyle {
    @Environment(\.textScale) private var textScale
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 8 * textScale) { configuration.icon; configuration.title } }
}
private struct PageBubble: View {
    let symbol: String, chosen: Bool
    @ObservedObject var pointer: Seat<PointerPlace>
    @Environment(\.feelLevel) private var level
    @Environment(\.colorScheme) private var scheme
    @Environment(\.textScale) private var textScale
    @Environment(\.backgroundProminence) private var prominence
    var body: some View {
        // On the accent colour of the chosen row macOS turns `.primary` white, so on the white bubble the sign has a colour of its own.
        let dark = scheme == .dark, p = level == .full ? pointer.value : .away, scale = min(textScale, PageSign.most), size = PageSign.bubble * scale
        let low = dark ? 0.06 : prominence == .increased ? 0.75 : 0.45
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [.white.opacity(dark ? 0.20 : 0.95), .white.opacity(low)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.45 : 1), .primary.opacity(0.14)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.75))
                .background(Circle().fill(.black.opacity(dark ? 0.30 : 0.12)).offset(x: 0.5, y: 1))
                .scaleEffect(chosen || p.inside ? 1.06 : 1)
                .offset(x: p.x * PageSign.bubbleTravel, y: p.y * PageSign.bubbleTravel)
            Image(systemName: symbol).font(.system(size: PageSign.points(symbol) * scale, weight: .medium))
                .foregroundStyle(dark ? AnyShapeStyle(.primary) : AnyShapeStyle(PageSign.onWhite))
                .offset(x: -p.x * PageSign.signTravel, y: -p.y * PageSign.signTravel)
        }
        .frame(width: size, height: size)
        .animation(level > .still ? Feel.lean.animation : nil, value: p)
        .animation(level > .still ? Feel.pop.animation : nil, value: chosen)
        .accessibilityHidden(true)
    }
}
/// Sizes of the page signs, in points at the standard text size.
@MainActor enum PageSign {
    static let bubble: CGFloat = 22, box = CGSize(width: 13, height: 12), bubbleTravel: CGFloat = 1, signTravel: CGFloat = 0.5
    /// The bubbles grow with the text up to here; the column has no room for more.
    static let most: CGFloat = 1.6
    static let onWhite = Color(.sRGB, red: 0.16, green: 0.16, blue: 0.17, opacity: 1)
    private static var known: [String: CGFloat] = [:]
    static func drawn(_ symbol: String, points: CGFloat) -> CGSize {
        let i = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: points, weight: .medium))
        return i.map { $0.alignmentRect.size } ?? .zero
    }
    /// 11 points, and less for a wide sign such as the battery, so that every sign keeps a margin in its bubble.
    static func points(_ symbol: String) -> CGFloat {
        if let p = known[symbol] { return p }
        let s = drawn(symbol, points: 11), p = s.width > 0 && s.height > 0 ? 11 * min(1, box.width / s.width, box.height / s.height) : 11
        known[symbol] = p
        return p
    }
}
