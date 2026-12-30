// PageHead.swift: the head of a page in Settings: its sign in a hexagon, and what the page is for in one line.
//
// It belongs to the lively look, like the honeycomb. The sign comes up when another page is chosen and then stands still.
import SwiftUI
import PerfLimiterCore

extension SettingsPage {
    /// What the page is for. The name of the page stands in the title of the window.
    var purpose: String {
        switch self {
        case .general: return "How PerfLimiter starts, looks and gives the Mac back"
        case .limits: return "How much of the CPU, the GPU and the fans may be used"
        case .profiles: return "Sets of levels that you can switch between"
        case .goals: return "Say what matters, and see what it takes"
        case .ai: return "Models that run on this Mac"
        case .optimize: return "Levels that follow what the Mac is doing"
        case .battery: return "Charge, health and reminders"
        case .history: return "What the Mac did, minute by minute"
        case .replay: return "Go back to a moment and look around"
        case .hardware: return "Fans, sensors and what this Mac reports"
        case .monitor: return "Every reading, live"
        case .check: return "See what works on this Mac"
        case .helper: return "The small program that applies the limits"
        case .about: return "What each limit really does"
        case .support: return "PerfLimiter is free. A beer is welcome"
        case .assistant: return "Ask about this Mac. You decide what changes"
        }
    }
    var tint: (Color, Color) {
        switch self {
        case .limits, .optimize, .goals: return (Color(red: 0.16, green: 0.42, blue: 1), Color(red: 0.55, green: 0.27, blue: 0.98))
        case .profiles, .ai, .replay, .assistant: return (Color(red: 0.5, green: 0.27, blue: 0.95), Color(red: 0.8, green: 0.28, blue: 0.72))
        case .battery, .check: return (Color(red: 0.08, green: 0.58, blue: 0.36), Color(red: 0.05, green: 0.52, blue: 0.62))
        case .hardware, .monitor, .history: return (Color(red: 0.04, green: 0.52, blue: 0.6), Color(red: 0.12, green: 0.42, blue: 0.9))
        case .support: return (Color(red: 0.86, green: 0.48, blue: 0.02), Color(red: 0.85, green: 0.3, blue: 0.25))
        case .general, .helper, .about: return (Color(red: 0.3, green: 0.36, blue: 0.5), Color(red: 0.36, green: 0.32, blue: 0.62))
        }
    }
}

struct PageHead: View {
    let page: SettingsPage
    @Environment(\.livelyLook) private var lively
    /// These two fill the window with a machine or a time line, and need its whole height.
    static let without: Set<SettingsPage> = [.hardware, .replay]
    var body: some View { if lively && !Self.without.contains(page) { Head(page: page) } }

    @MainActor private final class Shown: ObservableObject { @Published var page: SettingsPage? }
    private struct Head: View {
        let page: SettingsPage
        @StateObject private var shown = Shown()
        @Environment(\.feelLevel) private var level
        @Environment(\.textScale) private var scale
        var body: some View {
            let up = shown.page == page || level == .still, fill = LinearGradient(colors: [page.tint.0, page.tint.1], startPoint: .topLeading, endPoint: .bottomTrailing), high = 38 * min(scale, 1.4)
            HStack(spacing: 11) {
                HexShape(corner: 5).fill(fill)
                    .overlay { HexShape(corner: 5).strokeBorder(.white.opacity(0.28), lineWidth: 1) }
                    .overlay { Image(systemName: page.symbol).font(.system(size: 15 * min(scale, 1.4), weight: .semibold)).foregroundStyle(.white) }
                    .frame(width: high / HexShape.ratio, height: high)
                    .scaleEffect(up ? 1 : 0.6).rotationEffect(.degrees(up ? 0 : -30))
                    .accessibilityHidden(true)
                Text(page.purpose).scaledFont(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
            .background(alignment: .trailing) { trail(fill) }
            .clipped()
            .animation(level > .still && up ? Feel.pop.animation : nil, value: up)
            .onAppear { [shown] in shown.page = page }
            .onChange(of: page) { [shown] _, p in DispatchQueue.main.async { shown.page = p } }
        }
        /// A small honeycomb that fades out behind the words, whole cells in two rows.
        private func trail(_ fill: LinearGradient) -> some View {
            let w = 22 * min(scale, 1.4), gap = 3.0, step = w * HexShape.ratio * 0.75 + gap * 0.866
            return HStack(spacing: (gap - w) / 2) {
                ForEach(0..<10, id: \.self) { i in
                    HexShape(corner: 3).fill(fill).opacity(0.04 + Double(i) * 0.03).frame(width: w, height: w * HexShape.ratio).offset(y: (i.isMultiple(of: 2) ? -0.5 : 0.5) * step)
                }
            }
            .padding(.trailing, 14).accessibilityHidden(true)
        }
    }
}
