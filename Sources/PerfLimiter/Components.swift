// Components.swift — small reusable views: sparkline, metric card, level slider, badges.
import SwiftUI
import AppKit
import PerfLimiterShared

enum Palette {
    static let cpu = color(0.25, 0.56, 1.0)
    static let gpu = color(0.73, 0.36, 0.98)
    static let ane = color(0.13, 0.75, 0.68)
    static let temp = color(1.0, 0.55, 0.2)
    static let limited = color(1.0, 0.62, 0.1)
    static let free = color(0.2, 0.78, 0.4)

    /// The usual colour, or with Increase Contrast a darker one on light and a lighter one on dark.
    private static func color(_ r: Double, _ g: Double, _ b: Double) -> Color {
        Color(nsColor: NSColor(name: nil) { look in
            let dark = look.isDark
            return NSColor(srgbRed: shade(r, dark: dark), green: shade(g, dark: dark), blue: shade(b, dark: dark), alpha: 1)
        })
    }
    static func shade(_ v: Double, dark: Bool) -> Double { !SystemLook.strongContrast ? v : dark ? v + (1 - v) * 0.35 : v * 0.6 }
}

// Plain shapes, not a Canvas: one Canvas anywhere in the app costs about 260 MB of graphics
// memory for as long as it is on screen (measured on an M4 Max, macOS 27.3).

/// The curve of a sparkline, open (the line) or closed down to the baseline (the area under it).
private struct SparkShape: Shape {
    var values: [Double]
    var top: Double
    var capacity: Int
    var closed: Bool
    func path(in r: CGRect) -> Path {
        guard values.count > 1 else { return Path() }
        let step = r.width / CGFloat(max(capacity - 1, 1))
        let x0 = r.minX + CGFloat(capacity - values.count) * step
        var p = Path()
        for (i, v) in values.enumerated() {
            let q = CGPoint(x: x0 + CGFloat(i) * step, y: r.maxY - CGFloat(min(v / top, 1)) * (r.height - 2) - 1)
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        if closed {
            p.addLine(to: CGPoint(x: x0 + CGFloat(values.count - 1) * step, y: r.maxY))
            p.addLine(to: CGPoint(x: x0, y: r.maxY))
            p.closeSubpath()
        }
        return p
    }
}

/// Where the curve ends.
private struct BeadShape: Shape {
    var value: Double
    func path(in r: CGRect) -> Path {
        let y = r.maxY - CGFloat(min(max(value, 0), 1)) * (r.height - 2) - 1
        return Path(ellipseIn: CGRect(x: r.maxX - 2.75, y: y - 2.75, width: 5.5, height: 5.5))
    }
}

private struct GuideShape: Shape {
    var fraction: Double
    func path(in r: CGRect) -> Path {
        let y = r.maxY - CGFloat(fraction) * (r.height - 2) - 1
        return Path { $0.move(to: CGPoint(x: r.minX, y: y)); $0.addLine(to: CGPoint(x: r.maxX, y: y)) }
    }
}

/// Area sparkline with a soft gradient fill. `maxValue` fixes the scale (e.g. 1 for usage).
struct Sparkline: View {
    var values: [Double]
    var color: Color
    var maxValue: Double? = nil
    var capacity: Int = 90
    var guide: Double? = nil      // optional horizontal guide (e.g. the GPU cap)
    var dashed = false            // the figures are estimates
    var bead = false              // the new look: a bead on the latest reading
    @Environment(\.feelLook) private var look

    var body: some View {
        let top = max(maxValue ?? (values.max() ?? 1), 0.0001) * (maxValue == nil ? 1.15 : 1)
        ZStack {
            if let g = guide, g > 0, g < top {
                GuideShape(fraction: g / top).stroke(Palette.limited.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            SparkShape(values: values, top: top, capacity: capacity, closed: true)
                .fill(LinearGradient(colors: [color.opacity(0.45), color.opacity(0.03)], startPoint: .top, endPoint: .bottom))
            SparkShape(values: values, top: top, capacity: capacity, closed: false)
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: dashed ? [4, 3] : []))
            if bead, look, let last = values.last, values.count > 1 {
                // Filled for a measured reading, a ring for an estimate, as the line is dashed for one.
                if dashed { BeadShape(value: last / top).stroke(color, lineWidth: 1.5) } else { BeadShape(value: last / top).fill(color) }
            }
        }
    }
}

/// The last minute of one app's CPU use, in a list row. Its height is at least one core, so a
/// quiet app does not look busy. The row's own words carry the figure for VoiceOver.
struct CPUSpark: View {
    var values: [Double]
    var body: some View {
        Group {
            if values.count >= 2 { Sparkline(values: values, color: Palette.cpu, maxValue: max(values.max() ?? 1, 1), capacity: max(values.count, 30)) }
            else { Color.clear }
        }
        .frame(width: 36, height: 12).accessibilityHidden(true)
    }
}

struct Card<Content: View>: View {
    /// The plate follows the pointer. Only for cards that are read: never around a control, a warning or a form.
    var depth = false
    @ViewBuilder var content: Content
    var body: some View { content.padding(10).background(CardPlate(depth: depth)) }
}

/// A card as wide as the panel, however short its words are, so that its edges stand in line with those above and below.
struct WideCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { Card { content.frame(maxWidth: .infinity, alignment: .leading) } }
}

/// A usage graph card: name, big percentage, sparkline, and a power line underneath.
struct MetricCard: View {
    var title: String
    var symbol: String
    var color: Color           // the graph
    var ink: Color? = nil      // the sign
    var usage: Double          // 0...1
    var history: [Double]
    var power: String
    var footnote: String? = nil
    var estimated = false      // the figures are estimates: a dashed line and a ring, as in Settings → Now
    var readOnly = false
    @Environment(\.textScale) private var textScale

    var body: some View {
        Card(depth: true) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: symbol).foregroundStyle(ink ?? color).scaledFont(.system(size: 11, weight: .semibold)).signBubble(color)
                    Text(title).scaledFont(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.muted)
                    if readOnly { Badge(text: "READ-ONLY", color: .gray) }
                    Spacer()
                    Text(power).scaledFont(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(Ink.muted)
                }
                HStack(alignment: .bottom, spacing: 10) {
                    Text("\(Int((usage * 100).rounded())) %")
                        .scaledFont(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                        .frame(width: 72 * textScale, alignment: .leading)
                    Sparkline(values: history, color: color, maxValue: 1, dashed: estimated, bead: true).frame(height: 34).accessibilityHidden(true)
                }
                if let footnote {
                    Text(footnote).foregroundStyle(Ink.muted)
                        .scaledFont(.system(size: 10)).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + (readOnly ? ", read only" : ""))
        .accessibilityValue("\(Int((usage * 100).rounded())) percent, \(power)" + (footnote.map { ", " + $0 } ?? ""))
    }
}

struct Badge: View {
    var text: String
    var color: Color
    var body: some View {
        Text(text)
            .scaledFont(.system(size: 8.5, weight: .bold))
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(.primary.opacity(0.75))         // coloured words on their own tint could not be read
    }
}

/// 0–100 % in 10 % steps, with a value label and tick marks.
struct LevelSlider: View {
    var title: String
    var symbol: String
    var color: Color           // the slider
    var ink: Color? = nil      // the sign and the figure
    var value: Int
    var subtitle: String
    var enabled: Bool
    var onChange: (Int) -> Void
    @StateObject var hold = SliderHold()
    @Environment(\.strongContrast) private var strong
    @Environment(\.feelLook) private var look
    @Environment(\.feelLevel) private var level
    @Environment(\.livelyLook) private var lively
    @Environment(\.colorScheme) private var scheme

    var body: some View { if lively { stars } else { plain } }

    private var figure: String { value >= 100 ? "No limit" : "\(value) %" }
    private var spoken: String { value >= 100 ? "No limit" : "\(value) percent" }
    /// The thick slider: the name of the level stands above it and changes while the knob moves.
    private var stars: some View {
        let tint: StarTint = title == "GPU" ? .gpu : title == "CPU" ? .cpu : .both
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(ink ?? color).signColumn().signBubble(color)
                Text(title).scaledFont(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
                Spacer(minLength: 4)
                Text(LevelName.of(value)).scaledFont(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(tint.words(dark: scheme == .dark))
                    .lineLimit(1).fixedSize()          // a smallest size would shrink it in a low row, although there is room
                    .id(LevelName.of(value)).transition(level > .still ? .scale(scale: Feel.arriveFrom).combined(with: .opacity) : .identity)
                    .accessibilityHidden(true)          // the figure and the slider say it
                Spacer(minLength: 4)
                Text(figure).scaledFont(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(value >= 100 ? Ink.muted : ink ?? color)
                    .contentTransition(.numericText()).lineLimit(1).fixedSize()
            }
            .animation(level > .still ? Feel.pop.animation : nil, value: value)
            StarSlider(label: "\(title) limit", spoken: spoken, value: Double(value), range: 0...100, step: 10, keyStep: 10, tint: tint, endSign: "infinity") { onChange(Int($0.rounded())) }
                .disabled(!enabled)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(subtitle).scaledFont(.system(size: 10)).foregroundStyle(Ink.muted)
                Spacer(minLength: 0)
                if value < 100, enabled {
                    Button { onChange(100) } label: { Image(systemName: "arrow.counterclockwise").scaledFont(.system(size: 10, weight: .semibold)).givesWay() }
                        .quietBubble().help("Back to no limit").accessibilityLabel("\(title): back to no limit")
                }
            }
        }
        .opacity(enabled ? 1 : strong ? 0.8 : 0.55)
    }

    private var plain: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(ink ?? color).levelPart(.sign).signColumn().signBubble(color)
                Text(title).scaledFont(.system(size: 12, weight: .medium)).levelPart(.title)
                Spacer()
                Text(value >= 100 ? "No limit" : "\(value) %")
                    .scaledFont(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(value >= 100 ? Ink.muted : ink ?? color)
                    .contentTransition(.numericText())
                    .animation(.spring(duration: 0.2), value: value)
                    // While the drop waits right beside it, it says the same. The room it takes stays, and the slider speaks the level.
                    .opacity(look && hold.held && hold.beside ? 0 : 1)
                    .animation(level > .still ? Feel.leave : nil, value: hold.held && hold.beside)
                    .levelPart(.figure)
            }
            Slider(value: Binding(get: { Double(value) }, set: { onChange(Int($0.rounded())) }), in: 0...100, step: 10, onEditingChanged: { [hold] in hold.held = $0 })
                .controlSize(.small)
                .tint(color)
                .disabled(!enabled)
                .accessibilityLabel("\(title) limit")
                .accessibilityValue(value >= 100 ? "No limit" : "\(value) percent")
                .levelPart(.slider)
            HStack {
                Text(subtitle).scaledFont(.system(size: 10)).foregroundStyle(Ink.muted)
                Spacer()
            }
        }
        .overlayPreferenceValue(LevelParts.self) { if enabled { LevelDrop(level: value, tint: ink ?? color, hold: hold, parts: $0) } }
        .opacity(enabled ? 1 : strong ? 0.8 : 0.55)
    }
}

/// Memory pressure beside the RAM figure. Above normal it changes shape, not only colour.
struct PressureMark: View {
    var level: Int
    var body: some View {
        let color: Color = level >= 4 ? .red : level >= 2 ? .orange : Ink.free
        let word = level >= 4 ? "critical" : level >= 2 ? "warning" : "normal"
        Group {
            if level >= 2 { Image(systemName: "exclamationmark.triangle.fill").scaledFont(.system(size: 8)) }
            else { Circle().frame(width: 6, height: 6) }
        }
        .foregroundStyle(color)
        .help("Memory pressure: \(word)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Memory pressure: \(word)")
    }
}

struct MechanismRow: View {
    var m: MechanismStatus
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // Filled or hollow as well as coloured, so it can be read without telling colours apart.
            Image(systemName: m.active ? "circle.fill" : "circle").scaledFont(.system(size: 6))
                .foregroundStyle(m.active ? Ink.limited : Ink.muted)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(m.title).scaledFont(.system(size: 11, weight: .medium))
                    switch m.kind {
                    case .real: Badge(text: "REAL", color: Palette.free)
                    case .approximate: Badge(text: "APPROX", color: Palette.limited)
                    case .readOnly: Badge(text: "N/A", color: .gray)
                    }
                }
                Text(m.detail).scaledFont(.system(size: 10)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(m.active ? "On" : "Off")
    }
}

extension Double {
    var watts: String { self >= 10 ? String.localizedStringWithFormat("%.0f W", self) : String.localizedStringWithFormat("%.1f W", self) }
    var mhz: String { self >= 1000 ? String.localizedStringWithFormat("%.2f GHz", self / 1000) : String.localizedStringWithFormat("%.0f MHz", self) }
}
