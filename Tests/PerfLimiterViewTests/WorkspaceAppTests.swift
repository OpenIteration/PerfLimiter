// The palette, the pages and the undo over the app's own model. AppModel reads the user's files, so this runs only in the
// read-only mode with a home folder of its own, together with the WholeApp suite (scripts/test.sh).
import Testing
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private let isolated = HelperClient.pictures && HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil

@MainActor private final class Bench {
    let model: AppModel, window: NSWindow, host: NSHostingView<AnyView>
    init(helper: Bool = true, before: (AppModel) -> Void = { _ in }) {
        _ = NSApplication.shared
        model = AppModel(); model.stopMonitoring()
        model.helperInstalled = helper; model.helperReachable = helper; model.helperOutdated = false
        var s = HelperStatus(); s.overclockAvailable = true; s.gpuMemoryRange = GPUMemoryRange(totalMB: 49_152, defaultMB: 36_864); model.helperStatus = helper ? s : nil
        var t = TelemetrySample(); t.memTotalGB = 48; t.memUsedGB = 24; t.systemPowerW = 20; t.batteryPercent = 0.8; t.fanRPM = [1200]; model.sample = t
        var b = BatteryReading.notYet; b.takenAt = Date(); b.facts.hasBattery = true; b.facts.chargePercent = 80; b.onAC = true; model.battery = b
        before(model)
        host = NSHostingView(rootView: AnyView(SettingsView().environmentObject(model)))
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 560)
        window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.layoutSubtreeIfNeeded()
    }
    static func made(helper: Bool = true, before: (AppModel) -> Void = { _ in }) async -> Bench { let b = Bench(helper: helper, before: before); await b.turn(0.2); return b }
    /// Waits, so that the blocks on the main queue run as well.
    func turn(_ s: Double) async { host.layoutSubtreeIfNeeded(); try? await Task.sleep(nanoseconds: UInt64(s * 1e9)); host.layoutSubtreeIfNeeded() }
    func marked() async { for _ in 0..<60 where SpotMark.last == nil { await turn(0.02) } }
    /// The scroll view of the page: the one with the longest content.
    var page: NSScrollView? {
        func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
        return all(host).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }
}

/// Inside WholeApp, whose tests run one after the other: every AppModel shares the preferences of the process.
extension WholeApp { @MainActor @Suite(.serialized, .enabled(if: isolated)) struct WholeAppWorkspace {
    /// Each result is followed to its page, and the control it names is there and gets marked.
    @Test func everyResultLeadsToARealControl() async {
        let b = await Bench.made()
        for i in b.model.paletteItems where i.spot != nil {
            SpotMark.last = nil
            b.model.run(i)
            await b.marked()
            #expect(SpotMark.last == i.spot, "\(i.id) on \(i.page ?? "")"); #expect(b.model.settingsTab == i.page)
        }
    }
    /// Without the helper, the battery or a second reading the control may be off, but the place and the words are there.
    @Test func withoutTheHelperTheResultsSayWhyAndStillLead() async {
        let b = await Bench.made(helper: false)
        for id in ["control.cpu", "control.gpu", "control.fans", "control.sustained", "control.extraBrightness", "control.gpuMemory"] {
            guard let i = b.model.paletteItems.first(where: { $0.id == id }) else { Issue.record("\(id) is missing"); continue }
            if i.needs.contains(.helper) { #expect(i.limit(b.model.paletteFacts) != nil) }
            SpotMark.last = nil; b.model.run(i)
            await b.marked()
            #expect(SpotMark.last == i.spot, "\(id)")
        }
    }
    @Test func thePageScrollsToAControlBelowTheFold() async throws {
        let b = await Bench.made()
        b.model.go(to: "limits", .fans)
        await b.turn(1)
        let s = try #require(b.page)
        await until(b.host) { s.contentView.bounds.minY > 200 }
        #expect(s.contentView.bounds.minY > 200, "\(s.contentView.bounds) of \(s.documentView?.frame ?? .zero)")
    }
    @Test func linkedThereIsOneSliderForBoth() async {
        let b = await Bench.made(); b.model.config.linked = true; SpotMark.last = nil
        b.model.go(to: "limits", .gpuLevel)
        await b.marked()
        #expect(SpotMark.last == .cpuLevel)
    }
    /// Finding something changes nothing on the Mac.
    @Test func goingSomewhereChangesNoSetting() async {
        let b = await Bench.made(), before = b.model.config, own = OwnSettings.values(b.model)
        for i in b.model.paletteItems { if case .page = i.target { b.model.run(i) } }
        #expect(b.model.config == before && OwnSettings.values(b.model) == own && !b.model.activationAsking && b.model.consentAsked.isEmpty && b.model.removal == nil)
    }
    @Test func thePaletteOpensOverThePagesAndEscCloses() async {
        let b = await Bench.made()
        b.model.togglePalette(); await b.turn(0.1)
        func fields(_ v: NSView) -> [PaletteField.Field] { ((v as? PaletteField.Field).map { [$0] } ?? []) + v.subviews.flatMap(fields) }
        #expect(fields(b.host).count == 1)
        (fields(b.host).first?.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:))); await b.turn(0.5)
        #expect(!b.model.workspace.shown && fields(b.host).isEmpty)
        b.model.togglePalette(); b.model.togglePalette(); #expect(!b.model.workspace.shown)
        // From the panel, with the Settings window on screen behind it: open stays open.
        b.model.settingsVisible = true; b.model.panelVisible = true
        b.model.openPalette(from: nil); b.model.openPalette(from: nil); #expect(b.model.workspace.shown)
        // From the Apps window, with the palette left open behind it: it comes forward, it does not close.
        b.model.panelVisible = false
        let other = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false); other.isReleasedWhenClosed = false
        b.model.openPalette(from: other); #expect(b.model.workspace.shown)
        // Only while somebody types into it does the same key close it.
        await b.turn(0.1); #expect(PaletteField.isTyping(in: b.window))
        b.model.openPalette(from: b.window); #expect(!b.model.workspace.shown)
    }
    @Test func switchingLimitsOffIsOfferedOnlyWhileTheyAreOn() async {
        let b = await Bench.made()
        #expect(!b.model.paletteItems.contains { $0.id == "action.limitsOff" } && b.model.paletteItems.contains { $0.id == "action.restore" })
        b.model.config.enabled = true; #expect(b.model.paletteItems.contains { $0.id == "action.limitsOff" })
        b.model.config.enabled = false
    }
    /// The Off is kept for when the helper answers. What is said then: WholeAppHardware.
    @Test func withoutAnAnswerFromTheHelperLimitsOffIsKept() async throws {
        let b = await Bench.made(), m = b.model
        m.config.enabled = true; m.config.session = 5; m.helperReachable = false
        let off = try #require(m.paletteItems.first { $0.id == "action.limitsOff" })
        #expect(off.limit(m.paletteFacts) == nil)
        m.run(off)
        #expect(!m.config.enabled && m.stops.owed?.session == 5)
        m.config = LimitConfig(); m.stops.owed = nil; m.restoreNote = nil
    }
    @Test func theNamesOfTheProfilesLeadToProfiles() async {
        let b = await Bench.made(), i = PaletteIndex(b.model.paletteItems)
        for p in b.model.profiles.settings.profiles { #expect(i.find(p.name).contains { $0.id == "page.profiles" }, "\(p.name)") }
    }

    // MARK: undo

    @Test func aSettingGoesBackToWhatItWas() async {
        let b = await Bench.made(), m = b.model
        #expect(m.workspace.trail.last == nil)
        m.appearance = .light; await b.turn(0.05)
        #expect(m.workspace.trail.last?.title == "Appearance" && m.workspace.trail.last.map(OwnSettings.back) == "Back to Same as macOS")
        m.panelChoice.moveDown(.cpu); await b.turn(0.05)
        #expect(m.workspace.trail.changes.count == 2 && m.paletteItems.first { $0.id == "action.undo" }?.title == "Undo: Readings in the panel")
        m.undoLastSetting(); await b.turn(0.05)
        #expect(m.panelChoice.pinned == [.cpu, .gpu] && m.workspace.trail.changes.count == 1, "the undo is not a change of its own")
        m.undoLastSetting(); await b.turn(0.05); #expect(m.appearance == .system && m.workspace.trail.last == nil)
        m.undoLastSetting(); #expect(m.appearance == .system)
        m.appearance = .dark; await b.turn(0.05); #expect(m.workspace.trail.changes.count == 1); m.undoLastSetting(); await b.turn(0.05)
    }
    /// The Edit menu's list of this window. A change taken back with the button leaves nothing behind in it.
    @Test func theEditMenuTakesItBackToo() async throws {
        let b = await Bench.made(), m = b.model, undo = try #require(b.window.undoManager)
        m.chargingSound = true; await b.turn(0.05)
        #expect(undo.canUndo && undo.undoActionName == "Sound for the power adapter")
        undo.undo(); await b.turn(0.05); #expect(!m.chargingSound && m.workspace.trail.last == nil)
        m.chargingSound = true; await b.turn(0.05); m.undoLastSetting(); await b.turn(0.05); #expect(!m.chargingSound && !undo.canUndo)
    }
    @Test func aLimitIsNotOnTheList() async {
        let b = await Bench.made(); b.model.config.cpuLevel = 40; b.model.config.enabled = true; await b.turn(0.05); b.model.config.enabled = false; await b.turn(0.05)
        #expect(b.model.workspace.trail.last == nil)
    }
    @Test func everyOwnSettingCanBeWrittenBack() async {
        let b = await Bench.made()
        #expect(Set(OwnSettings.all.map(\.id)).count == OwnSettings.all.count)
        for s in OwnSettings.all { let v = s.read(b.model); s.write(b.model, v); #expect(s.read(b.model) == v && !s.words(v).isEmpty, "\(s.id)") }
    }

    // MARK: the panel

    /// A reading that is a button takes the room it had.
    @Test func aReadingAsAButtonKeepsItsSize() async {
        let b = await Bench.made(), card = MetricCard(title: "CPU", symbol: "cpu", color: Palette.cpu, usage: 0.4, history: [0.1, 0.4], power: "8 W", footnote: "x").frame(width: 330)
        let plain = NSHostingView(rootView: card).fittingSize, button = NSHostingView(rootView: card.opensControl(.meter(.cpu)).environmentObject(b.model)).fittingSize
        #expect(plain == button)
    }
    /// The widest figures a Mac can show, in every order and at both ends of the text sizes: the row that is taken fits, uncut.
    @Test(arguments: [TextSize.standard, .largest]) func noFigureOfThePanelIsCutOff(size: TextSize) async {
        let b = await Bench.made()
        var s = b.model.sample
        s.memTotalGB = 512; s.memUsedGB = 488; s.dramPowerW = 12.4; s.socPowerW = 188; s.systemPowerW = 246; s.socTempC = 104; s.fanRPM = [5779, 5779]; s.batteryPercent = 1; s.batteryCharging = true; s.onAC = true
        b.model.sample = s
        let panel = PopoverView(), room = (360 - 28) * size.scale
        func width(_ row: [PanelSensor], _ w: PopoverView.SmallWords) -> CGFloat { NSHostingView(rootView: panel.smallRow(row, s, w).environmentObject(b.model).environment(\.textScale, size.scale)).fittingSize.width }
        for x in PanelSensor.allCases { for y in PanelSensor.allCases where y != x {
            #expect(width([x, y], .shortest) <= room, "\(x) \(y): two always fit")
        } }
        // What was cut off before: a Mac with 128 GB, and these three beside each other.
        s.memTotalGB = 128; s.memUsedGB = 101; s.socPowerW = 102; s.systemPowerW = 118
        #expect(width([.chipPower, .macPower, .memory], .shortest) <= room, "\(width([.chipPower, .macPower, .memory], .shortest)) in \(room)")
    }
    /// Unpinned, hidden or moved in the panel before the Settings window was ever there; and told once when it is.
    @Test func aReadingHiddenInThePanelCanComeBack() async {
        let m = AppModel(); m.stopMonitoring()
        m.arrangePanel { $0.hide(.battery, true) }
        #expect(m.workspace.trail.changes.count == 1 && m.paletteItems.first { $0.id == "action.undo" }?.title == "Undo: Readings in the panel")
        m.undoLastSetting(); #expect(m.panelChoice.shows(.battery) && m.workspace.trail.last == nil)
        let b = await Bench.made()
        b.model.arrangePanel { $0.hide(.fans, true) }; await b.turn(0.1)
        #expect(b.model.workspace.trail.changes.count == 1 && b.window.undoManager?.undoActionName == "Readings in the panel", "one change, and in the Edit menu too")
        b.window.undoManager?.undo(); await b.turn(0.1); #expect(b.model.panelChoice.shows(.fans) && b.model.workspace.trail.last == nil)
    }
    /// Changed before the Settings window was there: ⌘Z takes them back too, one at a time and the newest first.
    @Test func theEditMenuKnowsWhatWasChangedBeforeTheWindow() async throws {
        let b = await Bench.made { m in
            m.arrangePanel { $0.hide(.fans, true) }
            let old = OwnSettings.values(m); m.appearance = .light
            m.noteSettings(from: old, to: OwnSettings.values(m), undo: nil)
        }
        let m = b.model, undo = try #require(b.window.undoManager)
        #expect(m.workspace.trail.changes.count == 2 && undo.undoActionName == "Appearance", "\(undo.undoActionName)")
        undo.undo(); await b.turn(0.1)
        #expect(m.appearance == .system && !m.panelChoice.shows(.fans) && undo.undoActionName == "Readings in the panel")
        undo.undo(); await b.turn(0.1)
        #expect(m.panelChoice.shows(.fans) && !undo.canUndo && m.workspace.trail.last == nil)
    }
    /// A newer change in the panel, while the palette is open, is not what its row names.
    @Test func theUndoRowTakesBackWhatItNames() async throws {
        let b = await Bench.made(), m = b.model
        m.appearance = .light; await b.turn(0.05)
        m.togglePalette()
        let row = try #require(m.workspace.hits.first { $0.id == "action.undo" })
        #expect(row.title == "Undo: Appearance")
        m.arrangePanel { $0.hide(.fans, true) }
        m.run(row); await b.turn(0.1)
        #expect(m.appearance == .system && !m.panelChoice.shows(.fans) && m.workspace.trail.last?.title == "Readings in the panel")
        m.undoLastSetting(); await b.turn(0.05); #expect(m.panelChoice.shows(.fans))
    }
    /// In VoiceOver's list of buttons each reading has a name of its own, and what the short row leaves out is said.
    @Test func eachReadingHasASpokenName() async {
        let b = await Bench.made(), s = b.model.sample
        var adapter = s; adapter.onAC = true; adapter.dramPowerW = 0.7
        func buttons(_ w: PopoverView.SmallWords) -> [(String, String)] {
            spoken(PopoverView().smallRow(PanelSensor.allCases, adapter, w).environmentObject(b.model)).filter { $0.role == "AXButton" }.map { ($0.label, $0.value) }
        }
        for w in [PopoverView.SmallWords.full, .short, .shortest] {
            let all = buttons(w)
            #expect(all.count == PanelSensor.allCases.count && Set(all.map(\.0)).count == all.count && !all.contains { $0.0.isEmpty || $0.0 == "Reading" }, "\(all)")
            #expect(all.contains { $0.0.contains("Battery level") && $0.1.contains("80 %, plugged in") }, "\(all)")
            #expect(all.contains { $0.0.contains("Memory") && $0.1.contains("0.7 W") }, "\(all)")
        }
    }
} }

extension WholeApp { @MainActor @Suite(.serialized, .enabled(if: isolated)) struct WholeAppUndoWords {
    /// There and back again within a moment is no change, so the Edit menu offers the change before it.
    @Test func aChangeThatFoldedAwayLeavesNoDeadEntry() async throws {
        let b = await Bench.made(), m = b.model, undo = try #require(b.window.undoManager)
        m.appearance = .light; await b.turn(0.05)
        m.chargingSound = true; await b.turn(0.05); m.chargingSound = false; await b.turn(0.05)
        #expect(m.workspace.trail.changes.map(\.title) == ["Appearance"] && undo.undoActionName == "Appearance", "\(undo.undoActionName)")
        undo.undo(); await b.turn(0.05); #expect(m.appearance == .system && !undo.canUndo)
        #expect(m.workspace.tickets.isEmpty)
    }
    @Test func whatUndoWillDoIsNamed() async {
        let b = await Bench.made(), m = b.model
        var back: String { m.workspace.trail.last.map(OwnSettings.back) ?? "" }
        m.panelChoice.move(.memory, by: -1); await b.turn(0.05); #expect(back == "Back to the order before")
        m.panelChoice.hide(.battery, true); await b.turn(1.6)
        m.panelChoice.hide(.battery, false); m.panelChoice.hide(.fans, true); await b.turn(0.05); #expect(back == "Back to the readings before")
        // Not set for real: that would take the keys from other programs.
        var t = UndoTrail<AnyHashable>()
        let j: [ShortcutAction: Shortcut] = [.openApps: Shortcut(key: "J", modifiers: .controlOption)], k: [ShortcutAction: Shortcut] = [.openApps: Shortcut(key: "K", modifiers: .controlOption)]
        t.note("shortcuts", title: "Shortcuts", from: j, to: k, at: 0); #expect(t.last.map(OwnSettings.back) == "Back to the keys before")
        m.panelChoice = PanelChoice(); await b.turn(0.05)
    }
} }
