// What people read on a page is what they type: the words of a control find it, and a word for less never does more.
import Testing
@testable import PerfLimiterCore

private let settled = PaletteItems.controls.map(\.item) + PaletteItems.settings + [PaletteItems.openApps]
private func found(_ q: String, limitsOn: Bool = false) -> [String] { PaletteIndex(settled + (limitsOn ? [PaletteItems.limitsOff] : []) + [PaletteItems.restore]).find(q).map(\.id) }

@Suite struct PaletteWords {
    /// "Restore everything" ends budgets, fans and more, so a word for the limits alone does not lead to it first.
    @Test(arguments: ["off", "stop", "limits off", "stop limits", "turn off", "switch off"]) func offMeansTheLimitsAndNotEverything(typed: String) {
        #expect(found(typed, limitsOn: true).first == "action.limitsOff", "\(found(typed, limitsOn: true))")
        #expect(found(typed).first?.hasPrefix("action.") != true, "with limits off it is a place: \(found(typed))")
    }
    @Test(arguments: ["restore", "release everything", "reset", "undo all"]) func everythingIsStillFoundByItsOwnWords(typed: String) {
        #expect(found(typed, limitsOn: true).first == "action.restore", "\(found(typed, limitsOn: true))")
    }
    /// "on" is no filler: without it "switch on" would find "Switch limits off".
    @Test(arguments: ["switch on", "turn on", "limits on"]) func onNeverSwitchesOff(typed: String) {
        #expect(found(typed, limitsOn: true).first == "control.limitSwitch", "\(found(typed, limitsOn: true))")
    }

    @Test(arguments: [("Open PerfLimiter at login", "setting.login"), ("Keep the Mac awake", "setting.keepAwake"), ("Resume limits after a normal restart", "setting.restart"),
                      ("Read less often on battery", "setting.slowReadings"), ("read less often", "setting.slowReadings"), ("Play a sound when the power adapter is connected", "setting.adapterSound"),
                      ("Keep history for", "setting.historyLength"), ("retention", "setting.historyLength"), ("Delete history", "setting.historyDelete"), ("Export JSON", "setting.historyExport"), ("csv", "setting.historyExport"),
                      ("GPU 100 % equals", "setting.gpuReference"), ("Also in the menu bar", "setting.menuBarExtras"), ("Which comes first", "setting.menuBarOrder"), ("Menu bar shows", "setting.menuBar"),
                      ("Dim the built-in display while PerfLimiter is on", "control.brightness"), ("Warn when the Mac's memory in use stays high", "setting.memoryWarning"), ("Warn when the Mac’s memory", "setting.memoryWarning"),
                      ("Refresh rate of the main screen", "setting.macScreen"), ("Resume Optimize after a normal restart", "setting.resumeOptimize"), ("reduce motion", "setting.looks"), ("fan auto", "control.fans"),
                      ("Link CPU and GPU", "setting.link"), ("Pause and resume heavy apps", "setting.pausing"), ("Background priority (efficiency cores) at CPU", "control.background"), ("Low Power Mode at CPU", "control.lowPower"),
                      ("Buy me a beer in the menu-bar window", "setting.supportButton"), ("optimize on battery", "setting.optimize")] as [(String, String)])
    func theNameOnThePageFindsIt(typed: String, id: String) { #expect(found(typed).first == id, "\(typed): \(found(typed))") }
    @Test func notificationsFindTheRemindersAndNotes() { #expect(Set(found("notifications")).isSuperset(of: ["setting.chargeReminder", "setting.batteryNotes"])) }
    @Test func smallWordsAreLookedForWhenNothingElseIsTyped() { #expect(found("the zebra").isEmpty && !found("perflimiter").isEmpty) }

    /// Two results that mark the same control would send somebody to the wrong one.
    @Test func eachResultHasAPlaceOfItsOwn() {
        let spots = settled.compactMap(\.spot)
        #expect(Set(spots).count == spots.count)
    }
}
