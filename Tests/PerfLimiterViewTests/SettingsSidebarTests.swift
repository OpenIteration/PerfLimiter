// The Settings sidebar: every old tab tag still opens its page, and the search finds pages.
import Testing
import Foundation
@testable import PerfLimiter

@Suite struct SettingsPages {
    private let oldTags = ["general", "limits", "ai", "optimize", "battery", "history", "hardware", "monitor", "check", "helper", "about", "support"]

    @Test func everyOldTabValueOpensItsPage() {
        for tag in oldTags { #expect(SettingsPage.from(tag).rawValue == tag) }
        #expect(SettingsPage.from("profiles") == .profiles)           // added since
        #expect(SettingsPage.from("goals") == .goals)
        #expect(SettingsPage.from("replay") == .replay)
        #expect(SettingsPage.from("assistant") == .assistant)
        #expect(SettingsPage.allCases.count == oldTags.count + 4)
        #expect(SettingsPage.from("removed long ago") == .general)
    }
    @Test func theAssistantIsUnderAdvancedAndIsFound() {
        #expect(SettingsPage.assistant.group == .advanced && SettingsGroup.allCases.last == .advanced && SettingsPage.listed(.advanced, search: "") == [.assistant])
        for w in ["assistant", "chat", "DENBOX", "language model"] { #expect(SettingsPage.listed(.advanced, search: w) == [.assistant], "\(w)") }
    }
    @Test func everyPageIsListedExactlyOnce() {
        let listed = SettingsGroup.allCases.flatMap { SettingsPage.listed($0, search: "") }
        #expect(listed.count == SettingsPage.allCases.count && Set(listed) == Set(SettingsPage.allCases))
    }
    @Test func theSearchLooksAtTitlesAndWords() {
        func found(_ s: String) -> [SettingsPage] { SettingsPage.allCases.filter { $0.matches(s) } }
        #expect(found("limits") == [.limits])
        #expect(found(" Uninstall ") == [.general])
        #expect(found("fan speed") == [.limits])
        #expect(found("charge") == [.battery])
        #expect(found("zzz").isEmpty)
    }
}

@Suite struct SearchReturn {
    @Test func returnOpensThePageOfThatNameOrTheFirstRow() {
        #expect(SidebarRow.best("Battery") == .page(.battery))
        #expect(SidebarRow.best(" ai ") == .page(.ai))
        #expect(SidebarRow.best("apps") == .apps && SidebarRow.best("app") == .apps)
        for s in ["memory", "gpu", "what changed", "uninstall", "power"] { #expect(SidebarRow.best(s) == SidebarRow.shown(s).first, "\(s)") }
        #expect(SidebarRow.best("zzzz") == nil && SidebarRow.best("  ") == nil)
        for p in SettingsPage.allCases { #expect(SidebarRow.best(p.title) == .page(p), "\(p.title)") }
    }
}

/// A new reading changes the model every second. The list of pages has nothing to do with it.
@MainActor @Suite(.enabled(if: HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil)) struct SidebarStandsStill {
    @Test func onlyThePageAndTheSearchDrawItAgain() {
        let m = AppModel(helper: HelperClient()); m.stopMonitoring()
        func now() -> SettledSidebar { SettledSidebar(model: m, tab: m.settingsTab, words: m.settingsSearch) }
        m.settingsTab = "general"
        let before = now()
        m.objectWillChange.send()
        #expect(before == now())
        m.settingsTab = "history"; #expect(before != now())
        m.settingsTab = "general"; #expect(before == now())
        m.settingsSearch = "fan"; #expect(before != now())
    }
}
