// SidebarParts.swift: what the Settings list has besides its pages: the way to the Apps window, the
// palette's button and the last change that can be taken back.
import SwiftUI
import PerfLimiterCore

/// What the keyboard can stop at in the list.
enum SidebarRow: Hashable {
    case page(SettingsPage), apps
    /// Apps stand after Now, or first when a search has left Now out.
    static func rows(_ pages: [SettingsPage], apps: Bool) -> [SidebarRow] {
        var out = pages.map(SidebarRow.page)
        if apps { out.insert(.apps, at: pages.first == .monitor ? 1 : 0) }
        return out
    }
}
/// The keyboard stands on Apps while a page is still shown. It is over as soon as another page is.
@MainActor final class AppsStop: ObservableObject {
    @Published var at: String?
    func on(_ selection: String) -> Bool { at == selection }
}

/// Apps have a window of their own, so this row opens it and the chosen page stays: with a click, or with Return on it.
struct AppsRow: View {
    let open: () -> Void
    static func matches(_ search: String) -> Bool {
        let wanted = search.trimmingCharacters(in: .whitespaces)
        return wanted.isEmpty || ([PaletteItems.openApps.title] + PaletteItems.openApps.words).contains { $0.localizedCaseInsensitiveContains(wanted) }
    }
    var body: some View {
        Button(action: open) {
            HStack(spacing: 4) {
                PageLabel(title: "Apps", symbol: "macwindow")
                Image(systemName: "arrow.up.forward").scaledFont(.system(size: 9, weight: .semibold)).foregroundStyle(Ink.muted).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).scaledFont(.body)
        .help("Every running app, its CPU budget and its memory alert, in a window of its own (⇧⌘A).")
        .accessibilityLabel("Apps").accessibilityHint("Opens the Apps window.")
    }
}

/// Under the list. The model is optional here, because pictures draw the list without one.
struct SidebarFoot: View {
    @Environment(\.sidebarFoot) private var foot
    var body: some View {
        if let foot { Foot(workspace: foot.workspace, find: foot.find, undo: foot.undo) }
    }
    private struct Foot: View {
        @ObservedObject var workspace: Workspace
        let find: () -> Void, undo: () -> Void
        var body: some View {
            VStack(alignment: .leading, spacing: 7) {
                if let c = workspace.trail.last {
                    Button(action: undo) { Label { Text("Undo: \(c.title)").lineLimit(2).multilineTextAlignment(.leading) } icon: { Image(systemName: "arrow.uturn.left").givesWay() } }
                        .help(OwnSettings.back(c) + " (⌘Z)").accessibilityHint(OwnSettings.back(c))
                }
                Button(action: find) {
                    ViewThatFits(in: .horizontal) { row(keys: true); row(keys: false) }.contentShape(Rectangle())
                }
                .help("Finds a page, a control, a setting or an app, and goes there.").accessibilityLabel("Find anything").accessibilityHint("Command K")
            }
            .quietBubble().scaledFont(.system(size: 11.5))
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 10)
            .background(alignment: .top) { Divider() }.background(.background)        // the list scrolls behind it
        }
        /// With large text in a narrow list the keys give way to the name.
        private func row(keys: Bool) -> some View {
            HStack(spacing: 4) {
                Label { Text("Find anything").lineLimit(1) } icon: { Image(systemName: "magnifyingglass").givesWay() }
                Spacer(minLength: 4)
                if keys { Text("⌘K").foregroundStyle(Ink.muted).fixedSize() }
            }
        }
    }
}

struct SidebarActions { let workspace: Workspace, find: () -> Void, undo: () -> Void }
private struct SidebarFootKey: EnvironmentKey { static let defaultValue: SidebarActions? = nil }
extension EnvironmentValues {
    var sidebarFoot: SidebarActions? {
        get { self[SidebarFootKey.self] }
        set { self[SidebarFootKey.self] = newValue }
    }
}
