// PlateShadow.swift: the soft shadow around a card, as one small picture that is stretched to the card's size.
//
// SwiftUI's own `.shadow(.drop(…))` on a fill looks the same, but it is drawn with Metal, like a Canvas: the first card on
// screen cost about 260 MB of graphics memory for some seconds (measured on macOS 27.3). This picture is
// 70 to 100 points wide, is painted once for each kind and lies only outside the card, so that nothing shows through it.
// A card lower or narrower than 40 points gets one of its own size.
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
    }
    /// A side this long or longer has a straight middle that can be stretched. A shorter one gets a picture of its own length.
    static let bend: CGFloat = 40
    /// The size of the card in the picture, whole points.
    struct Cut: Hashable {
        let kind: Kind, width: CGFloat, height: CGFloat
        init(_ kind: Kind, _ size: CGSize) {
            func side(_ d: CGFloat) -> CGFloat { d >= bend ? bend + 1 : max(d.rounded(.down), 1) }
            (self.kind, width, height) = (kind, side(size.width), side(size.height))
        }
    }
    let kind: Kind
    @MainActor private static var pictures: [Cut: NSImage] = [:]
    @MainActor private static func picture(_ cut: Cut) -> NSImage? {
        if let p = pictures[cut] { return p }
        let p = paint(cut); pictures[cut] = p; return p
    }

    var body: some View {
        GeometryReader { g in
            let cut = Cut(kind, g.size), room = kind.reach
            if g.size.width >= 1, g.size.height >= 1, let p = Self.picture(cut) {
                // All but one point in the middle keeps its shape.
                let x = room + (cut.width - 1) / 2, y = room + (cut.height - 1) / 2
                Image(nsImage: p).resizable(capInsets: EdgeInsets(top: y, leading: x, bottom: y, trailing: x), resizingMode: .stretch)
                    .frame(width: g.size.width + 2 * room, height: g.size.height + 2 * room).offset(x: -room, y: -room)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Painted at twice the size, for a screen with fine dots.
    static func paint(_ cut: Cut) -> NSImage? {
        let kind = cut.kind, room = kind.reach, size = CGSize(width: cut.width + 2 * room, height: cut.height + 2 * room), fine: CGFloat = 2, c = kind.cast
        guard let g = CGContext(data: nil, width: Int(size.width * fine), height: Int(size.height * fine), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        g.scaleBy(x: fine, y: fine)
        let card = RoundedRectangle(cornerRadius: LookSize.card, style: .continuous)
            .path(in: CGRect(x: room, y: room, width: cut.width, height: cut.height)).cgPath
        // Only outside the card, and the black card that throws the shadow stands beside the picture: at the edge it would leave a dark line.
        g.addRect(CGRect(origin: .zero, size: size)); g.addPath(card); g.clip(using: .evenOdd)
        let away = size.width * 2
        // A shadow's offset and width are in dots here, whatever the scale, and up is positive.
        g.setShadow(offset: CGSize(width: (c.x + away) * fine, height: -c.y * fine), blur: c.radius * fine, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: c.strength))
        g.setFillColor(CGColor(gray: 0, alpha: 1)); g.translateBy(x: -away, y: 0); g.addPath(card); g.fillPath()
        return g.makeImage().map { NSImage(cgImage: $0, size: size) }
    }
}
