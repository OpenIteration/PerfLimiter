// FanLook.swift — the parts of the new look that only the fan control and Sustained performance have: colours for their
// words, the bar beside a fan's speed, and the picture beside "Fans". Neither makes a row taller or moves a control.
//
// The picture never turns its blades: a turning fan would look like a reading. All of it is hidden from VoiceOver, since
// the words next to it say the same.
import SwiftUI
import AppKit
import PerfLimiterShared

/// Teal, red and amber for words. The system's teal and orange reach about 2:1 on a light window.
enum FanInk {
    static let pairs: [String: Ink.Pair] = ["fan": .init(light: 0x0b6f82, dark: 0x4fc6da), "warn": .init(light: 0xb3261e, dark: 0xff8a80)]
    static let fan = color("fan"), warn = color("warn")
    private static func color(_ name: String) -> Color {
        let p = pairs[name]!
        return Color(nsColor: NSColor(name: nil) { look in
            let hex = look.isDark ? p.dark : p.light
            func part(_ shift: UInt32) -> Double { Palette.shade(Double(hex >> shift & 0xff) / 255, dark: look.isDark) }
            return NSColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
        })
    }
}

// MARK: - how fast a fan turns

/// Measured speed as a share of the fan's own top speed, and a mark at a held speed. In whole hundredths, so the usual
/// small changes from second to second draw nothing. A new share is there at once, as in the graphs: nothing moves for a reading.
struct FanGauge: View {
    let share: Double, held: Double?
    @Environment(\.strongContrast) private var strong
    static let bar: CGFloat = 5, mark: CGFloat = 9

    init(actual: Double, held: Double?, top: Double) {
        func part(_ v: Double) -> Double { top > 0 ? (min(1, max(0, v / top)) * 100).rounded() / 100 : 0 }
        share = part(actual); self.held = held.map(part)
    }
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(strong ? 0.25 : 0.10))
                    Capsule().fill(FanInk.fan)
                        .offset(x: (share - 1) * g.size.width)
                }
                .frame(height: Self.bar).clipShape(Capsule())
                if let held {
                    // A gap in the colour of the window around it, so that it also stands out on the filled part.
                    Capsule().fill(.primary).frame(width: 2, height: Self.mark)
                        .background { Capsule().fill(Color(nsColor: .windowBackgroundColor)).padding(-1) }
                        .offset(x: min(g.size.width - 2, max(0, held * g.size.width - 1)))
                }
            }
            .frame(height: Self.mark)
        }
        .frame(width: 120, height: Self.mark)
        .accessibilityHidden(true)
    }
}

/// What one fan does, in words, with the bar before them on the same line. Where both do not fit the words stand alone.
struct FanReading: View {
    let fan: FanInfo
    @Environment(\.feelLook) private var look
    var body: some View {
        if look {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    FanGauge(actual: fan.actualRPM, held: fan.isManual ? fan.targetRPM : nil, top: fan.maxRPM)
                        .help("Measured speed as a share of this fan’s top speed, \(Int(fan.maxRPM).formatted()) rpm." + (fan.isManual ? " The mark is the held speed." : ""))
                    words.fixedSize()
                }
                words
            }
        } else { words }
    }
    private var words: some View {
        Text(fan.isManual ? "fixed at \(Int(fan.targetRPM).formatted()) rpm · now \(rpmText(fan.actualRPM))"
                          : "managed by macOS · now \(rpmText(fan.actualRPM))")
            .scaledFont(.callout.monospacedDigit()).foregroundStyle(Ink.muted)
    }
}

// MARK: - the chosen speed

/// A line around the chosen one of Lowest, Middle and Full, which can be seen without telling its hue. It takes no room.
struct ChosenLine: View {
    let chosen: Bool
    @Environment(\.feelLook) private var look
    var body: some View {
        if look, chosen {
            RoundedRectangle(cornerRadius: LookSize.control, style: .continuous).strokeBorder(FanInk.fan, lineWidth: 1.5)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

// MARK: - the picture

/// Nine views of the fan from -12 to 12 degrees, side by side in one file (art/chip_fan.py).
enum FanArt {
    static let views = 9
    static let file = Bundle.main.resourceURL?.appendingPathComponent("look/fan-strip.webp")
    @MainActor static let strip = file.flatMap(load)
    static func load(_ url: URL) -> NSImage? {
        guard let i = NSImage(contentsOf: url), let r = i.representations.first, r.pixelsWide == r.pixelsHigh * views else { return nil }
        return i
    }
    /// The view for a pointer place from -1 to 1; 0 is the middle one.
    static func view(_ x: Double) -> Int { min(views - 1, max(0, Int((x * 4).rounded()) + 4)) }
}

private struct FanStripKey: EnvironmentKey { static let defaultValue: NSImage? = nil }
extension EnvironmentValues {
    /// For tests, which run outside of the app and its resources.
    var fanStrip: NSImage? {
        get { self[FanStripKey.self] }
        set { self[FanStripKey.self] = newValue }
    }
}

/// "Fans" with the picture after it, which turns to the pointer while that is near. The word stays where it is without the
/// picture, and the picture hangs over the line, so that nothing below moves down.
struct FanHeading: View {
    var strip: NSImage? = FanArt.strip
    @Environment(\.fanStrip) private var given
    var body: some View { PictureHeading(title: "Fans", strip: given ?? strip) }
}

/// The title of a section with a small picture after it that turns to the pointer.
struct PictureHeading: View {
    let title: String, strip: NSImage?
    @Environment(\.feelLook) private var look
    @Environment(\.feelLevel) private var level
    var body: some View {
        if look, let strip {
            HStack(spacing: 8) {
                Text(title)
                Group { if level == .full { TurningFan(strip: strip) } else { FanView(strip: strip, x: 0) } }.frame(height: 0)
            }
        } else { Text(title) }
    }
}

@MainActor private final class FanSeat: ObservableObject { @Published var x = 0.0 }

private struct TurningFan: View {
    /// How far from the picture the pointer is still met, to either side.
    static let reach: CGFloat = 160
    let strip: NSImage
    @StateObject private var seat = FanSeat()
    var body: some View {
        FanView(strip: strip, x: seat.x)
            .animation(Feel.lean.animation, value: seat.x)
            // Wider than the picture, so it is met on the way to the settings, and with the same middle: a pointer on the
            // fan sees it from the front.
            .background { PointerSensor { [seat] in seat.x = $0.x }.frame(width: Self.reach * 2, height: 56) }
    }
}

struct FanView: View, Animatable {
    /// Large enough to count the blocks in an orb, and so far above the middle of the line that the group below stays free.
    static let side: CGFloat = 40, raised: CGFloat = 4
    let strip: NSImage
    var x: Double
    nonisolated var animatableData: Double { get { x } set { x = newValue } }
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let side = Self.side
        Image(nsImage: strip).resizable().interpolation(.high)
            .frame(width: side * CGFloat(FanArt.views), height: side)
            .offset(x: -side * CGFloat(FanArt.view(x)))
            .frame(width: side, height: side, alignment: .leading)
            .clipped()
            .background(alignment: .bottom) {
                // Fades out to every side before its frame ends.
                Rectangle().fill(EllipticalGradient(colors: [.black.opacity(scheme == .dark ? 0.45 : 0.22), .clear], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
                    .frame(width: 30, height: 6).offset(x: 1 - x, y: 0.5)
            }
            .offset(y: -Self.raised)
            .accessibilityHidden(true)
    }
}

// MARK: - the ground under a warning

/// Sets the warning apart from the card around it: a tint without a line, so that it does not press on the switch above.
/// It lies behind the words and takes no room.
struct WarningGround: View {
    @Environment(\.feelLook) private var look
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if look {
            RoundedRectangle(cornerRadius: LookSize.control, style: .continuous).fill(FanInk.warn.opacity(scheme == .dark ? 0.07 : 0.05))
        }
    }
}
