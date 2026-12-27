// SettingsUndo.swift: taking back the last change of PerfLimiter's own settings.
//
// Only settings that a person alone changes, and whose old value is known, are here. Limits, fans, GPU
// memory and budgets are not: they have their own way back, and an old level put back later could
// surprise. What deletes something (a shorter history) is not here either, because undo could not help.
import SwiftUI
import AppKit
import PerfLimiterCore

@MainActor struct OwnSetting {
    let id: String, title: String
    let read: (AppModel) -> AnyHashable
    let write: (AppModel, AnyHashable) -> Void
    let words: (AnyHashable) -> String

    static func one<V: Hashable>(_ id: String, _ title: String, _ key: ReferenceWritableKeyPath<AppModel, V>, _ words: @escaping (V) -> String) -> OwnSetting {
        OwnSetting(id: id, title: title, read: { $0[keyPath: key] }, write: { m, v in if let v = v.base as? V { m[keyPath: key] = v } }, words: { ($0.base as? V).map(words) ?? "" })
    }
    static func onOff(_ id: String, _ title: String, _ key: ReferenceWritableKeyPath<AppModel, Bool>) -> OwnSetting { one(id, title, key) { $0 ? "on" : "off" } }
}

@MainActor enum OwnSettings {
    static let all: [OwnSetting] = [
        .one("textSize", "Text size", \.textSize) { $0.title },
        .one("appearance", "Appearance", \.appearance) { $0.title },
        OwnSetting(id: "depth", title: "Depth that follows the pointer", read: { _ in FeelState.shared.wanted }, write: { _, v in if let v = v.base as? Bool { FeelState.shared.wanted = v } },
                   words: { ($0.base as? Bool) == true ? "on" : "off" }),
        .one("menuBarStyle", "Menu bar", \.menuBarStyle) { ["icon": "icon only", "cpu": "CPU %", "cpugpu": "CPU % and GPU %", "stacked": "two lines"][$0] ?? $0 },
        .one("menuBarExtras", "Also in the menu bar", \.menuBarExtras) { v in v.isEmpty ? "nothing more" : MenuBarReading.allCases.filter(v.contains).map(\.title).joined(separator: ", ") },
        .one("panelChoice", "Readings in the panel", \.panelChoice) { v in
            let left = PanelSensor.allCases.count - v.hidden.count
            return (v.pinned.isEmpty ? "no meters" : v.pinned.map(\.title).joined(separator: ", ")) + ", \(left) small"
        },
        .onOff("chargingSound", "Sound for the power adapter", \.chargingSound),
        .onOff("slowOnBattery", "Read less often on battery", \.slowOnBattery),
        .onOff("supportButton", "“Buy me a beer” in the panel", \.showSupportButton),
        .one("reminderLevel", "Charge reminder level", \.chargeReminderTarget) { "\(Int($0)) %" },
        OwnSetting(id: "shortcuts", title: "Shortcuts", read: { $0.shortcuts }, write: { m, v in if let v = v.base as? [ShortcutAction: Shortcut] { m.setShortcuts(v) } },
                   words: { let n = ($0.base as? [ShortcutAction: Shortcut])?.count ?? 0; return n == 0 ? "none" : n == 1 ? "one set" : "\(n) set" }),
    ]
    static func values(_ m: AppModel) -> [AnyHashable] { all.map { $0.read(m) } }
    /// "Back to Standard."
    static func back(_ c: UndoTrail<AnyHashable>.Change) -> String {
        guard let s = all.first(where: { $0.id == c.setting }) else { return "" }
        let before = s.words(c.before)
        if before != s.words(c.after) { return "Back to \(before)" }
        // The short words are the same, so they would not say what comes back.
        if let b = c.before.base as? PanelChoice, let a = c.after.base as? PanelChoice, b.hidden == a.hidden { return "Back to the order before" }
        return c.setting == "shortcuts" ? "Back to the keys before" : "Back to the readings before"
    }
}

extension AppModel {
    func setShortcuts(_ all: [ShortcutAction: Shortcut]) {
        for a in ShortcutAction.allCases where shortcuts[a] != all[a] { setShortcut(a, all[a]) }
    }
    /// The settings before and after, in the order of `OwnSettings.all`.
    func noteSettings(from before: [AnyHashable], to after: [AnyHashable], undo: UndoManager?) {
        for (i, s) in OwnSettings.all.enumerated() where before.indices.contains(i) && after.indices.contains(i) && before[i] != after[i] {
            // Told already by the panel, or it is the undo itself.
            if workspace.noted[s.id] != after[i] {
                workspace.noted[s.id] = after[i]
                workspace.trail.note(s.id, title: s.title, from: before[i], to: after[i], at: ProcessInfo.processInfo.systemUptime)
            }
        }
        if let undo { offerInEditMenu(undo) }
        // A change that went back by itself, or fell off the end of the list, leaves no dead entry in the Edit menu.
        let left = Set(workspace.trail.changes.map(\.id))
        for id in workspace.tickets.keys where !left.contains(id) { workspace.tickets.removeValue(forKey: id)?.used() }
    }
    /// The Edit menu and ⌘Z, for every change that has no entry there yet, oldest first. Typing in a text field uses the
    /// same list, so the newest of both comes first.
    func offerInEditMenu(_ undo: UndoManager) {
        for c in workspace.trail.changes where workspace.tickets[c.id] == nil {
            let t = UndoTicket(undo), id = c.id
            workspace.tickets[id] = t
            // Each is a step of its own, also when several are added in one go.
            let alone = undo.groupsByEvent && undo.groupingLevel == 0
            if alone { undo.groupsByEvent = false; undo.beginUndoGrouping() }
            undo.registerUndo(withTarget: t) { [weak self] _ in MainActor.assumeIsolated { self?.undoSetting(id) } }
            undo.setActionName(c.title)
            if alone { undo.endUndoGrouping(); undo.groupsByEvent = true }
        }
    }
    /// A choice made in the panel. It is noted here, because the Settings window that watches for changes may not exist yet.
    func arrangePanel(_ change: (inout PanelChoice) -> Void) {
        let before = OwnSettings.values(self)
        change(&panelChoice)
        noteSettings(from: before, to: OwnSettings.values(self), undo: nil)
    }
    func undoLastSetting() { if let c = workspace.trail.last { undoSetting(c.id) } }
    /// One that was already taken back, or that something newer replaced, does nothing.
    func undoSetting(_ id: Int) {
        workspace.tickets.removeValue(forKey: id)?.used()
        guard let c = workspace.trail.takeBack(id, now: { s in OwnSettings.all.first { $0.id == s }?.read(self) }), let s = OwnSettings.all.first(where: { $0.id == c.setting }) else { return }
        workspace.noted[s.id] = c.before
        s.write(self, c.before)
        say("\(c.title): \(OwnSettings.back(c)).")
    }
}

/// One entry of the Edit menu's list, so that a change taken back with a button leaves no dead entry there.
@MainActor final class UndoTicket {
    private weak var undo: UndoManager?
    init(_ u: UndoManager) { undo = u }
    func used() { if let undo, !undo.isUndoing { undo.removeAllActions(withTarget: self) } }
}

/// Notices a change of these settings, wherever it was made, as the window works itself out again anyway.
struct NotesSettings: ViewModifier {
    @EnvironmentObject var model: AppModel
    @ObservedObject var feel = FeelState.shared
    @Environment(\.undoManager) private var undo
    func body(content: Content) -> some View {
        content.onChange(of: OwnSettings.values(model)) { old, new in model.noteSettings(from: old, to: new, undo: undo) }
            // What was changed in the panel before this window was there.
            .onChange(of: undo.map(ObjectIdentifier.init), initial: true) { if let undo { model.offerInEditMenu(undo) } }
    }
}
