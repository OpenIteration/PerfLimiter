// The palette: what is found first, what is not found, and what a result says about this Mac.
import Testing
import Foundation
@testable import PerfLimiterCore

private let everything = PaletteItems.controls.map(\.item) + PaletteItems.settings + [PaletteItems.openApps, PaletteItems.limitsOff, PaletteItems.restore]
private func first(_ q: String) -> String? { PaletteIndex(everything).find(q).first?.id }

@Suite struct PaletteSearch {
    @Test(arguments: [("cpu limit", "control.cpu"), ("gpu", "control.gpu"), ("fan", "control.fans"), ("overclock", "control.sustained"), ("noise", "control.fans"), ("vram", "control.gpuMemory"),
                      ("dim", "control.brightness"), ("cycles", "control.battery"), ("uninstall", "setting.removal"), ("caffeine", "setting.keepAwake"), ("exclude", "setting.neverPause"),
                      ("restore everything", "action.restore"), ("release everything", "action.restore"), ("font", "setting.looks"), ("lpm", "control.lowPower"), ("calibrate", "setting.gpuReference"),
                      ("pin", "setting.panelReadings"), ("app budgets", "action.openApps"), ("hotkey", "setting.shortcuts"), ("80 %", "setting.chargeReminder"), ("limits off", "action.limitsOff"),
                      ("ane", "control.ane"), ("night shift", "setting.macScreen"), ("reminder", "setting.chargeReminder"), ("limit perf", "control.limitSwitch")])
    func theObviousThingComesFirst(typed: String, id: String) { #expect(first(typed) == id, "\(typed): \(PaletteIndex(everything).find(typed).map(\.id))") }

    @Test func casesAccentsAndSignsDoNotMatter() {
        #expect(first("  FAN   Speed ") == "control.fans"); #expect(first("fän-speed") == "control.fans"); #expect(first("speed fan") == "control.fans")
        #expect(first("ｆａｎ") == "control.fans")
    }
    @Test func everyWordMustBeFound() {
        #expect(PaletteIndex(everything).find("fan uninstall").isEmpty)
        for nothing in ["", "   ", "%", "—", "zzzz"] { #expect(PaletteIndex(everything).find(nothing).isEmpty, "\(nothing)") }
    }
    @Test func aSlipIsForgivenOnlyWhenNothingElseIsFound() {
        #expect(first("brigthness") == "control.brightness" || first("brigthness") == "control.extraBrightness")
        #expect(first("calibarte") == "setting.gpuReference"); #expect(first("shortcts") == "setting.shortcuts")
        let i = PaletteIndex([.init(id: "a", title: "Limits", symbol: "", kind: .page, target: .page("limits", nil)), .init(id: "b", title: "Limit", symbol: "", kind: .page, target: .page("x", nil))])
        #expect(i.find("limits").map(\.id) == ["a"], "“Limit” is one letter away, but “Limits” is there")
        #expect(PaletteIndex.oneSlip("abcd", "abxd") && PaletteIndex.oneSlip("abcd", "abd") && PaletteIndex.oneSlip("abd", "abcd") && PaletteIndex.oneSlip("abcd", "acbd") && PaletteIndex.oneSlip("same", "same"))
        #expect(!PaletteIndex.oneSlip("abcd", "dcba") && !PaletteIndex.oneSlip("abcd", "ab") && !PaletteIndex.oneSlip("abcd", "axyd"))
    }
    @Test func aTitleCountsMoreThanAWordAndEqualOnesKeepTheirOrder() {
        func item(_ id: String, _ title: String, _ words: [String] = []) -> PaletteItem { PaletteItem(id: id, title: title, symbol: "", kind: .setting, target: .page("p", nil), words: words) }
        let i = PaletteIndex([item("word", "Other", ["battery"]), item("two", "Battery notes"), item("one", "Battery"), item("same", "Battery notes")])
        #expect(i.find("battery").map(\.id) == ["one", "two", "same", "word"])
        #expect(i.find("battery", most: 2).count == 2 && i.find("battery", most: 0).isEmpty)
        #expect(i.find("bn").map(\.id) == ["two", "same"], "first letters")
    }
    /// A keystroke is answered well inside one picture, also with several hundred apps running.
    @Test func manyAppsAreSearchedAtOnce() {
        let apps = (0..<600).map { PaletteItem(id: "app\($0)", title: "Application number \($0) Helper", symbol: "app", kind: .app, target: .action(.openApps), place: "Its budget, in Apps") }
        let i = PaletteIndex(everything + apps)
        let began = ProcessInfo.processInfo.systemUptime
        for _ in 0..<10 { _ = i.find("applicaton numbr 599") }
        #expect((ProcessInfo.processInfo.systemUptime - began) / 10 < 0.1)
        #expect(i.find("number 599").first?.id == "app599")
    }
}

@Suite struct PaletteCatalogue {
    @Test func everyControlOfTheCatalogCanBeFound() {
        #expect(Set(PaletteItems.controls.map(\.catalog)) == Set(ControlCatalog.entries.map(\.id)) && PaletteItems.controls.count == ControlCatalog.entries.count)
        #expect(Set(everything.map(\.id)).count == everything.count)
        #expect(everything.allSatisfy { !$0.title.isEmpty && !$0.symbol.isEmpty })
    }
    /// A spot nobody can reach would be a mark for nothing.
    @Test func everySpotHasAResult() { #expect(Set(everything.compactMap(\.spot)) == Set(PaletteSpot.allCases)) }
    /// What changes the Mac is a place to go to. Only giving back, taking back and opening a window are done at once.
    @Test func onlyGivingBackIsAnAction() {
        #expect(Set(PaletteAction.allCases) == [.restore, .limitsOff, .undo, .openApps])
        for i in PaletteItems.controls.map(\.item) + PaletteItems.settings { #expect(i.page != nil, "\(i.id)") }
    }
    @Test func aControlThatNeedsTheHelperSaysSo() {
        let free: Set = ["extraBrightness", "brightness", "battery", "ane"]
        for c in PaletteItems.controls { #expect(c.item.needs.contains(.helper) == !free.contains(c.catalog), "\(c.catalog)") }
        for (catalog, control) in [("gpu", ExperimentalControl.gpuPower), ("fans", .fans), ("gpuMemory", .gpuMemory)] {
            #expect(PaletteItems.controls.first { $0.catalog == catalog }?.item.needs.contains(.allowed(control)) == true)
        }
    }
}

@Suite struct PaletteLimits {
    private func item(_ id: String) -> PaletteItem { everything.first { $0.id == id }! }
    @Test func nothingIsSaidWhereNothingIsInTheWay() {
        for i in everything where i.id != "control.ane" { #expect(i.limit(PaletteFacts()) == nil, "\(i.id)") }
    }
    @Test func whatIsMissing() {
        #expect(item("control.fans").limit(PaletteFacts(helper: .notInstalled))?.kind == .helper)
        #expect(item("control.fans").limit(PaletteFacts(helper: .silent))?.text == "Needs the helper, which does not answer.")
        #expect(item("control.fans").limit(PaletteFacts(helper: .unreadable))?.text.contains("update") == true)
        #expect(item("control.fans").limit(PaletteFacts(helper: .updateAvailable)) == nil, "an older helper still works")
        #expect(item("control.gpu").limit(PaletteFacts(allowed: []))?.kind == .asks)
        #expect(item("control.cpu").limit(PaletteFacts(checking: true))?.kind == .busy)
        #expect(item("control.ane").limit(PaletteFacts())?.kind == .notHere)
        #expect(item("control.background").limit(PaletteFacts(pausing: false))?.text.contains("Pause and resume heavy apps") == true && item("setting.pausing").limit(PaletteFacts(pausing: false)) == nil)
        #expect(item("action.limitsOff").limit(PaletteFacts(helper: .silent)) == nil && item("action.limitsOff").limit(PaletteFacts(checking: true))?.kind == .busy)
        #expect(item("action.restore").limit(PaletteFacts(helper: .silent)) == nil, "it also gives back what the app itself holds")
        #expect(item("setting.optimize").limit(PaletteFacts(battery: false)) == nil && !item("setting.optimize").title.lowercased().contains("battery"), "it has a desk profile for a Mac without one")
        #expect(item("control.battery").limit(PaletteFacts(battery: false))?.kind == .notHere)
        #expect(item("control.extraBrightness").limit(PaletteFacts(xdr: false))?.text == "Needs an XDR screen; none is connected.")
        #expect(item("control.gpuMemory").limit(PaletteFacts(gpuMemory: false))?.kind == .notHere)
        #expect(item("control.sustained").limit(PaletteFacts(sustained: false))?.kind == .notHere)
    }
    @Test func afterAMacOSUpdateTheThreeControlsSendToTheCheck() {
        for id in ["control.gpu", "control.fans", "control.gpuMemory"] {
            #expect(item(id).limit(PaletteFacts(heldBack: true))?.text == OSGate.reason, "\(id)")
            #expect(item(id).limit(PaletteFacts(allowed: [], heldBack: true))?.text == OSGate.reason, "\(id)")
        }
        #expect(item("control.cpu").limit(PaletteFacts(heldBack: true)) == nil && item("control.sustained").limit(PaletteFacts(heldBack: true)) == nil)
    }
    @Test func aPageThatWaitsForTheCheckSaysSo() {
        let busy = PaletteFacts(checking: true)
        for id in ["setting.login", "setting.keepAwake", "setting.restart", "setting.modelFit", "setting.compareRuns", "setting.resumeOptimize", "control.brightness"] {
            #expect(item(id).limit(busy)?.kind == .busy, "\(id)")
        }
        for id in ["setting.historyLength", "setting.chargeReminder", "action.restore"] { #expect(item(id).limit(busy) == nil, "\(id)") }
    }
    /// Installing the helper would not give a fanless Mac fans; what it cannot report is not blamed on the Mac.
    @Test func whatThisMacCannotDoComesFirst() {
        let bare = PaletteFacts(helper: .notInstalled, gpuCap: false, fan: false, gpuMemory: false, sustained: false, allowed: [], checking: true)
        #expect(item("control.fans").limit(bare)?.text == "Not on this Mac: it reports no fan."); #expect(item("control.gpu").limit(bare)?.kind == .notHere)
        #expect(item("control.gpuMemory").limit(bare)?.kind == .helper); #expect(item("control.sustained").limit(bare)?.kind == .helper)
    }
    @Test func theChosenRowGoesRound() {
        var p = PalettePick()
        p.move(-1, of: 5); #expect(p.at == 4); p.move(1, of: 5); #expect(p.at == 0); p.move(1, of: 0); #expect(p.at == 0)
        p.set(9, of: 5); #expect(p.at == 4); p.set(-1, of: 5); #expect(p.at == 0); p.set(3, of: 0); #expect(p.at == 0)
    }
}
