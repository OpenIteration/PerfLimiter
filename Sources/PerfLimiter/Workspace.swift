// Workspace.swift: where the Settings window is: the palette (⌘K), the place it goes to, and the last
// change that can be taken back. Kept apart from AppModel, so a keystroke draws only the palette again.
import SwiftUI
import AppKit
import Combine
import PerfLimiterCore
import PerfLimiterShared

@MainActor final class Workspace: ObservableObject {
    // The palette
    @Published private(set) var shown = false
    @Published private(set) var query = ""
    @Published private(set) var hits: [PaletteItem] = []
    @Published var pick = PalettePick()
    private var index = PaletteIndex([])

    /// The change that the undo row of the open palette names. A newer one may come before the row is chosen.
    private(set) var undoRow: Int?

    /// `items` as they are now; they stay the same while the palette is open.
    func open(_ items: [PaletteItem]) {
        undoRow = trail.last?.id
        index = PaletteIndex(items)
        shown = true
        type("")
    }
    func close() { if shown { shown = false; query = ""; hits = []; undoRow = nil; index = PaletteIndex([]); pick.reset() } }
    func type(_ text: String) {
        query = text
        let blank = text.allSatisfy(\.isWhitespace)
        hits = blank ? PaletteItems.first.compactMap { id in index.items.first { $0.id == id } } : index.find(text)
        pick.reset()
    }
    func move(_ by: Int) { pick.move(by, of: hits.count) }
    var picked: PaletteItem? { hits.indices.contains(pick.at) ? hits[pick.at] : nil }

    // Going to a place
    struct Landing: Equatable { var spot: PaletteSpot, id: Int }
    /// The place asked for last. The page takes it when it is on screen.
    @Published private(set) var landing: Landing?
    private var landings = 0
    func land(on spot: PaletteSpot?) {
        landings += 1
        landing = spot.map { Landing(spot: $0, id: landings) }
    }
    /// The page has shown it: coming back to the page later does not jump there again.
    func landed(_ l: Landing) { if landing == l { landing = nil } }

    // Taking back (SettingsUndo.swift)
    @Published var trail = UndoTrail<AnyHashable>()
    /// The value of each setting that is on the list or was put back, so that a change is told once, whoever saw it first.
    var noted: [String: AnyHashable] = [:]
    var tickets: [Int: UndoTicket] = [:]
    /// Waits for the helper's answer to "Switch limits off".
    var answer: AnyCancellable?
}

extension SettingsPage {
    /// Nil for a page this version does not have, so that a list may name one that comes later.
    static func find(_ id: String) -> SettingsPage? { SettingsPage(rawValue: id) }
}

extension AppModel {
    // MARK: what can be found

    var paletteFacts: PaletteFacts {
        PaletteFacts(helper: helperAccess, gpuCap: chip.hasGPUPowerCap, fan: chip.fanCount > 0, battery: !battery.hasArrived || battery.facts.hasBattery, xdr: ExtraBrightness.supported,
                     gpuMemory: gpuMemoryRange != nil, sustained: overclockAvailable || overclockOn, allowed: consent.allowed, checking: checking, pausing: config.dutyCycleEnabled, heldBack: helperStatus?.heldBack != nil)
    }
    var paletteItems: [PaletteItem] {
        var out = SettingsPage.allCases.map {
            PaletteItem(id: "page." + $0.rawValue, title: $0.title, symbol: $0.symbol, kind: .page, target: .page($0.rawValue, nil),
                        words: $0.keywords + (PaletteItems.onPage[$0.rawValue] ?? []) + ($0 == .profiles ? profiles.settings.profiles.map(\.name) : []))
        }
        out.insert(PaletteItems.openApps, at: min(1, out.count))
        for var i in PaletteItems.controls.map(\.item) + PaletteItems.settings {
            guard let page = i.page.flatMap(SettingsPage.find) else { continue }          // never a result that leads nowhere
            i.place = page.title
            out.append(i)
        }
        if let c = workspace.trail.last { out.append(PaletteItems.undo("Undo: " + c.title, OwnSettings.back(c))) }
        if config.enabled { out.append(helperReachable ? PaletteItems.limitsOff : PaletteItems.limitsOffUnanswered) }
        out.append(PaletteItems.restore)
        out += apps.items.filter { !$0.background }.map {
            PaletteItem(id: "app.\($0.id)", title: $0.name, symbol: "app", kind: .app, target: .app($0.id), place: "Its budget and memory alert, in Apps", words: [])
        }
        return out
    }

    // MARK: going there

    func togglePalette() {
        if workspace.shown { workspace.close(); return }
        workspace.open(paletteItems)
    }
    /// From the panel, the menu and the Settings window itself. The window can be on screen and still lie behind the
    /// panel or the Apps window, so it is brought to the front, on the page it was on. Only for somebody who is typing
    /// into the palette does ⌘K close it.
    func openPalette(from key: NSWindow? = NSApp?.keyWindow) {
        if workspace.shown, PaletteField.isTyping(in: key) { workspace.close(); return }
        if !HelperClient.pictures { openSettings(tab: settingsTab) }
        if !workspace.shown { workspace.open(paletteItems) }
    }
    /// A place on a page of the Settings window, opening it if needed.
    func go(to page: String, _ spot: PaletteSpot?) {
        workspace.land(on: spot.map(shownSpot))
        if page == "hardware" { inside.live() }          // what is searched for there is about now, also when the page is open in the past
        if HelperClient.pictures { settingsTab = page } else { openSettings(tab: page) }        // a run that only draws comes to nobody's front
    }
    /// With CPU and GPU linked there is one slider for both.
    private func shownSpot(_ s: PaletteSpot) -> PaletteSpot { s == .gpuLevel && config.linked ? .cpuLevel : s }

    func run(_ item: PaletteItem) {
        let named = workspace.undoRow
        workspace.close()
        switch item.target {
        case .page(let page, let spot):
            go(to: page, spot)
            let limit = item.limit(paletteFacts).map { " " + $0.text } ?? ""
            say("\(item.title), on \(SettingsPage.from(page).title)." + limit)
        case .app(let id): apps.openWindow(id)
        case .action(.openApps): apps.openWindow()
        case .action(.restore): restoreEverything { r in say(r.line) }
        case .action(.limitsOff):
            // Without the helper's answer nothing would be sent: the switch and the reason are shown instead.
            if let why = item.limit(paletteFacts) { go(to: "limits", .limitSwitch); say(why.text) } else { limitsOffAndTell() }
        case .action(.undo): if let named { undoSetting(named) } else { undoLastSetting() }
        }
    }

    /// Says how it ended when the helper has answered, and shows the switch if the limits are not off.
    func limitsOffAndTell(_ told: @escaping @MainActor (String) -> Void = { say($0) }) {
        switchLimits(false)
        let asked = switchings
        workspace.answer = $applying.filter { !$0 }.first().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.helper.status { s in
                guard let self, self.switchings == asked else { return }           // switched again meanwhile
                let line = OffWords.answer(stillOn: s?.config.enabled)
                if s?.config.enabled != false { self.restoreNote = line; self.go(to: "limits", .limitSwitch) }
                told(line)
            }
        }
    }
}

/// For VoiceOver only: what just happened, where the eye would see it.
@MainActor func say(_ text: String) {
    guard NSApp != nil, let w = NSApp.keyWindow else { return }
    NSAccessibility.post(element: w, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
}
