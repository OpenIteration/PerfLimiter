// Landing.swift: a page scrolls to the control somebody asked for, marks it for a moment and tells VoiceOver.
import SwiftUI
import PerfLimiterCore

private struct LandedSpotKey: EnvironmentKey { static let defaultValue: PaletteSpot? = nil }
extension EnvironmentValues {
    /// The control that is marked right now.
    var landedSpot: PaletteSpot? {
        get { self[LandedSpotKey.self] }
        set { self[LandedSpotKey.self] = newValue }
    }
}

extension View {
    /// Marks the place of a control on its page. Each spot stands once in the Settings window.
    func spot(_ s: PaletteSpot) -> some View { modifier(SpotMark(spot: s)) }
    /// Around the pages of the Settings window.
    func landsOnSpots(_ workspace: Workspace, page: SettingsPage) -> some View { modifier(LandsOnSpots(workspace: workspace, page: page)) }
}

struct SpotMark: ViewModifier {
    let spot: PaletteSpot
    /// The spot marked last, for the tests: it only gets here from a control that is really on the page.
    @MainActor static var last: PaletteSpot?
    @Environment(\.landedSpot) private var landed
    @Environment(\.feelLevel) private var level
    @Environment(\.strongContrast) private var strong
    @AccessibilityFocusState private var spoken: Bool
    func body(content: Content) -> some View {
        let here = landed == spot
        content
            .background {
                let shape = RoundedRectangle(cornerRadius: LookSize.control, style: .continuous)
                shape.fill(Color.accentColor.opacity(0.16)).overlay(shape.strokeBorder(Color.accentColor.opacity(strong ? 1 : 0.7), lineWidth: strong ? 2 : 1))
                    .padding(.horizontal, -8).padding(.vertical, -5)
                    .opacity(here ? 1 : 0).animation(level > .still ? Feel.calm.animation : nil, value: here)
                    .accessibilityHidden(true)
            }
            .background { if here { BringsIntoView(smoothly: level > .still) } }
            .accessibilityFocused($spoken)
            .onChange(of: here) { _, on in if on { spoken = true; SpotMark.last = spot } }
    }
}

/// Scrolls the page so that the place it lies behind is in the middle. (Measured on macOS 27.3: ScrollViewReader does not
/// move a grouped Form to a section's title.) It is there only while a control is marked, and works once.
struct BringsIntoView: NSViewRepresentable {
    let smoothly: Bool
    /// Its upper edge goes to the top of the page, for something taller than a control.
    var top = false
    func makeNSView(context: Context) -> Bringer { let v = Bringer(); v.smoothly = smoothly; v.top = top; return v }
    func updateNSView(_ v: Bringer, context: Context) {}

    final class Bringer: NSView {
        var smoothly = false, top = false
        private var done = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Its place is known after the layout pass that is under way.
            if window != nil { DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.bring() } } }
        }
        private func bring() {
            guard !done, let scroll = enclosingScrollView, let page = scroll.documentView else { return }
            done = true
            let clip = scroll.contentView, here = convert(bounds, to: page), inset = clip.contentInsets
            let seen = clip.bounds.height - inset.top - inset.bottom
            guard seen > 0 else { return }
            // It begins in the upper part of what is seen already: a page that was just opened does not move under somebody's eyes.
            if top, (0...seen / 3).contains(here.minY - clip.bounds.minY - inset.top) { return }
            let most = page.frame.height - clip.bounds.height + inset.bottom
            let y = min(max(top ? here.minY - inset.top - 40 : here.midY - inset.top - seen / 2, -inset.top), max(most, -inset.top))
            guard abs(y - clip.bounds.minY) > 1 else { return }
            let to = NSPoint(x: clip.bounds.minX, y: y)
            if smoothly {
                NSAnimationContext.runAnimationGroup { c in c.duration = Feel.calm.duration; clip.animator().setBoundsOrigin(to) } completionHandler: { [weak scroll] in MainActor.assumeIsolated { if let scroll { scroll.reflectScrolledClipView(scroll.contentView) } } }
            } else { clip.scroll(to: to); scroll.reflectScrolledClipView(clip) }
        }
    }
}

/// Which control is marked. Kept here, so that a mark draws the marked rows again and nothing else.
@MainActor private final class Marked: ObservableObject { @Published var spot: PaletteSpot? }

private struct LandsOnSpots: ViewModifier {
    @ObservedObject var workspace: Workspace
    let page: SettingsPage
    @StateObject private var marked = Marked()

    func body(content: Content) -> some View {
        content.environment(\.landedSpot, marked.spot)
            // Starts with a new place to go to, and ends with the page.
            .task(id: workspace.landing) {
                guard let l = workspace.landing else { return }
                marked.spot = nil                                               // the same place asked for again is marked again
                try? await Task.sleep(nanoseconds: 120_000_000)                // the page builds its rows first
                if Task.isCancelled { return }
                marked.spot = l.spot
                // Long enough to find it. The mark is then gone by itself, once.
                try? await Task.sleep(nanoseconds: 2_600_000_000)
                if marked.spot == l.spot { marked.spot = nil }
                if !Task.isCancelled { workspace.landed(l) }
            }
            .onChange(of: page) { _, _ in marked.spot = nil }
    }
}
