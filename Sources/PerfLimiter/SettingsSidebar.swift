// SettingsSidebar.swift: the pages of the Settings window, grouped in a sidebar that can be
// searched. The raw values are the old tab tags, so saved and linked selections still open.
import SwiftUI
import PerfLimiterCore

enum SettingsGroup: String, CaseIterable {
    case workspace = "Workspace"
    case control = "Controls"
    case watch = "Records"
    case app = "Settings"
    case advanced = "Advanced"
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, limits, profiles, goals, ai, optimize, battery, history, replay, hardware, monitor, check, helper, about, support, assistant

    var id: String { rawValue }

    /// The names of the places, for a link that uses them.
    static let aliases = ["now": "monitor", "settings": "general"]
    /// An unknown tag opens General rather than an empty window.
    static func from(_ tag: String) -> SettingsPage { SettingsPage(rawValue: tag) ?? aliases[tag].flatMap(SettingsPage.init) ?? .general }

    var title: String {
        switch self {
        case .general: return "General"
        case .limits: return "Limits"
        case .profiles: return "Profiles"
        case .goals: return "Goals"
        case .ai: return "AI models"
        case .optimize: return "Optimize"
        case .battery: return "Battery"
        case .history: return "History"
        case .replay: return "Replay"
        case .hardware: return "Hardware"
        case .monitor: return "Now"
        case .check: return "Check"
        case .helper: return "Helper"
        case .about: return "How it works"
        case .support: return "Support"
        case .assistant: return "AI Assistant"
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .limits: return "slider.horizontal.3"
        case .profiles: return "square.stack"
        case .goals: return "target"
        case .ai: return "memorychip"
        case .optimize: return "wand.and.stars"
        case .battery: return "battery.75percent"
        case .history: return "chart.xyaxis.line"
        case .replay: return "clock.arrow.circlepath"
        case .hardware: return "fan"
        case .monitor: return "waveform.path.ecg"
        case .check: return "checkmark.seal"
        case .helper: return "lock.shield"
        case .about: return "info.circle"
        case .support: return "mug.fill"
        case .assistant: return "bubble.left.and.text.bubble.right"
        }
    }
    var group: SettingsGroup {
        switch self {
        case .monitor, .goals, .replay, .hardware: return .workspace
        case .limits, .profiles, .optimize, .ai, .battery: return .control
        case .history, .check: return .watch
        case .general, .helper, .about, .support: return .app
        case .assistant: return .advanced
        }
    }
    /// Words somebody might look for that are on the page but not in its title.
    var keywords: [String] {
        switch self {
        case .general: return ["login", "menu bar", "text size", "appearance", "depth", "pointer", "motion", "restore", "uninstall", "disable", "restart", "brightness", "night shift", "refresh rate", "sleep", "keep awake", "charging sound"]
        case .limits: return ["cpu", "gpu", "watts", "calibrate", "low power mode", "efficiency cores", "fan speed", "pause", "sustained performance", "extra brightness"]
        case .profiles: return ["preset", "schedule", "time window", "quiet", "gaming", "battery saver"]
        case .goals: return ["build", "video export", "deadline", "local ai", "gaming", "quiet", "preview"]
        case .ai: return ["model", "llm", "memory", "gpu memory", "fit"]
        case .optimize: return ["automatic", "battery level", "saver", "desk profile", "thresholds"]
        case .battery: return ["charge", "health", "cycles", "reminder", "charge limit", "adapter"]
        case .history: return ["chart", "export", "csv", "what changed", "energy", "compare", "did it help"]
        case .replay: return ["time", "past", "earlier", "what changed", "timeline", "go back", "pin", "moment"]
        case .hardware: return ["fans", "sensors", "chip", "displays"]
        case .monitor: return ["monitor", "dashboard", "live", "usage", "power", "temperature", "neural engine", "memory", "cores"]
        case .check: return ["test", "verify", "what works"]
        case .helper: return ["install", "update", "administrator", "daemon", "powermetrics"]
        case .about: return ["controls", "catalog", "tradeoff", "reset", "real", "approximate", "experimental", "version", "licence", "source"]
        case .support: return ["beer", "donate", "tip"]
        case .assistant: return ["ask", "chat", "assistant", "denbox", "language model", "question", "advanced"]
        }
    }

    func matches(_ search: String) -> Bool {
        let wanted = search.trimmingCharacters(in: .whitespaces)
        if wanted.isEmpty { return true }
        return ([title] + keywords).contains { $0.localizedCaseInsensitiveContains(wanted) }
    }

    private static let index = PaletteIndex(PaletteItems.controls.map(\.item) + PaletteItems.settings
        + PaletteItems.onPage.sorted { $0.key < $1.key }.map { PaletteItem(id: $0.key, title: "", symbol: "", kind: .page, target: .page($0.key, nil), words: $0.value) })
    /// The pages for a search. Where no page carries the word itself, those with a control that ⌘K would find for it,
    /// so that the two searches of this window never disagree.
    static func found(_ search: String) -> [SettingsPage] {
        let named = allCases.filter { $0.matches(search) }
        if !named.isEmpty { return named }
        let pages = index.find(search).compactMap { $0.page.flatMap(find) }
        return allCases.filter(pages.contains)
    }
    static func listed(_ group: SettingsGroup, search: String) -> [SettingsPage] {
        let pages = found(search).filter { $0.place == group }
        return group == .workspace ? pages.sorted { places.firstIndex(of: $0.rawValue)! < places.firstIndex(of: $1.rawValue)! } : pages
    }

    /// The places people go to most, in this order and first in the list. Named by id: one that this version does not
    /// have is passed over, and one that comes later stands here without another change.
    static let places = ["monitor", "goals", "replay", "hardware"]
    var place: SettingsGroup { Self.places.contains(rawValue) ? .workspace : group == .workspace ? .watch : group }
}

extension SidebarRow {
    /// The rows as the list shows them, from top to bottom.
    static func shown(_ search: String) -> [SidebarRow] {
        let apps = AppsRow.matches(search)
        return SettingsGroup.allCases.flatMap { g in rows(SettingsPage.listed(g, search: search), apps: g == .workspace && apps) }
    }
    /// Where Return in the search goes: the page of that name, then one whose name begins so, then the first in the list.
    static func best(_ search: String) -> SidebarRow? {
        let wanted = search.trimmingCharacters(in: .whitespaces).lowercased()
        if wanted.isEmpty { return nil }
        let all = shown(search)
        return all.first { $0.name.lowercased() == wanted } ?? all.first { $0.name.lowercased().hasPrefix(wanted) } ?? all.first
    }
    private var name: String {
        switch self {
        case .page(let p): return p.title
        case .apps: return "Apps"
        }
    }
}

struct SettingsSidebar: View {
    @Binding var selection: String
    @Binding var search: String
    var openApps: () -> Void = {}
    @Environment(\.textScale) private var textScale
    @StateObject private var stop = AppsStop()

    var body: some View {
        let apps = AppsRow.matches(search), none = !apps && SettingsPage.found(search).isEmpty
        List(selection: Binding(get: { stop.on(selection) ? .apps : .page(SettingsPage.from(selection)) }, set: choose)) {
            ForEach(SettingsGroup.allCases, id: \.self) { group in
                let pages = SettingsPage.listed(group, search: search), withApps = group == .workspace && apps
                if !pages.isEmpty || withApps {
                    Section(group.rawValue) {
                        ForEach(SidebarRow.rows(pages, apps: withApps), id: \.self) { row in
                            switch row {
                            case .page(let p): PageLabel(page: p, chosen: !stop.on(selection) && p == SettingsPage.from(selection)).scaledFont(.body).tag(row)
                            case .apps: AppsRow(open: openApps).tag(row)
                            }
                        }
                    }
                }
            }
            if none { Text("No page matches “\(search)”.").scaledFont(.caption).foregroundStyle(Ink.muted) }
        }
        // The arrows only stop at Apps; a window that opened on the way past would be in the way.
        .onKeyPress(keys: [.return, .space]) { _ in
            guard stop.on(selection) else { return .ignored }
            openApps(); return .handled
        }
        .listStyle(.sidebar)
        .searchable(text: $search, placement: .sidebar, prompt: "Search settings")
        .onSubmit(of: .search) {
            switch SidebarRow.best(search) {
            case .page(let p)?: selection = p.rawValue
            case .apps?: openApps()
            case nil: break
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { SidebarFoot() }
        .navigationSplitViewColumnWidth(min: 170, ideal: 190 * min(textScale, 1.3), max: 260)
    }

    private func choose(_ row: SidebarRow?) {
        switch row {
        case .page(let p)?: stop.at = nil; selection = p.rawValue
        case .apps?: stop.at = selection
        case nil: break
        }
    }
}
