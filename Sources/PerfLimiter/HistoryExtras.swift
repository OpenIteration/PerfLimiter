// HistoryExtras.swift: the "What changed?" list, and the GPU limit beside the GPU power.
import SwiftUI
import PerfLimiterCore

struct HistoryEventList: View {
    let events: [HistoryEvent]
    let time: (Date) -> String
    @StateObject private var chosen = Choice()
    final class Choice: ObservableObject {
        @Published var kind: HistoryEvent.Kind?
        @Published var all = false
    }
    static let short = 8

    var body: some View {
        let list = events.newestFirst(of: chosen.kind)
        Picker("Kind", selection: $chosen.kind) {
            Text("All").tag(HistoryEvent.Kind?.none)
            ForEach(HistoryEvent.Kind.listed, id: \.self) { Text($0.title).tag(HistoryEvent.Kind?.some($0)) }
        }
        if list.isEmpty {
            Text(chosen.kind == nil ? "No changes were recorded in this time." : "Nothing of this kind in this time.")
                .scaledFont(.caption).foregroundStyle(Ink.muted)
        }
        ForEach(chosen.all ? list : Array(list.prefix(Self.short))) { e in
            HStack(alignment: .top) {
                Text(time(e.time)).scaledFont(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
                Text(e.text).scaledFont(.caption)
            }
            .accessibilityElement(children: .combine)
        }
        if list.count > Self.short {
            Toggle("Show all \(list.count)", isOn: $chosen.all).toggleStyle(.checkbox).scaledFont(.caption)
        }
    }
}

/// GPU power seen (solid) and the power target held (dashed), on one scale. Nothing is drawn
/// where there is no reading, and nothing as a target while there was none.
struct GPUAskedAndSeen: View {
    let seen: HistoryView, held: HistoryView, asked: HistoryView

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if held.peak != nil {
                let top = max(seen.peak ?? 1, held.peak ?? 1) * 1.1
                GeometryReader { geo in
                    ZStack {
                        line(seen, top: top, size: geo.size).stroke(Palette.gpu, lineWidth: 1.5)
                        line(held, top: top, size: geo.size).stroke(Palette.limited, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                }
                .frame(height: 50).accessibilityHidden(true)
                Text("Solid: GPU power seen. Dashed: the power target held"
                     + (asked.min.map { ", asked for as \(Int($0.rounded())) to \(Int((asked.peak ?? $0).rounded())) %" } ?? "") + ".")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
            }
            if let last = UserDefaults.standard.string(forKey: "gpu.lastThroughput") { Text(last).scaledFont(.caption).foregroundStyle(Ink.muted) }
        }
    }

    private func line(_ v: HistoryView, top: Double, size: CGSize) -> Path {
        var p = Path(), drawing = false
        let w = size.width / CGFloat(max(v.points.count, 1))
        for (i, point) in v.points.enumerated() {
            guard let s = point.stat else { drawing = false; continue }
            let at = CGPoint(x: CGFloat(i) * w, y: size.height * (1 - CGFloat(min(s.mean / top, 1))))
            if drawing { p.addLine(to: at) } else { p.move(to: at); drawing = true }
            p.addLine(to: CGPoint(x: at.x + w, y: at.y))           // one point wide, so a single reading shows
        }
        return p
    }
}
