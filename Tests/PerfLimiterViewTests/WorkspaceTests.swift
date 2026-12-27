// The palette's keyboard, the places of the Settings list and the panel's own window. Nothing is put on screen.
import Testing
import SwiftUI
import AppKit
import PerfLimiterCore
@testable import PerfLimiter

/// Waiting lets the blocks run that were put on the main queue; the run loop alone does not, inside a test on that queue.
@MainActor private func turn(_ seconds: Double = 0.05) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
@MainActor private func bench(_ size: NSSize = NSSize(width: 600, height: 400)) -> NSWindow {
    _ = NSApplication.shared
    let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    return w
}
@MainActor private func all<T: NSView>(_ v: NSView, _ kind: T.Type) -> [T] { ((v as? T).map { [$0] } ?? []) + v.subviews.flatMap { all($0, kind) } }

@Suite struct Places {
    @Test func thePlacesComeFirstAndInOrder() {
        let there = SettingsPage.places.compactMap(SettingsPage.find)
        #expect(Array(SettingsPage.listed(.workspace, search: "").prefix(there.count)) == there && there.first == .monitor && there.contains(.goals) && there.contains(.replay) && there.contains(.hardware))
        #expect(SettingsPage.listed(.workspace, search: "").count == there.count)
        #expect(SettingsPage.find("not in this version") == nil)
        #expect(SettingsPage.listed(.app, search: "").first == .general)
    }
    @Test func theNamesOfThePlacesAndTheOldOnesWork() {
        #expect(SettingsPage.from("now") == .monitor && SettingsPage.from("goals") == .goals && SettingsPage.from("settings") == .general)
        #expect(SettingsPage.from("replay") == .replay)
        for (old, page) in [("Monitor", SettingsPage.monitor), ("Dashboard", .monitor), ("profiles", .profiles)] { #expect(SettingsPage.allCases.filter { $0.matches(old) } == [page]) }
        #expect(SettingsPage.monitor.title == "Now" && SettingsPage.goals.title == "Goals" && SettingsPage.profiles.title == "Profiles")
        for a in SettingsPage.aliases { #expect(SettingsPage(rawValue: a.value) != nil) }
    }
    /// The search above the list and ⌘K give no opposite answers.
    @Test func theListFindsWhatThePaletteFinds() {
        for (typed, page) in [("sustained", SettingsPage.limits), ("extra brightness", .limits), ("password", .helper), ("retention", .history), ("background priority", .limits)] { #expect(SettingsPage.found(typed).contains(page), "\(typed): \(SettingsPage.found(typed))") }
        for typed in ["apps", "Budget", "processes", "memory alert"] { #expect(AppsRow.matches(typed), "\(typed)") }
        #expect(!AppsRow.matches("helper") && AppsRow.matches(" "))
        for i in PaletteItems.controls.map(\.item) + PaletteItems.settings { #expect(!SettingsPage.found(i.title).isEmpty, "\(i.title)") }
        #expect(SettingsPage.found("teapot").isEmpty && !AppsRow.matches("teapot"))
        #expect(SidebarRow.rows([.monitor, .profiles], apps: true) == [.page(.monitor), .apps, .page(.profiles)] && SidebarRow.rows([], apps: true) == [.apps] && SidebarRow.rows([.hardware], apps: false) == [.page(.hardware)])
    }
    /// Whoever types the name of a switch, a menu or a heading as it stands on a page gets to that page. Read from the code,
    /// so that a control added later is not forgotten.
    @Test func everyNameOnAPageIsFound() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/PerfLimiter")
        let files: [(String, [String])] = [("LimitsNowViews", ["limits"]), ("FanViews", ["limits"]), ("ProfilesViews", ["profiles"]), ("GoalsViews", ["goals"]), ("ReplayViews", ["replay"]), ("PowerAlertViews", ["battery"]), ("KeepAwakeViews", ["general"]), ("ShortcutViews", ["general"]),
                                           ("SystemPages", ["general", "monitor"]), ("SystemMemoryViews", ["monitor"]), ("GPUMemoryControl", ["ai"]), ("PanelChoiceViews", ["general"]), ("Feel", ["general"]), ("SettingsView", ["general", "limits", "monitor", "helper"]),
                                           ("BatteryOptimizeViews", ["battery", "optimize"]), ("OptimizeEditors", ["optimize"]), ("HistoryViews", ["history", "battery"]), ("HardwareViews", ["hardware"]), ("ChargingViews", ["battery"]), ("BatteryTrendViews", ["battery"])]
        // Parts of one row whose name says nothing alone: the ends of a time window, which unit a level has, and the parts of a rule of a goal.
        let parts: Set = ["From", "To", "At", "left at", "Above", "CPU", "GPU", "Brightness", "Change", "More settings", "After", "Leave", "Which limit", "Bound", "Level", "Show all"]
        let kinds = try NSRegularExpression(pattern: #"(?:Toggle|Picker|Stepper|LabeledContent|DisclosureGroup|Section|toggle|header: \{ Text)\("([^"\\]+)"#)
        let items = SettingsPage.allCases.map { PaletteItem(id: "page." + $0.rawValue, title: $0.title, symbol: "", kind: .page, target: .page($0.rawValue, nil), words: $0.keywords + (PaletteItems.onPage[$0.rawValue] ?? [])) }
        let index = PaletteIndex(items + PaletteItems.controls.map(\.item) + PaletteItems.settings)
        var seen = 0
        for (file, pages) in files {
            let code = try String(contentsOf: folder.appendingPathComponent(file + ".swift"), encoding: .utf8)
            for m in kinds.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
                let name = String(code[Range(m.range(at: 1), in: code)!]).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
                if name.isEmpty || parts.contains(name) { continue }
                seen += 1
                let hits = index.find(name, most: 40)
                #expect(hits.contains { pages.contains($0.page ?? "") }, "\(file): “\(name)” finds \(hits.map(\.id))")
            }
        }
        #expect(seen > 70, "\(seen) names were read")
    }
    /// Every place the palette can name is marked in the code, and every sign it shows exists on this macOS.
    @Test func everySpotIsMarkedAndEverySignExists() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/PerfLimiter")
        let code = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        for s in PaletteSpot.allCases { #expect(code.contains(".spot(.\(s.rawValue))"), "\(s)") }
        for i in PaletteItems.controls.map(\.item) + PaletteItems.settings + [PaletteItems.openApps, PaletteItems.restore, PaletteItems.limitsOff, PaletteItems.undo("", "")] {
            #expect(NSImage(systemSymbolName: i.symbol, accessibilityDescription: nil) != nil, "\(i.id): \(i.symbol)")
            if let p = i.page { #expect(SettingsPage.find(p) != nil, "\(i.id) leads to no page") }
        }
    }
}

@MainActor @Suite(.serialized) struct PaletteKeys {
    private final class Seen { var keys: [PaletteField.Key] = [], text = "" }

    @Test func theKeysOfTheListAreTakenAndTypingIsNot() {
        typealias C = PaletteField.Coordinator
        for (s, k) in [("moveUp:", .up), ("moveDown:", .down), ("insertTab:", .down), ("insertBacktab:", .up), ("insertNewline:", .go), ("cancelOperation:", .leave), ("moveToEndOfDocument:", .last), ("scrollToBeginningOfDocument:", .first)] as [(String, PaletteField.Key)] {
            #expect(C.key(Selector(s)) == k, "\(s)")
        }
        for s in ["moveLeft:", "moveRight:", "deleteBackward:", "moveWordLeft:", "selectAll:"] { #expect(C.key(Selector(s)) == nil, "\(s)") }
    }

    /// Opened from a text field, a button or nothing: Esc gives the keyboard back to exactly that.
    @Test(arguments: ["text", "button", "nothing"]) func escGivesTheKeyboardBack(from: String) async throws {
        let w = bench(), root = NSView(frame: w.contentLayoutRect), text = NSTextField(string: "old"), button = NSPopUpButton(frame: NSRect(x: 0, y: 60, width: 90, height: 24))
        text.frame = NSRect(x: 0, y: 0, width: 90, height: 24)
        w.contentView = root; root.addSubview(text); root.addSubview(button)
        switch from { case "text": w.makeFirstResponder(text); case "button": w.makeFirstResponder(button); default: w.makeFirstResponder(nil) }
        let had = w.firstResponder
        if from == "text" { #expect(text.currentEditor() != nil) }

        let seen = Seen(), workspace = Workspace()
        workspace.open([PaletteItems.restore, PaletteItems.openApps])
        let host = NSHostingView(rootView: PaletteCard(workspace: workspace, facts: PaletteFacts(), run: { _ in seen.keys.append(.go) }).frame(width: 500))
        host.frame = NSRect(x: 0, y: 100, width: 500, height: 280); root.addSubview(host)
        host.layoutSubtreeIfNeeded(); await turn()
        let f = try #require(all(host, PaletteField.Field.self).first), editor = try #require(f.currentEditor() as? NSTextView)
        #expect(w.firstResponder === editor)
        // VoiceOver reads the cell, and its name stays when something has been typed.
        #expect(f.cell?.isAccessibilityElement() == true && f.cell?.accessibilityLabel() == "Find a page, a control or an app")
        editor.insertText("rest", replacementRange: editor.selectedRange()); await turn()
        #expect(workspace.query == "rest" && workspace.hits.map(\.id) == ["action.restore"])
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:))); #expect(seen.keys == [.go])

        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(!workspace.shown)
        host.removeFromSuperview(); f.giveBack(); await turn()
        switch from { case "text": #expect(text.currentEditor() != nil && w.firstResponder === text.currentEditor()); case "button": #expect(w.firstResponder === button); default: #expect(w.firstResponder === had) }
    }

    @Test func theArrowsMoveAndTypingStartsAtTheTop() {
        let w = Workspace()
        w.open([PaletteItems.restore, PaletteItems.openApps] + PaletteItems.settings)
        #expect(w.shown && w.hits.map(\.id) == ["action.openApps", "action.restore"], "\(w.hits.map(\.id))")
        w.type("battery"); w.move(1); #expect(w.pick.at == 1 && w.picked == w.hits[1])
        w.type("batt"); #expect(w.pick.at == 0)
        w.type("zzzz"); w.move(1); #expect(w.picked == nil)
        w.close(); #expect(!w.shown && w.query.isEmpty && w.hits.isEmpty)
    }
    /// The name, the place and what holds it back; and that it is the chosen one.
    @Test func whatIsSaid() {
        let fans = PaletteItems.controls.first { $0.catalog == "fans" }!.item
        var i = fans; i.place = "Limits"
        #expect(PaletteRow.spoken(i, i.limit(PaletteFacts(helper: .silent))) == "Fan speed, Control, on Limits, Needs the helper, which does not answer.")
        #expect(PaletteRow.spoken(i, nil) == "Fan speed, Control, on Limits")
    }
}

@MainActor @Suite(.serialized) struct ListKeys {
    private final class Chosen { var tab = "monitor", opened = 0 }
    /// Down from Now stops at Apps, which opens nothing; Return opens its window; Down again goes on.
    @Test func theArrowsStopAtApps() async throws {
        let c = Chosen(), w = bench(NSSize(width: 220, height: 640))
        let host = NSHostingView(rootView: SettingsSidebar(selection: Binding(get: { c.tab }, set: { c.tab = $0 }), search: .constant(""), openApps: { c.opened += 1 }))
        host.frame = NSRect(x: 0, y: 0, width: 220, height: 640); w.contentView = host
        host.layoutSubtreeIfNeeded(); await turn(0.2)
        let list = try #require(all(host, NSOutlineView.self).first)
        w.makeFirstResponder(list)
        func press(_ code: UInt16, _ ch: String) async throws {
            let e = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code))
            w.sendEvent(e); await turn(0.1)
        }
        let now = list.selectedRow
        try await press(125, "\u{F701}"); #expect(list.selectedRow == now + 1 && c.tab == "monitor" && c.opened == 0, "row \(list.selectedRow) after \(now)")
        try await press(36, "\r"); #expect(c.opened == 1 && c.tab == "monitor")
        try await press(125, "\u{F701}"); #expect(list.selectedRow == now + 2 && c.tab == "goals" && c.opened == 1, "row \(list.selectedRow), \(c.tab)")
        try await press(126, "\u{F700}"); try await press(126, "\u{F700}"); #expect(c.tab == "monitor" && list.selectedRow == now && c.opened == 1)
    }
}

/// Named like the window macOS gives a menu-bar panel, which is how PanelFit knows it.
private final class StandInMenuBarExtraWindow: NSWindow {}

@MainActor @Suite(.serialized) struct PanelTopEdge {
    @Test func thePanelKeepsItsTopEdgeWhateverItsContentDoes() async {
        _ = NSApplication.shared
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 860)
        let w = StandInMenuBarExtraWindow(contentRect: NSRect(x: screen.midX, y: screen.maxY - 700, width: 360, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        #expect(w.className.contains("MenuBarExtraWindow"))
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 700)), fit = PanelFit.Fitter(frame: root.bounds)
        var rooms: [CGFloat] = []
        fit.onRoom = { rooms.append($0) }
        w.contentView = root; root.addSubview(fit); await turn()
        let top = w.frame.maxY, left = w.frame.minX
        // A card comes and goes, a section opens, an animation passes heights that are no whole points.
        for h in [640, 812.5, 811.7, 333.3, 902.25, 455, 455.4, 700, 120.6, 780] as [CGFloat] + (0..<60).map({ 500 + CGFloat($0) * 3.37 }) {
            fit.setFrameSize(NSSize(width: 360, height: h)); await turn(0.012)
            #expect(abs(w.frame.maxY - top) < 0.51, "\(h): the top edge went from \(top) to \(w.frame.maxY)"); #expect(w.frame.minX == left && w.frame.width == 360)
            #expect(abs(w.frame.height - h) <= 1, "\(h): the window is \(w.frame.height)")
        }
        // The panel moves under another menu-bar item: from there its top edge is the new one.
        w.setFrameOrigin(NSPoint(x: left - 200, y: w.frame.minY)); let moved = w.frame.maxY
        fit.setFrameSize(NSSize(width: 360, height: 560)); await turn(0.03)
        #expect(abs(w.frame.maxY - moved) < 0.51 && w.frame.minX == left - 200)
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil); await turn(0.03)
        #expect(abs(w.frame.maxY - moved) < 0.51 && !rooms.isEmpty)
    }
    /// An ordinary window that shows the same content is not resized.
    @Test func anOrdinaryWindowIsLeftAlone() async {
        let w = bench(), before = w.frame, fit = PanelFit.Fitter(frame: NSRect(x: 0, y: 0, width: 360, height: 300))
        w.contentView?.addSubview(fit); fit.setFrameSize(NSSize(width: 360, height: 200)); await turn()
        #expect(w.frame == before)
    }
}
