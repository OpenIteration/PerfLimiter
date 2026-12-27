// ReplayLanes.swift — the lanes of Replay: every metric under the other on one time axis, and the cursor over all of them.
//
// Plain shapes, no Canvas (it costs about 260 MB of graphics memory). A lane is worked out once per stretch and width:
// moving the cursor moves one line above the lanes and draws none of them again.
import SwiftUI
import PerfLimiterCore

enum ReplayScale {
    /// The next round figure above: 1, 2, 2.5 or 5 times a power of ten.
    static func top(_ v: Double) -> Double {
        guard v.isFinite, v > 0 else { return 1 }
        let ten = pow(10, floor(log10(v)))
        return ([1, 2, 2.5, 5, 10].first { $0 * ten >= v } ?? 10) * ten
    }
}

struct ReplayLane: Identifiable, Equatable {
    struct Trace: Equatable { let metric: HistoryMetric, name: String, color: Color, ink: Color }
    let title: String
    let traces: [Trace]
    /// A limit is drawn as a filled step, everything else as a line with its lowest and highest behind it.
    var steps = false
    /// Under the lines, each as a bar where it was there: things with a scale of their own.
    var bars: [Trace] = []
    var id: String { title }

    static let all: [ReplayLane] = [
        ReplayLane(title: "CPU", traces: [.init(metric: .cpuUsage, name: "", color: Palette.cpu, ink: Ink.cpu)]),
        ReplayLane(title: "GPU", traces: [.init(metric: .gpuUsage, name: "", color: Palette.gpu, ink: Ink.gpu)]),
        ReplayLane(title: "Power", traces: [.init(metric: .systemPower, name: "Mac", color: Palette.limited, ink: Ink.limited),
                                            .init(metric: .cpuPower, name: "CPU", color: Palette.cpu, ink: Ink.cpu),
                                            .init(metric: .gpuPower, name: "GPU", color: Palette.gpu, ink: Ink.gpu)]),
        ReplayLane(title: "Temperature", traces: [.init(metric: .temperature, name: "", color: Palette.temp, ink: Ink.temp)]),
        ReplayLane(title: "Memory", traces: [.init(metric: .memoryUsed, name: "", color: Palette.ane, ink: Ink.ane)],
                   bars: [.init(metric: .memoryPressure, name: "Pressure", color: Palette.ane, ink: Ink.ane)]),
        ReplayLane(title: "Fans", traces: [.init(metric: .fanSpeed, name: "", color: Palette.ane, ink: Ink.ane)]),
        ReplayLane(title: "Battery", traces: [.init(metric: .batteryCharge, name: "", color: Palette.free, ink: Ink.free)]),
        ReplayLane(title: "Limits", traces: [.init(metric: .cpuAsked, name: "CPU", color: Palette.cpu, ink: Ink.cpu),
                                             .init(metric: .gpuAsked, name: "GPU", color: Palette.gpu, ink: Ink.gpu)], steps: true,
                   bars: [.init(metric: .gpuCap, name: "GPU target", color: Palette.gpu, ink: Ink.gpu), .init(metric: .appBudgets, name: "Budgets", color: Palette.limited, ink: Ink.limited)]),
    ]
    func recorded(in t: ReplayTimeline) -> Bool { (traces + bars).contains { t.has($0.metric) } }
    /// The part with the lines. Without any of them it is as high as the lane's name.
    func hasLines(in t: ReplayTimeline) -> Bool { traces.contains { t.has($0.metric) } }
    func height(in t: ReplayTimeline) -> CGFloat { !hasLines(in: t) ? 16 : traces.count > 2 ? 66 : steps ? 34 : 32 }
    static let barHeight: CGFloat = 15
    func shownBars(in t: ReplayTimeline) -> [Trace] { bars.filter { t.has($0.metric) } }

    func scale(in t: ReplayTimeline) -> ClosedRange<Double> {
        let m = traces[0].metric
        if m.unit == "%" { return 0...100 }
        let bounds = traces.compactMap { t.bounds($0.metric) }
        guard let low = bounds.map(\.low).min(), let high = bounds.map(\.high).max() else { return 0...1 }
        if m == .temperature { let a = (low / 10).rounded(.down) * 10; return a...max(a + 10, (high / 10).rounded(.up) * 10) }
        return 0...ReplayScale.top(high)
    }
}

/// The traces of one lane. Drawn again only for another stretch or another size.
struct ReplayLanePlot: View, Equatable {
    let lane: ReplayLane, timeline: ReplayTimeline, scale: ClosedRange<Double>
    nonisolated static func == (a: Self, b: Self) -> Bool { a.timeline.id == b.timeline.id && a.lane.title == b.lane.title }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Path { p in for f in [0.0, 1.0] { p.move(to: CGPoint(x: 0, y: geo.size.height * f)); p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height * f)) } }
                    .stroke(.primary.opacity(0.10), lineWidth: 0.5)
                ForEach(lane.traces, id: \.metric) { trace in
                    let d = drawing(trace.metric, geo.size)
                    d.band.fill(trace.color.opacity(lane.steps ? 0.20 : 0.22))
                    d.solid.stroke(trace.color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    d.dashed.stroke(trace.color, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [4, 3]))
                }
            }
        }
    }

    private struct Drawing { var band = Path(), solid = Path(), dashed = Path() }
    private func drawing(_ m: HistoryMetric, _ size: CGSize) -> Drawing {
        var d = Drawing()
        let height = size.height - 3                                       // room for the line itself at 0 and at the top
        func y(_ v: Double) -> CGFloat { 1.5 + height * (1 - CGFloat((min(max(v, scale.lowerBound), scale.upperBound) - scale.lowerBound) / (scale.upperBound - scale.lowerBound))) }
        for run in timeline.runs(m, across: max(Int(size.width), 1)) {
            var line = Path()
            // As wide as what was observed, and never too narrow to be seen.
            let left = CGFloat(run.start) * size.width, right = max(CGFloat(run.end) * size.width, left + 1.5)
            line.move(to: CGPoint(x: left, y: y(run.points[0].mean)))
            if lane.steps {
                for (p, next) in zip(run.points, run.points.dropFirst()) {
                    line.addLine(to: CGPoint(x: CGFloat(next.x) * size.width, y: y(p.mean))); line.addLine(to: CGPoint(x: CGFloat(next.x) * size.width, y: y(next.mean)))
                }
                line.addLine(to: CGPoint(x: right, y: y(run.points.last!.mean)))
                var fill = line
                fill.addLine(to: CGPoint(x: right, y: size.height)); fill.addLine(to: CGPoint(x: left, y: size.height)); fill.closeSubpath()
                d.band.addPath(fill)
            } else {
                for p in run.points { line.addLine(to: CGPoint(x: CGFloat(p.x) * size.width, y: y(p.mean))) }
                line.addLine(to: CGPoint(x: right, y: y(run.points.last!.mean)))
                if run.points.contains(where: { $0.high > $0.low }) {
                    d.band.move(to: CGPoint(x: left, y: y(run.points[0].high)))
                    for p in run.points { d.band.addLine(to: CGPoint(x: CGFloat(p.x) * size.width, y: y(p.high))) }
                    d.band.addLine(to: CGPoint(x: right, y: y(run.points.last!.high))); d.band.addLine(to: CGPoint(x: right, y: y(run.points.last!.low)))
                    for p in run.points.reversed() { d.band.addLine(to: CGPoint(x: CGFloat(p.x) * size.width, y: y(p.low))) }
                    d.band.addLine(to: CGPoint(x: left, y: y(run.points[0].low))); d.band.closeSubpath()
                }
            }
            if run.estimated { d.dashed.addPath(line) } else { d.solid.addPath(line) }
        }
        return d
    }
}

/// One thing that was there or not, as a bar: how high it stands says how much, and never less than can be seen.
struct ReplayBar: View, Equatable {
    let trace: ReplayLane.Trace, timeline: ReplayTimeline
    nonisolated static func == (a: Self, b: Self) -> Bool { a.timeline.id == b.timeline.id && a.trace == b.trace }

    static func part(_ v: Double, of most: Double, level: Bool) -> Double { level ? (v >= 3 ? 1 : v > 1 ? 0.65 : 0.2) : most > 0 ? 0.35 + 0.65 * min(max(v / most, 0), 1) : 1 }
    var body: some View {
        GeometryReader { geo in
            let level = trace.metric.isLevel, most = timeline.bounds(trace.metric)?.high ?? 1, high = geo.size.height - 4
            let (plain, raised) = bars(level: level, most: most, CGSize(width: geo.size.width, height: high))
            plain.fill(trace.color.opacity(0.55)).offset(y: 2)
            raised.fill(Palette.limited).offset(y: 2)
        }
    }
    /// `raised`: the memory pressure above normal, in the colour of a warning.
    private func bars(level: Bool, most: Double, _ size: CGSize) -> (Path, Path) {
        var plain = Path(), raised = Path()
        for run in timeline.runs(trace.metric, across: max(Int(size.width), 1)) {
            for (i, p) in run.points.enumerated() {
                let v = level ? p.high : p.mean, h = size.height * Self.part(v, of: most, level: level)
                let left = CGFloat(i == 0 ? run.start : p.x) * size.width, right = max(CGFloat(i + 1 < run.points.count ? run.points[i + 1].x : run.end) * size.width, left + 1.5)
                let r = CGRect(x: left, y: size.height - h, width: right - left, height: h)
                if level, v > 1 { raised.addRect(r) } else { plain.addRect(r) }
            }
        }
        return (plain, raised)
    }
}

/// The notes as signs on the same axis. Close ones become one sign with their number.
struct ReplayNoteMarks: View, Equatable {
    let timeline: ReplayTimeline
    @Environment(\.textScale) private var textScale
    nonisolated static func == (a: Self, b: Self) -> Bool { a.timeline.id == b.timeline.id }

    struct Mark: Identifiable, Equatable { var id: Int; var x: CGFloat; var kinds: [HistoryEvent.Kind] }
    static func marks(_ t: ReplayTimeline, width: CGFloat, apart: CGFloat) -> [Mark] {
        var out: [Mark] = []
        for e in t.events {
            let x = CGFloat(t.fraction(of: e.time)) * width
            if let l = out.last, x - l.x < apart { out[out.count - 1].kinds.append(e.kind) } else { out.append(Mark(id: out.count, x: x, kinds: [e.kind])) }
        }
        return out
    }
    static func symbol(_ k: HistoryEvent.Kind) -> String {
        switch k {
        case .charger: return "powerplug"
        case .mode: return "slider.horizontal.3"
        case .change: return "gauge.with.dots.needle.33percent"
        case .userOverride: return "hand.raised"
        case .thermal: return "thermometer.medium"
        case .reminder: return "bell"
        case .note: return "text.bubble"
        }
    }
    var body: some View {
        GeometryReader { geo in
            let side = 16 * min(textScale, 1.4)
            ForEach(Self.marks(timeline, width: geo.size.width, apart: side + 2)) { m in
                Group {
                    if m.kinds.count == 1 { Image(systemName: Self.symbol(m.kinds[0])) } else { Text(m.kinds.count > 99 ? "99+" : "\(m.kinds.count)").monospacedDigit().minimumScaleFactor(0.6) }
                }
                .font(.system(size: 9 * min(textScale, 1.4), weight: .semibold)).foregroundStyle(Ink.limited).lineLimit(1)
                .frame(width: side, height: side)
                .background(Circle().fill(Color(nsColor: .controlBackgroundColor))).overlay(Circle().stroke(Ink.limited.opacity(0.6), lineWidth: 1))
                .position(x: min(max(m.x, side / 2), geo.size.width - side / 2), y: geo.size.height / 2)
            }
        }
    }
}

/// All lanes with the cursor and the pins. One control: a pointer drags it, arrow keys and VoiceOver step it.
struct ReplayLanes: View {
    @ObservedObject var desk: ReplayDesk
    @Environment(\.textScale) private var textScale
    @Environment(\.feelLevel) private var level
    @FocusState private var focused: Bool

    private var gutter: CGFloat { 104 * min(textScale, 1.7) }
    private var margin: CGFloat { 50 * min(textScale, 1.7) }
    private var grow: CGFloat { max(1, textScale * 0.8) }
    private static let notesHeight: CGFloat = 24

    var body: some View {
        let t = desk.timeline
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                VStack(spacing: 6) {
                    ForEach(ReplayLane.all) { lane in names(lane, t).background { if lane.title == desk.lane { LaneMark() } } }
                    Text("Notes").scaledFont(.caption.weight(.semibold)).frame(width: gutter, height: Self.notesHeight * grow, alignment: .leading)
                }
                .accessibilityHidden(true)
                plots(t)
                VStack(spacing: 6) {
                    ForEach(ReplayLane.all) { ends($0, t) }
                }
                .frame(width: margin, alignment: .leading).accessibilityHidden(true)
            }
            axis(t).padding(.leading, gutter + 8).padding(.trailing, margin + 8)
        }
    }

    private func height(_ lane: ReplayLane, _ t: ReplayTimeline) -> CGFloat { top(lane, t) + CGFloat(lane.shownBars(in: t).count) * bar }
    private func top(_ lane: ReplayLane, _ t: ReplayTimeline) -> CGFloat { lane.hasLines(in: t) ? lane.height(in: t) * grow : 16 * max(1, textScale) }
    private var bar: CGFloat { ReplayLane.barHeight * max(1, textScale) }

    /// The lane's name and what it read at the cursor.
    private func names(_ lane: ReplayLane, _ t: ReplayTimeline) -> some View {
        let here = lane.recorded(in: t), lines = lane.hasLines(in: t)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
            if lane.traces.count > 2 {
                Text(lane.title).fontWeight(here ? .semibold : .regular).foregroundStyle(here ? AnyShapeStyle(.primary) : AnyShapeStyle(Ink.muted))
                if here { ForEach(lane.traces, id: \.metric) { x in
                    HStack(spacing: 4) { Text(x.name).foregroundStyle(x.ink); Spacer(minLength: 2); figure(x, here: here) }
                } }
            } else if lane.steps {
                Text(lane.title).fontWeight(here ? .semibold : .regular).foregroundStyle(here ? AnyShapeStyle(.primary) : AnyShapeStyle(Ink.muted))
                if lines { HStack(spacing: 6) { ForEach(lane.traces, id: \.metric) { x in Text("\(x.name) \(desk.moment[x.metric].map { "\(Int($0.rounded()))" } ?? "–")").foregroundStyle(x.ink) } } }
            } else if lines {
                HStack(spacing: 4) { Text(lane.title).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8) }
                figure(lane.traces[0], here: here)
            } else { Text(lane.title).foregroundStyle(Ink.muted) }
            }
            .frame(height: top(lane, t))
            ForEach(lane.shownBars(in: t), id: \.metric) { x in
                HStack(spacing: 4) {
                    Text(x.name).foregroundStyle(x.ink); Spacer(minLength: 2)
                    Text(desk.moment.readings[x.metric].map { ReplayWords.value($0, x.metric) } ?? "–").foregroundStyle(desk.moment.readings[x.metric] == nil ? Ink.muted : x.ink)
                }
                .minimumScaleFactor(0.7).frame(height: bar)
            }
        }
        .scaledFont(.caption.monospacedDigit()).lineLimit(1)
        .frame(width: gutter, height: height(lane, t), alignment: .leading)
    }
    private func figure(_ x: ReplayLane.Trace, here: Bool) -> some View {
        Text(desk.moment.readings[x.metric].map { ReplayWords.value($0, x.metric) } ?? (here ? "no reading" : ""))
            .foregroundStyle(desk.moment.readings[x.metric] == nil ? Ink.muted : x.ink)
    }
    /// What the top and the bottom of the lane stand for.
    private func ends(_ lane: ReplayLane, _ t: ReplayTimeline) -> some View {
        let s = lane.scale(in: t), m = lane.traces[0].metric
        return VStack(alignment: .leading) {
            if lane.hasLines(in: t) {
                Text(String.localizedStringWithFormat("%.0f", s.upperBound) + (m.unit == "rpm" ? "" : " " + m.unit)); Spacer(minLength: 0)
                Text(String.localizedStringWithFormat("%.0f", s.lowerBound))
            }
        }
        .scaledFont(.caption2.monospacedDigit()).foregroundStyle(Ink.muted).lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: top(lane, t)).frame(height: height(lane, t), alignment: .top)
    }

    // In pieces: an older Swift gives up on one long chain.
    @ViewBuilder private func plot(_ lane: ReplayLane, _ t: ReplayTimeline) -> some View {
        if lane.recorded(in: t) {
            VStack(spacing: 0) {
                if lane.hasLines(in: t) { ReplayLanePlot(lane: lane, timeline: t, scale: lane.scale(in: t)).equatable() } else { Color.clear }
                ForEach(lane.shownBars(in: t), id: \.metric) { ReplayBar(trace: $0, timeline: t).equatable().frame(height: bar) }
            }
        }
        else { Text(lane.steps ? "no limit recorded in this time" : "not recorded in this time").scaledFont(.caption2).foregroundStyle(Ink.muted).frame(maxWidth: .infinity) }
    }
    private func stack(_ t: ReplayTimeline) -> some View {
        VStack(spacing: 6) {
            ForEach(ReplayLane.all) { lane in
                plot(lane, t)
                    .frame(height: height(lane, t)).background(Color.primary.opacity(0.03))
                    .background { if lane.title == desk.lane { Color.accentColor.opacity(0.13) } }
            }
            ReplayNoteMarks(timeline: t).equatable().frame(height: Self.notesHeight * grow).background(Color.primary.opacity(0.03))
        }
        .background { ReplayGaps(timeline: t).equatable() }
        .overlay { ReplayCursor(desk: desk) }
        .contentShape(Rectangle())
        .overlay { GeometryReader { geo in Color.clear.contentShape(Rectangle()).gesture(dragging(geo.size)) } }
        .clipped()
    }
    private var spokenNow: String { (desk.isLive ? "Live. " : "Replay, the past, \(ReplayTime.full(desk.instant)). ") + ReplayWords.spoken(desk.moment) }

    private func plots(_ t: ReplayTimeline) -> some View {
        stack(t)
        .focusable().focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .home, .end, .escape], phases: [.down, .repeat]) { key($0) }
        .onKeyPress(characters: .init(charactersIn: "aAbB"), phases: .down) { p in desk.pin(p.characters.lowercased() == "a" ? .a : .b); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time cursor over the last \(desk.range.rawValue)")
        .accessibilityValue(spokenNow)
        .accessibilityAdjustableAction { desk.step($0 == .decrement ? -1 : 1) }
        .accessibilityAction(named: "Back to Live") { desk.backToLive() }
        .accessibilityAction(named: "Pin as A") { desk.pin(.a) }
        .accessibilityAction(named: "Pin as B") { desk.pin(.b) }
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        let notes = press.modifiers.contains(.option), big = press.modifiers.contains(.shift)
        switch press.key {
        case .leftArrow: if notes { desk.toNote(next: false) } else { desk.step(-1, big: big) }
        case .rightArrow: if notes { desk.toNote(next: true) } else { desk.step(1, big: big) }
        case .home: desk.toEdge(start: true)
        case .end: desk.toEdge(start: false)
        default: guard !desk.isLive else { return .ignored }; desk.backToLive()
        }
        return .handled
    }
    private func dragging(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                focused = true
                var x = g.location.x
                // A press on a note's sign goes exactly to that note.
                if g.startLocation.y > size.height - Self.notesHeight * grow, abs(g.translation.width) < 3,
                   let near = desk.timeline.events.map({ CGFloat(desk.timeline.fraction(of: $0.time)) * size.width }).min(by: { abs($0 - x) < abs($1 - x) }), abs(near - x) < 10 { x = near }
                desk.drag(to: Double(x / max(size.width, 1)))
            }
            .onEnded { _ in desk.letGo() }
    }

    /// The two ends, and the cursor's time where the cursor is.
    private func axis(_ t: ReplayTimeline) -> some View {
        let day = desk.showsDay
        // The cursor's time takes the place of an end it stands on.
        let at = desk.isLive ? 0.5 : t.fraction(of: desk.instant), room = 0.22 * max(1, textScale * 0.8) * (day ? desk.showsSeconds ? 1.6 : 1.4 : 1)
        return ZStack {
            HStack {
                Text(desk.label(t.from)).opacity(at < room ? 0 : 1); Spacer()
                Text(desk.isLive ? "now" : desk.label(t.to)).opacity(at > 1 - room ? 0 : 1)
            }
                .foregroundStyle(Ink.muted)
            if !desk.isLive {
                AtFraction(t.fraction(of: desk.instant)) {
                    Text(desk.label(desk.instant)).fontWeight(.semibold).foregroundStyle(Ink.limited).fixedSize()
                        .padding(.horizontal, 6).padding(.vertical, 1).background(Color(nsColor: .windowBackgroundColor), in: Capsule())
                        .overlay(Capsule().stroke(Ink.limited, lineWidth: 1))
                }
            }
        }
        .scaledFont(.caption2.monospacedDigit()).frame(height: 18 * max(1, textScale))
        .accessibilityHidden(true)
    }
}

/// Centres its content on a part of the width, kept inside the edges.
private struct AtFraction: Layout {
    let fraction: Double
    init(_ f: Double) { fraction = f }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 100, height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for s in subviews {
            let w = s.sizeThatFits(.unspecified).width
            s.place(at: CGPoint(x: b.minX + min(max(b.width * fraction, w / 2), b.width - w / 2), y: b.midY), anchor: .center, proposal: .unspecified)
        }
    }
}

/// Where nothing was read, over all lanes at once.
struct ReplayGaps: View, Equatable {
    let timeline: ReplayTimeline
    nonisolated static func == (a: Self, b: Self) -> Bool { a.timeline.id == b.timeline.id }
    var body: some View {
        GeometryReader { geo in
            let spans = timeline.gaps.map { (CGFloat(timeline.fraction(of: $0.lowerBound)) * geo.size.width, CGFloat(timeline.fraction(of: $0.upperBound)) * geo.size.width) }
            Path { p in for s in spans { p.addRect(CGRect(x: s.0, y: 0, width: max(1, s.1 - s.0), height: geo.size.height)) } }.fill(.primary.opacity(0.07))
        }
    }
}

/// The cursor and the pins. This is all that moves.
struct ReplayCursor: View {
    @ObservedObject var desk: ReplayDesk
    @Environment(\.textScale) private var textScale
    var body: some View {
        GeometryReader { geo in
            let t = desk.timeline
            if case .pins = desk.span, let a = desk.a, let b = desk.b {
                let x0 = CGFloat(min(max(t.fraction(of: min(a.instant, b.instant)), 0), 1)) * geo.size.width, x1 = CGFloat(min(max(t.fraction(of: max(a.instant, b.instant)), 0), 1)) * geo.size.width
                Rectangle().fill(Palette.limited.opacity(0.10)).frame(width: max(0, x1 - x0)).offset(x: x0)
            }
            if !desk.isLive {
                let x = CGFloat(t.fraction(of: desk.instant)) * geo.size.width
                Rectangle().fill(Ink.limited).frame(width: 2).offset(x: min(max(x - 1, 0), geo.size.width - 2))
            }
            ForEach([(ReplayDesk.Pin.a, desk.a), (.b, desk.b)], id: \.0) { pin, m in
                if let m, t.holds(m.instant) {
                    let x = CGFloat(t.fraction(of: m.instant)) * geo.size.width, side = 14 * min(textScale, 1.4)
                    Rectangle().fill(.primary.opacity(0.7)).frame(width: 1).offset(x: x - 0.5)
                    Text(pin.rawValue).font(.system(size: 10 * min(textScale, 1.4), weight: .bold)).foregroundStyle(Color(nsColor: .windowBackgroundColor))
                        .frame(width: side, height: side).background(.primary, in: RoundedRectangle(cornerRadius: 3))
                        .offset(x: min(max(x - side / 2, 0), geo.size.width - side), y: pin == .a ? 0 : side + 2)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Behind the name of the lane somebody came for. It also brings it into sight, once.
private struct LaneMark: View {
    @Environment(\.feelLevel) private var level
    @Environment(\.strongContrast) private var strong
    var body: some View {
        RoundedRectangle(cornerRadius: LookSize.small).fill(Color.accentColor.opacity(0.16))
            .overlay(RoundedRectangle(cornerRadius: LookSize.small).strokeBorder(Color.accentColor.opacity(strong ? 1 : 0.7), lineWidth: strong ? 2 : 1))
            .padding(.horizontal, -5)
            .background(BringsIntoView(smoothly: level > .still))
    }
}

/// One lane with the same cursor, for a page that follows Replay's instant.
struct ReplayStrip: View {
    @ObservedObject var desk: ReplayDesk
    let lane: ReplayLane
    @Environment(\.textScale) private var textScale
    @FocusState private var focused: Bool

    var body: some View {
        let t = desk.timeline, lines = lane.recorded(in: t) && lane.hasLines(in: t)
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { head; Spacer(minLength: 0); notes }
                VStack(alignment: .leading, spacing: 5) { head; notes }
            }
            graph(t, lines: lines)
            .focusable().focused($focused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .home, .end], phases: [.down, .repeat]) { key($0) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Time cursor over \(desk.range.rawValue)")
            .accessibilityValue(spokenNow)
            .accessibilityAdjustableAction { desk.step($0 == .decrement ? -1 : 1) }
            HStack { Text(desk.label(t.from)); Spacer(); Text(desk.label(t.to)) }.scaledFont(.caption2.monospacedDigit()).foregroundStyle(Ink.muted).accessibilityHidden(true)
        }
    }
    // In pieces: an older Swift gives up on one long chain.
    @ViewBuilder private func plot(_ t: ReplayTimeline, lines: Bool) -> some View {
        if lines { ReplayLanePlot(lane: lane, timeline: t, scale: lane.scale(in: t)).equatable() }
        else { Text("not recorded in this time").scaledFont(.caption2).foregroundStyle(Ink.muted).frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
    private func graph(_ t: ReplayTimeline, lines: Bool) -> some View {
        plot(t, lines: lines)
            .frame(height: 40 * max(1, textScale * 0.8))
            .background { ReplayGaps(timeline: t).equatable() }.background(Color.primary.opacity(0.04))
            .overlay { ReplayCursor(desk: desk) }
            .overlay { GeometryReader { geo in Color.clear.contentShape(Rectangle()).gesture(dragging(geo.size)) } }
            .clipShape(RoundedRectangle(cornerRadius: LookSize.small))
    }
    private func dragging(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { focused = true; desk.drag(to: Double($0.location.x / max(size.width, 1))) }.onEnded { _ in desk.letGo() }
    }
    private func key(_ p: KeyPress) -> KeyPress.Result {
        let notes = p.modifiers.contains(.option), big = p.modifiers.contains(.shift)
        switch p.key {
        case .leftArrow: if notes { desk.toNote(next: false) } else { desk.step(-1, big: big) }
        case .rightArrow: if notes { desk.toNote(next: true) } else { desk.step(1, big: big) }
        default: desk.toEdge(start: p.key == .home)
        }
        return .handled
    }
    private var spokenNow: String { "Replay, the past, \(ReplayTime.full(desk.instant)). " + ReplayWords.spoken(desk.moment) }
    private func figure(_ x: ReplayLane.Trace) -> some View {
        let read = desk.moment.readings[x.metric], value: String = read.map { ReplayWords.value($0, x.metric) } ?? "–"
        let name: String = x.name.isEmpty ? "" : x.name + " "
        return Text(name + value).foregroundStyle(read == nil ? Ink.muted : x.ink)
    }
    private var head: some View {
        HStack(spacing: 10) {
            Text(lane.title).fontWeight(.semibold)
            ForEach(lane.traces, id: \.metric) { figure($0) }
        }
        .scaledFont(.caption.monospacedDigit()).fixedSize()
    }
    private var notes: some View {
        HStack(spacing: 6) {
            Button { desk.toNote(next: false) } label: { Label("Previous note", systemImage: "backward.end") }.disabled(desk.previousNote == nil)
            Button { desk.toNote(next: true) } label: { Label("Next note", systemImage: "forward.end") }.disabled(desk.nextNote == nil)
        }
        .controlSize(.small).fixedSize()
    }
}

enum ReplayTime {
    static func full(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute().second()) }
    static func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .standard) }
    static func day(_ d: Date) -> String { d.formatted(.dateTime.month(.abbreviated).day()) }
    static func short(_ d: Date, day: Bool, seconds: Bool) -> String { (day ? self.day(d) + ", " : "") + (seconds ? clock(d) : d.formatted(date: .omitted, time: .shortened)) }
}
