// TextSize.swift — PerfLimiter's own text size.
//
// macOS does not scale SwiftUI text with the system's text-size setting (checked: dynamicTypeSize
// changes nothing on the Mac), so the app carries its own choice. `scaledFont` takes the same
// expressions as `font`; at the standard size it gives exactly the same fonts.
import SwiftUI

enum TextSize: String, CaseIterable {
    case standard, large, larger, largest
    var scale: CGFloat { switch self { case .standard: 1; case .large: 1.15; case .larger: 1.3; case .largest: 2 } }
    var title: String { switch self { case .standard: "Standard"; case .large: "Large"; case .larger: "Larger"; case .largest: "200 %" } }
}

struct ScaledFont {
    private var size: CGFloat
    private var style: Font.TextStyle?
    private var weight: Font.Weight?
    private var design = Font.Design.default
    private var digits = false

    static func system(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> ScaledFont {
        ScaledFont(size: size, style: nil, weight: weight, design: design)
    }
    // The sizes macOS uses for these text styles.
    static let title = ScaledFont(size: 22, style: .title)
    static let title2 = ScaledFont(size: 17, style: .title2)
    static let title3 = ScaledFont(size: 15, style: .title3)
    static let headline = ScaledFont(size: 13, style: .headline)
    static let body = ScaledFont(size: 13, style: .body)
    static let callout = ScaledFont(size: 12, style: .callout)
    static let subheadline = ScaledFont(size: 11, style: .subheadline)
    static let footnote = ScaledFont(size: 10, style: .footnote)
    static let caption = ScaledFont(size: 10, style: .caption)
    static let caption2 = ScaledFont(size: 10, style: .caption2)

    func weight(_ w: Font.Weight) -> ScaledFont { var f = self; f.weight = w; return f }
    func rounded() -> ScaledFont { var f = self; f.design = .rounded; return f }
    func monospacedDigit() -> ScaledFont { var f = self; f.digits = true; return f }

    func font(scale: CGFloat) -> Font {
        var f: Font
        if scale == 1, let style {
            f = .system(style, design: design)
            if let weight { f = f.weight(weight) }
        } else {
            f = .system(size: size * scale, weight: weight ?? (style == .headline ? .bold : style == .caption2 ? .medium : .regular), design: design)
        }
        return digits ? f.monospacedDigit() : f
    }
}

private struct TextScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
    /// Also for widths that have text in them.
    var textScale: CGFloat {
        get { self[TextScaleKey.self] }
        set { self[TextScaleKey.self] = newValue }
    }
}

private struct ScaledFontModifier: ViewModifier {
    @Environment(\.textScale) private var scale
    let font: ScaledFont
    func body(content: Content) -> some View { content.font(font.font(scale: scale)) }
}

private struct SignColumn: ViewModifier {
    @Environment(\.textScale) private var scale
    func body(content: Content) -> some View { content.frame(width: 16 * scale + 4 * (scale - 1)) }
}

extension View {
    /// The column a row's sign stands in, as wide as the text is large and a little more, because the gap to the name does not grow.
    func signColumn() -> some View { modifier(SignColumn()) }
    func scaledFont(_ font: ScaledFont) -> some View { modifier(ScaledFontModifier(font: font)) }
}
