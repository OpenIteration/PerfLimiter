// PaletteViews.swift: the palette of the Settings window: type a few letters, choose with the arrows,
// Return goes there, Esc goes back to where the keyboard was.
import SwiftUI
import AppKit
import PerfLimiterCore

/// ⌘K in a window that has no other button for it on show.
struct PaletteShortcut: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button("Find a page or a control") { model.openPalette() }
            .keyboardShortcut("k", modifiers: .command)
            .opacity(0).accessibilityHidden(true)
    }
}

/// Over the pages of the Settings window. While it is closed there is nothing in it.
struct PaletteLayer: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var workspace: Workspace
    @Environment(\.textScale) private var textScale
    @Environment(\.feelLevel) private var level
    var body: some View {
        layer.onChange(of: model.settingsVisible) { _, on in if !on { workspace.close() } }      // not waiting there the next time
    }
    @ViewBuilder private var layer: some View {
        if workspace.shown {
            ZStack(alignment: .top) {
                Color.black.opacity(0.22).contentShape(Rectangle()).onTapGesture { workspace.close() }.accessibilityHidden(true)
                PaletteCard(workspace: workspace, facts: model.paletteFacts, run: model.run)
                    .frame(width: 540 * min(textScale, 1.7)).padding(.top, 28).padding(.bottom, 20)
                    .transition(level > .still ? .scale(scale: Feel.arriveFrom, anchor: .top).combined(with: .opacity) : .identity)
            }
            .ignoresSafeArea()
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        }
    }
}

/// While the palette is open, VoiceOver does not wander into the page behind it.
struct QuietUnderPalette: ViewModifier {
    @ObservedObject var workspace: Workspace
    func body(content: Content) -> some View { content.accessibilityHidden(workspace.shown) }
}

struct PaletteCard: View {
    @ObservedObject var workspace: Workspace
    let facts: PaletteFacts
    let run: (PaletteItem) -> Void
    @Environment(\.textScale) private var textScale
    @Environment(\.strongContrast) private var strong

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").scaledFont(.system(size: 15, weight: .medium)).foregroundStyle(.secondary).accessibilityHidden(true)
                PaletteField(text: workspace.query, size: 16 * textScale, spoken: spoken, type: workspace.type) { key in
                    switch key {
                    case .up: workspace.move(-1)
                    case .down: workspace.move(1)
                    case .first: workspace.pick.set(0, of: workspace.hits.count)
                    case .last: workspace.pick.set(workspace.hits.count - 1, of: workspace.hits.count)
                    case .go: if let i = workspace.picked { run(i) }
                    case .leave: workspace.close()
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            Divider()
            if workspace.hits.isEmpty { nothing } else { list }
            Divider()
            HStack(spacing: 14) {
                key("↑↓", "choose"); key("return", "go there"); key("esc", "back")
                Spacer(minLength: 0)
            }
            .scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted).padding(.horizontal, 14).padding(.vertical, 7)
            .accessibilityHidden(true)
        }
        .clipShape(shape)
        .background { shape.fill(Color(nsColor: .windowBackgroundColor)).shadow(color: .black.opacity(0.35), radius: 24, y: 10) }
        .overlay { shape.strokeBorder(.primary.opacity(strong ? 0.8 : 0.16), lineWidth: 1) }
    }

    private func key(_ k: String, _ what: String) -> some View {
        HStack(spacing: 4) {
            Text(k).scaledFont(.system(size: 10, weight: .semibold)).padding(.horizontal, 5).padding(.vertical, 1).background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            Text(what)
        }
        .fixedSize()
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 1) {
                    ForEach(Array(workspace.hits.enumerated()), id: \.element.id) { n, item in
                        PaletteRow(item: item, limit: item.limit(facts), chosen: n == workspace.pick.at) { run(item) }
                            .id(item.id)
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 340 * min(textScale, 1.35)).fixedSize(horizontal: false, vertical: true)
            .onChange(of: workspace.pick.at) { _, at in if workspace.hits.indices.contains(at) { proxy.scrollTo(workspace.hits[at].id) } }
        }
    }
    private var nothing: some View {
        VStack(spacing: 4) {
            Text("Nothing here is called “\(workspace.query)”.").scaledFont(.callout.weight(.medium))
            Text("Try what it does: noise, dim, cycles, uninstall.").scaledFont(.caption).foregroundStyle(Ink.muted)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 26).padding(.horizontal, 14)
    }
    /// Said when the chosen row changes, because the keyboard stays in the text field.
    private var spoken: String {
        guard let i = workspace.picked else { return workspace.query.isEmpty ? "" : "No result" }
        return PaletteRow.spoken(i, i.limit(facts)) + ", \(workspace.pick.at + 1) of \(workspace.hits.count)"
    }
}

struct PaletteRow: View {
    let item: PaletteItem, limit: PaletteLimit?, chosen: Bool
    let run: () -> Void

    static func spoken(_ i: PaletteItem, _ l: PaletteLimit?) -> String {
        ([i.title, i.kind.rawValue] + (i.place.isEmpty ? [] : [i.page == nil ? i.place : "on \(i.place)"]) + (l.map { [$0.text] } ?? [])).joined(separator: ", ")
    }
    private var sign: String {
        switch limit?.kind { case .notHere: "nosign"; case .helper: "lock.shield"; case .busy: "hourglass"; case .off: "switch.2"; default: "flask" }
    }
    var body: some View {
        Button(action: run) {
            HStack(spacing: 10) {
                Image(systemName: item.symbol).scaledFont(.system(size: 12, weight: .medium)).foregroundStyle(chosen ? Color.primary : Ink.button).signColumn()
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).scaledFont(.system(size: 13, weight: .medium)).lineLimit(1)
                    if let limit { Label(limit.text, systemImage: sign).labelStyle(CloseLabel()).scaledFont(.system(size: 10.5)).foregroundStyle(limit.kind == .asks ? Ink.muted : Ink.warning).fixedSize(horizontal: false, vertical: true) }
                    else if item.page == nil, !item.place.isEmpty { Text(item.place).scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted).lineLimit(1) }
                }
                Spacer(minLength: 8)
                Text(item.page != nil && !item.place.isEmpty ? item.place : item.kind.rawValue).scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted).lineLimit(1).layoutPriority(1)
                Image(systemName: "return").scaledFont(.system(size: 10)).foregroundStyle(Ink.muted).opacity(chosen ? 1 : 0)
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background { RoundedRectangle(cornerRadius: LookSize.control, style: .continuous).fill(Color.accentColor.opacity(chosen ? 0.22 : 0)) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(item, limit))
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { run() }
    }
}
private struct CloseLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(alignment: .firstTextBaseline, spacing: 4) { configuration.icon; configuration.title } }
}

/// The text field. AppKit's own, because the arrows, Tab, Return and Esc are then certain to come here, and
/// because it can give the keyboard back to exactly the control that had it.
struct PaletteField: NSViewRepresentable {
    enum Key { case up, down, first, last, go, leave }
    let text: String, size: CGFloat, spoken: String
    let type: (String) -> Void, press: (Key) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> Field {
        let f = Field()
        f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none; f.usesSingleLineMode = true
        f.cell?.isScrollable = true; f.cell?.wraps = false
        f.placeholderString = "Find a page, a control or an app"
        // VoiceOver reads the cell of a text field, not the view.
        for e in [f, f.cell] as [NSAccessibilityProtocol?] {
            e?.setAccessibilityLabel("Find a page, a control or an app")
            e?.setAccessibilityHelp("Arrow keys choose a result, Return goes there, Escape goes back.")
        }
        f.delegate = context.coordinator
        return f
    }
    func updateNSView(_ f: Field, context: Context) {
        let c = context.coordinator
        c.parent = self
        if f.stringValue != text { f.stringValue = text }
        if f.font?.pointSize != size { f.font = .systemFont(ofSize: size) }
        if c.said != spoken {
            c.said = spoken
            // The field's own label is read first, when it takes the keyboard.
            if f.currentEditor() != nil, !spoken.isEmpty { NSAccessibility.post(element: f, notification: .announcementRequested, userInfo: [.announcement: spoken, .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
        }
    }
    /// Whether somebody is typing into the palette of this window right now.
    static func isTyping(in w: NSWindow?) -> Bool { (w?.firstResponder as? NSTextView)?.delegate is Field }
    static func dismantleNSView(_ f: Field, coordinator: Coordinator) { f.giveBack() }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteField, said = ""
        init(_ p: PaletteField) { parent = p }
        func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSTextField { parent.type(f.stringValue) } }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
            guard let k = Self.key(s) else { return false }
            parent.press(k)
            return true
        }
        /// Tab stays in the palette: behind it are controls that cannot be seen well.
        static func key(_ s: Selector) -> Key? {
            switch s {
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)): return .up
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): return .down
            case #selector(NSResponder.moveToBeginningOfDocument(_:)), #selector(NSResponder.scrollToBeginningOfDocument(_:)), #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)): return .first
            case #selector(NSResponder.moveToEndOfDocument(_:)), #selector(NSResponder.scrollToEndOfDocument(_:)), #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)): return .last
            case #selector(NSResponder.insertNewline(_:)): return .go
            case #selector(NSResponder.cancelOperation(_:)): return .leave
            default: return nil
            }
        }
    }

    final class Field: NSTextField {
        private weak var before: NSResponder?, home: NSWindow?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let w = window, home == nil else { return }
            home = w
            // Of a text field that is being edited its editor has the keyboard, and that one is shared.
            let r = w.firstResponder
            before = ((r as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSResponder : nil }) ?? r
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { if let self, let w = self.window { w.makeFirstResponder(self) } } }
        }
        /// The keyboard goes back to the control that had it, if that is still in the window and nothing else took it.
        func giveBack() {
            guard let w = home else { return }
            let mine = w.firstResponder === self || currentEditor() != nil || w.firstResponder === w
            home = nil
            guard mine else { return }
            if let v = before as? NSView, v.window === w { w.makeFirstResponder(v) } else { w.makeFirstResponder(nil) }
        }
    }
}
