// PlateShadow.swift: the soft shadow around a card, as one small picture that is stretched to the card's size.
//
// SwiftUI's own `.shadow(.drop(…))` on a fill looks the same, but it is drawn with Metal, like a Canvas: the first card on
// screen cost about 260 MB of graphics memory for some seconds (measured on macOS 27.3, docs/overhead.md). This picture is
// 70 to 100 points wide, is painted once for each kind and lies only outside the card, so that nothing shows through it.
import SwiftUI
import AppKit

struct PlateShadow: View {
    enum Kind: CaseIterable {
        case restLight, restDark, raisedLight, raisedDark
        /// How far it spreads and where it falls. The strength holds the see-through ground of the card already.
        var cast: (radius: CGFloat, x: CGFloat, y: CGFloat, strength: CGFloat) {
            switch self {
            case .restLight: (6, 1, 3, 0.10 * 0.72)
            case .restDark: (6, 1, 3, 0.30 * 0.72)
            case .raisedLight: (12, 3, 7, 0.16 * 0.72)
            case .raisedDark: (12, 3, 7, 0.40 * 0.72)
            }
        }
        /// Room for it on every side of the card.
        var reach: CGFloat { cast.radius * 1.5 + max(cast.x, cast.y) + 2 }
        /// From the edge of the picture to where the card's side is straight. This much is never stretched.
        var cap: CGFloat { reach + 20 }
    }
    let kind: Kind
    @MainActor private static let pictures = Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0, paint($0)) })

    var body: some View {
        if let p = Self.pictures[kind] ?? nil {
            Image(nsImage: p).resizable(capInsets: EdgeInsets(top: kind.cap, leading: kind.cap, bottom: kind.cap, trailing: kind.cap), resizingMode: .stretch)
                .padding(-kind.reach).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    /// Painted at twice the size, for a screen with fine dots.
    static func paint(_ kind: Kind) -> NSImage? {
        let side = kind.cap * 2 + 4, fine: CGFloat = 2, c = kind.cast
        guard let g = CGContext(data: nil, width: Int(side * fine), height: Int(side * fine), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        g.scaleBy(x: fine, y: fine)
        let card = RoundedRectangle(cornerRadius: LookSize.card, style: .continuous)
            .path(in: CGRect(x: kind.reach, y: kind.reach, width: side - 2 * kind.reach, height: side - 2 * kind.reach)).cgPath
        // A shadow's offset and width are in dots here, whatever the scale, and up is positive.
        g.setShadow(offset: CGSize(width: c.x * fine, height: -c.y * fine), blur: c.radius * fine, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: c.strength))
        g.setFillColor(CGColor(gray: 0, alpha: 1)); g.addPath(card); g.fillPath()
        g.setShadow(offset: .zero, blur: 0, color: nil)
        g.setBlendMode(.clear); g.addPath(card); g.fillPath()
        return g.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) }
    }
}
