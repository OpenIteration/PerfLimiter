// BatteryTrendViews.swift: the recorded battery health as a chart, and by week or month.
import SwiftUI
import PerfLimiterCore

struct BatteryTrendRows: View {
    let days: [BatteryDay]
    @Binding var hover: Int?
    @StateObject private var chosen = Choice()
    final class Choice: ObservableObject { @Published var span = BatteryTrend.Span.week }

    var body: some View {
        let points = BatteryTrend.points(days)
        if days.isEmpty {
            Text("No daily readings recorded yet.").scaledFont(.caption).foregroundStyle(Ink.muted)
        } else {
            Text("\(days.count) daily reading\(days.count == 1 ? "" : "s") recorded since \(days.first!.day). No projection is made.")
                .scaledFont(.caption).foregroundStyle(Ink.muted)
        }
        if points.count >= 2 {
            let line = hover.flatMap { points.indices.contains($0) ? points[$0] : nil } ?? points.last!
            let words = "\(line.day): \(Int(line.capacity.rounded())) % of design capacity" + (line.cycles.map { ", \($0) cycles" } ?? "")
            chart(points, words)
            Text(words).scaledFont(.caption.monospacedDigit())
            if Set(points.map(\.segment)).count > 1 {
                Text("The line breaks where the battery appears to have been replaced.").scaledFont(.caption).foregroundStyle(Ink.muted)
            }
        }
        if !days.isEmpty {
            Picker("Sum up by", selection: $chosen.span) { ForEach(BatteryTrend.Span.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
            let periods = BatteryTrend.periods(days, by: chosen.span)
            if let why = BatteryTrend.notEnough(periods, span: chosen.span) {
                Text(why).scaledFont(.caption).foregroundStyle(Ink.muted)
            } else {
                ForEach(Array(periods.suffix(12).reversed().enumerated()), id: \.offset) { _, p in
                    HStack {
                        Text(p.label); Spacer()
                        Text("\(Int(p.meanCapacity.rounded())) %" + (p.cycles.map { " · \($0) cycles" } ?? "") + " · \(p.days) days")
                    }
                    .scaledFont(.caption.monospacedDigit()).accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Arrow keys and VoiceOver go from day to day. With none chosen the newest is shown, so they start there.
    private func chart(_ points: [BatteryTrend.Point], _ words: String) -> some View {
        func step(_ by: Int) { hover = HistoryChart.step(hover ?? points.count - 1, by: by, count: points.count) }
        return BatteryHealthChart(points: points, hover: $hover)
            .frame(height: 80)
            .focusable()
            .onMoveCommand { direction in
                if direction == .left { step(-1) }
                if direction == .right { step(1) }
            }
            .onExitCommand { hover = nil }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Battery health, \(points.count) daily readings from \(points[0].day)")
            .accessibilityValue(words)
            .accessibilityAdjustableAction { direction in step(direction == .decrement ? -1 : 1) }
    }
}

/// Plain shapes, not a Canvas (see HistoryChart). The scale is named at both ends.
struct BatteryHealthChart: View {
    let points: [BatteryTrend.Point]
    @Binding var hover: Int?

    var body: some View {
        let low = max(0, (points.map(\.capacity).min() ?? 0) - 2).rounded(.down)
        let high = min(105, (points.map(\.capacity).max() ?? 100) + 2).rounded(.up)
        HStack(spacing: 6) {
            VStack(alignment: .trailing) { Text("\(Int(high)) %"); Spacer(); Text("\(Int(low)) %") }
                .scaledFont(.caption2.monospacedDigit()).foregroundStyle(Ink.muted).frame(width: 40, alignment: .trailing)
            GeometryReader { geo in
                let span = Double(max(points.last?.x ?? 1, 1))
                func at(_ p: BatteryTrend.Point) -> CGPoint {
                    CGPoint(x: 3 + CGFloat(Double(p.x) / span) * (geo.size.width - 6),
                            y: geo.size.height * (1 - CGFloat((p.capacity - low) / max(high - low, 1))))
                }
                var line = Path(), dots = Path()
                for (i, p) in points.enumerated() {
                    if i > 0, points[i - 1].segment == p.segment { line.addLine(to: at(p)) } else { line.move(to: at(p)) }
                    dots.addEllipse(in: CGRect(x: at(p).x - 1.5, y: at(p).y - 1.5, width: 3, height: 3))
                }
                return ZStack {
                    line.stroke(Palette.free, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                    dots.fill(Palette.free)
                    if let h = hover, points.indices.contains(h) {
                        Path { $0.move(to: CGPoint(x: at(points[h]).x, y: 0)); $0.addLine(to: CGPoint(x: at(points[h]).x, y: geo.size.height)) }
                            .stroke(.primary.opacity(0.6), lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let pointer): hover = points.indices.min { abs(at(points[$0]).x - pointer.x) < abs(at(points[$1]).x - pointer.x) }
                    case .ended: hover = nil
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
        }
    }
}
