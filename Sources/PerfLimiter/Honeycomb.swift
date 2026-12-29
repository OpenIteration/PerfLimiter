// Honeycomb.swift: the readings of the menu-bar window as a honeycomb of signs.
//
// A cell is the same button as the reading it stands for: a click opens the control behind it, its menu moves it or takes it
// out, and VoiceOver hears the reading in full. The filled part of a cell is the reading itself, or its last minute. Cells come
// up one after the other when the window opens and then stand still; the plate of one swells for the pointer, its words do not.
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared

struct HoneyCell: Identifiable {
    let reading: PanelReading, symbol: String, title: String, value: String
    var note = ""
    let color: Color, ink: Color
    /// How full the cell is, for a reading that has a highest value. None: only the sign and the figure.
    var share: Double? = nil
    /// The last readings, from 0 to 1. With two or more the filled part is their curve.
    var history: [Double] = []
    var estimated = false
    let spoken: String
    var name: String? = nil
    /// A fan has a wheel that turns as fast as the fan, in place of the sign.
    var fan: FanTurning? = nil, read: Date? = nil
    var id: PanelReading { reading }
}

extension HoneyCell {
    /// The pinned meters and the small readings in one honeycomb, in the order the person chose. Memory stands there once.
    @MainActor static func all(_ model: AppModel) -> [HoneyCell] {
        let s = model.sample, now = Date(), pinned = model.panelChoice.pinned
        func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }
        let gb = String.localizedStringWithFormat("%.0f / %.0f GB", s.memUsedGB, s.memTotalGB)
        func memory(_ r: PanelReading) -> HoneyCell {
            let share = s.memTotalGB > 0 ? s.memUsedGB / s.memTotalGB : 0, swap = s.swapUsedGB > 0.05 ? String.localizedStringWithFormat("swap %.1f GB", s.swapUsedGB) : "no swap in use"
            let word = s.memPressure >= 4 ? "critical" : s.memPressure >= 2 ? "warning" : "normal"
            return HoneyCell(reading: r, symbol: s.memPressure >= 2 ? "exclamationmark.triangle.fill" : "memorychip", title: "Memory", value: String.localizedStringWithFormat("%.0f GB", s.memUsedGB),
                             note: s.memPressure >= 2 ? word : "of \(Int(s.memTotalGB.rounded()))", color: s.memPressure >= 4 ? .red : s.memPressure >= 2 ? .orange : FanInk.fan, ink: s.memPressure >= 2 ? Ink.warning : FanInk.fan,
                             share: share, history: model.memHistory.values, spoken: "\(gb), \(swap), memory pressure \(word), using \(s.dramPowerW.watts)")
        }
        let meters = pinned.map { m -> HoneyCell in
            switch m {
            case .cpu:
                let w = ReadingText.watts(s.cpuPowerW, s.quality(of: .cpu, now: now))
                return HoneyCell(reading: .meter(m), symbol: "cpu", title: "CPU", value: percent(s.cpuUsage), note: w, color: Palette.cpu, ink: Ink.cpu, share: s.cpuUsage, history: model.cpuHistory.values,
                                 spoken: "\(percent(s.cpuUsage)), \(w), \(model.chip.fastCoreLetter) \(s.pClusterMHz.mhz), \(model.chip.slowCoreLetter) \(s.eClusterMHz.mhz), \(s.totalCores) cores")
            case .gpu:
                let w = ReadingText.watts(s.gpuPowerW, s.quality(of: .gpu, now: now)), cap = s.gpuCapW.map { ", cap \($0.watts)" } ?? ""
                return HoneyCell(reading: .meter(m), symbol: "square.stack.3d.up.fill", title: "GPU", value: percent(s.gpuUsage), note: w, color: Palette.gpu, ink: Ink.gpu, share: s.gpuUsage, history: model.gpuHistory.values,
                                 spoken: "\(percent(s.gpuUsage)), \(w)\(cap), \(s.gpuMHz.mhz)")
            case .ane:
                let w = ReadingText.watts(s.anePowerW, s.quality(of: .ane, now: now))
                return HoneyCell(reading: .meter(m), symbol: "brain", title: "Neural", value: "≈ " + percent(s.aneActivity), note: w, color: Palette.ane, ink: Ink.ane, share: s.aneActivity, history: model.aneHistory.values, estimated: true,
                                 spoken: "\(percent(s.aneActivity)), \(w), activity is estimated from power", name: "Neural Engine")
            case .memory: return memory(.meter(m))
            }
        }
        let small = model.panelChoice.rows(having: model.reportedReadings).flatMap { $0 }.compactMap { r -> HoneyCell? in
            switch r {
            case .temperature:
                let t = s.socTempC > 0 ? String.localizedStringWithFormat("%.0f °C", s.socTempC) : "—"
                return HoneyCell(reading: .small(r), symbol: "thermometer.medium", title: "Chip", value: t, color: Palette.temp, ink: Ink.temp, share: s.socTempC > 0 ? min(1, s.socTempC / 100) : nil, spoken: t, name: r.title)
            case .chipPower:
                let q = s.quality(of: .chip, now: now), w = ReadingText.watts(s.watts(.chip), q)
                return HoneyCell(reading: .small(r), symbol: "cpu.fill", title: "Chip use", value: w, color: .yellow, ink: Ink.limited, spoken: "\(w), \(q.word). This is power used, not charging.", name: r.title)
            case .macPower:
                let from = s.onAC ? "from the power adapter" : "from the battery"
                return HoneyCell(reading: .small(r), symbol: "laptopcomputer", title: "Mac use", value: s.systemPowerW.watts, color: .gray, ink: Ink.muted, spoken: "\(s.systemPowerW.watts), \(from), \(s.quality(of: .system, now: now).word). This is power used, not charging.", name: r.title)
            case .memory: return pinned.contains(.memory) ? nil : memory(.small(r))
            case .fans:
                let f = model.fanTurning(s, now: now)
                var title = "Fan", value = f.words
                if case .turning(let rpm, _) = f { title = "rpm"; value = String.localizedStringWithFormat("%.0f", rpm) }
                return HoneyCell(reading: .small(r), symbol: "fanblades.fill", title: title, value: value, color: FanInk.fan, ink: FanInk.fan, spoken: f.spoken, name: r.title, fan: f, read: s.date)
            case .battery:
                let state = s.batteryCharging ? "charging" : s.onAC ? "plugged in" : "on battery"
                return HoneyCell(reading: .small(r), symbol: s.batteryCharging ? "battery.100percent.bolt" : "battery.75percent", title: "Battery", value: percent(s.batteryPercent), note: s.batteryCharging ? "charging" : "",
                                 color: Palette.free, ink: Ink.free, share: s.batteryPercent, spoken: "\(percent(s.batteryPercent)), \(state)", name: r.title)
            }
        }
        return meters + small
    }
}

/// A hexagon that stands on a point, with rounded corners.
struct HexShape: InsettableShape {
    var corner: CGFloat = 8, inset: CGFloat = 0
    func inset(by amount: CGFloat) -> HexShape { var s = self; s.inset += amount; return s }
    static let ratio: CGFloat = 2 / 1.7320508
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset * Self.ratio), c = max(0, corner - inset * 0.5)
        let q = r.height / 4
        let p = [CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY + q), CGPoint(x: r.maxX, y: r.maxY - q), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY - q), CGPoint(x: r.minX, y: r.minY + q)]
        var out = Path()
        out.move(to: CGPoint(x: (p[5].x + p[0].x) / 2, y: (p[5].y + p[0].y) / 2))
        for i in 0..<6 { out.addArc(tangent1End: p[i], tangent2End: p[(i + 1) % 6], radius: c) }
        out.closeSubpath()
        return out
    }
}

/// Where the cells stand: rows that lie half a cell apart. Up to four stand in one row, more in two, so that the window stays as
/// high as it was with cards. Where there is room for all of them side by side, as in Settings, wide asks for one row.
struct HoneyPlan: Equatable {
    static let gap: CGFloat = 5, widest: CGFloat = 92, narrowest: CGFloat = 72
    let rows: [Int], cell: CGSize, size: CGSize, places: [CGRect]
    init(count: Int, width: CGFloat, wide: Bool = false, scale: CGFloat = 1) {
        // The panel grows with the size of the text. A page of Settings does not, so there the cells follow the text themselves.
        let fits = wide && width + Self.gap >= CGFloat(count) * (Self.narrowest * scale + Self.gap)
        let top = count <= 4 || fits ? count : (count + 1) / 2, below = count - top
        rows = below > 0 ? [top, below] : count > 0 ? [top] : []
        // Two rows of the same length need half a cell more.
        let across = CGFloat(top) + (below == top ? 0.5 : 0)
        let w = count == 0 ? 0 : min(Self.widest * (wide ? scale : max(1, width / 332)), (width - Self.gap * (across.rounded(.up) - 1)) / max(across, 1)), h = w * HexShape.ratio
        cell = CGSize(width: w, height: h)
        let step = h * 0.75 + Self.gap * 0.866, long = CGFloat(top) * w + CGFloat(max(0, top - 1)) * Self.gap + (below == top && below > 0 ? (w + Self.gap) / 2 : 0)
        let left = (width - long) / 2
        size = CGSize(width: width, height: count == 0 ? 0 : h + (below > 0 ? step : 0))
        var all: [CGRect] = []
        for (r, n) in rows.enumerated() {
            let x = left + (r == 1 ? (below == top ? 0.5 : CGFloat(top - below) / 2) * (w + Self.gap) : 0)
            for i in 0..<n { all.append(CGRect(x: x + CGFloat(i) * (w + Self.gap), y: CGFloat(r) * step, width: w, height: h)) }
        }
        places = all
    }
}

private struct HoneyLayout: Layout {
    let wide: Bool, scale: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { HoneyPlan(count: subviews.count, width: proposal.width ?? 332, wide: wide, scale: scale).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, r) in zip(subviews, HoneyPlan(count: subviews.count, width: bounds.width, wide: wide, scale: scale).places) {
            v.place(at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY), proposal: ProposedViewSize(r.size))
        }
    }
}

@MainActor private final class Risen: ObservableObject { @Published var up = false }
@MainActor private final class CellHover: ObservableObject { @Published var on = false }

struct Honeycomb: View {
    @EnvironmentObject var model: AppModel
    let cells: [HoneyCell]
    var wide = false
    @StateObject private var risen = Risen()
    @Environment(\.feelLevel) private var level
    @Environment(\.textScale) private var textScale
    var body: some View {
        let up = risen.up || level == .still
        HoneyLayout(wide: wide, scale: textScale) {
            ForEach(Array(cells.enumerated()), id: \.element.id) { i, cell in
                HoneyButton(cell: cell, expert: model.expert)
                    .scaleEffect(up ? 1 : 0.7).opacity(up ? 1 : 0)
                    .animation(level > .still ? Feel.pop.animation.delay(Double(i) * 0.03) : nil, value: up)
            }
        }
        .animation(level > .still ? Feel.glide.animation : nil, value: cells.map(\.id))
        .onAppear { [risen] in risen.up = true }
    }
}

private struct HoneyButton: View {
    @EnvironmentObject var model: AppModel
    let cell: HoneyCell
    @ObservedObject var expert: ExpertDesk
    var body: some View {
        let opens = expert.on ? "Opens it in the map of this Mac." : cell.reading.opens(hasFan: model.chip.fanCount > 0, hasGPUCap: model.chip.hasGPUPowerCap)
        Button { model.open(cell.reading) } label: { HoneyWords(cell: cell) }
            .buttonStyle(HoneyStyle(cell: cell) { [expert, reading = MachineReading(cell.reading)] lit in if expert.on || !lit { expert.hover(reading, lit) } })
            .help("\(cell.name ?? cell.title): \(cell.spoken)\n\(opens)")
            .accessibilityLabel(cell.name ?? cell.title).accessibilityValue(cell.spoken).accessibilityHint(opens)
            .contextMenu { ReadingMenu(reading: cell.reading) }
    }
}

struct HoneyWords: View {
    let cell: HoneyCell
    var body: some View {
        VStack(spacing: 1) {
            Group {
                if let fan = cell.fan { FanRotor(turning: fan, side: 14, ink: cell.ink, read: cell.read) }
                else { Image(systemName: cell.symbol).scaledFont(.system(size: 13, weight: .semibold)).foregroundStyle(cell.ink) }
            }
            .frame(height: 15)
            Text(cell.value).scaledFont(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit()).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
            Text(cell.note.isEmpty ? cell.title : "\(cell.title) · \(cell.note)").scaledFont(.system(size: 9, weight: .medium)).foregroundStyle(Ink.muted).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 4).padding(.bottom, 6)          // the curve has its room under the words
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HoneyStyle: ButtonStyle {
    let cell: HoneyCell
    /// The pointer or the keyboard is on it.
    let looked: (Bool) -> Void
    func makeBody(configuration: Configuration) -> some View { Cell(configuration: configuration, cell: cell, looked: looked) }
    private struct Cell: View {
        let configuration: Configuration, cell: HoneyCell, looked: (Bool) -> Void
        @StateObject private var hover = CellHover()
        @Environment(\.isFocused) private var focused
        @Environment(\.feelLevel) private var level
        var body: some View {
            let lit = hover.on || focused || configuration.isPressed
            configuration.label
                .background { HoneyPlate(cell: cell, lit: lit, pressed: configuration.isPressed, focused: focused) }
                .contentShape(HexShape())
                .onHover { [hover] in hover.on = $0 }
                .onChange(of: hover.on || focused) { _, on in looked(on) }
                .animation(level > .still ? Feel.pop.animation : nil, value: lit)
                .animation(level > .still ? Feel.down : nil, value: configuration.isPressed)
        }
    }
}

/// The hexagon behind the words: glass in the colour of the reading, filled from below as far as the reading goes.
struct HoneyPlate: View {
    let cell: HoneyCell
    var lit = false, pressed = false, focused = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.feelLevel) private var level
    var body: some View {
        let dark = scheme == .dark, shape = HexShape()
        ZStack {
            shape.fill(.background.opacity(dark ? 0.5 : 0.8))
            shape.fill(LinearGradient(colors: [cell.color.opacity(dark ? 0.26 : 0.17), cell.color.opacity(dark ? 0.08 : 0.05)], startPoint: .topLeading, endPoint: .bottomTrailing))
            GeometryReader { g in
                if cell.history.count > 1 {
                    // The curve stays below the words. Under its ground the colour goes on to the point.
                    let ground = g.size.height * 0.9
                    Sparkline(values: cell.history, color: cell.color, maxValue: 1, capacity: max(2, cell.history.count), dashed: cell.estimated)
                        .frame(height: g.size.height * 0.15).offset(y: ground - g.size.height * 0.15)
                    Rectangle().fill(cell.color.opacity(0.22)).frame(height: g.size.height - ground).offset(y: ground)
                } else if let share = cell.share {
                    Rectangle().fill(LinearGradient(colors: [cell.color.opacity(0.42), cell.color.opacity(0.14)], startPoint: .top, endPoint: .bottom))
                        .frame(height: g.size.height * min(1, max(0, share))).frame(maxHeight: .infinity, alignment: .bottom)
                        .animation(level > .still ? Feel.calm.animation : nil, value: share)
                }
            }
            .clipShape(shape)
            shape.strokeBorder(LinearGradient(colors: [cell.color.opacity(lit ? 1 : 0.75), cell.color.opacity(lit ? 0.7 : 0.25)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: lit ? 1.75 : 1)
            if focused { shape.strokeBorder(Color.accentColor, lineWidth: 2) }
        }
        .scaleEffect(pressed ? 0.96 : lit && level > .still ? 1.04 : 1)
        .accessibilityHidden(true)
    }
}
