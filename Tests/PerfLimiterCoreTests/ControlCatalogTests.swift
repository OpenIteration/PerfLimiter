// The list of controls: nothing is missing, every entry is complete and the search finds them.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct TheControlCatalog {
    @Test func everyJournalledControlIsListedOnce() {
        for field in ["gpu.cap", "gpu.memory", "fan.speed", "power.mode", "display.brightness"] {
            #expect(ControlCatalog.entries.filter { $0.fields.contains(field) }.count == 1, "\(field)")
        }
        for field in OSGate.undocumented { #expect(ControlCatalog.entries.contains { $0.fields.contains(field) }) }
        #expect(Set(ControlCatalog.entries.map(\.id)).count == ControlCatalog.entries.count)
    }
    @Test func everyEntrySaysAllOfIt() {
        for e in ControlCatalog.entries {
            #expect(ControlCatalog.badges.contains(e.badge), "\(e.name)")
            #expect([e.name, e.how, e.scope, e.activation, e.reset, e.tradeoff].allSatisfy { !$0.isEmpty }, "\(e.name)")
            #expect(e.settings.map { ["battery", "displays"].contains($0) } ?? true)
        }
    }
    @Test func theSearch() {
        #expect(ControlCatalog.search("").count == ControlCatalog.entries.count)
        #expect(ControlCatalog.search(" fan speed ").map(\.id).contains("fans"))
        #expect(ControlCatalog.search("experimental").map(\.id) == ["gpu", "brightness"])
        #expect(ControlCatalog.search("louder").map(\.id) == ["fans"])
        #expect(ControlCatalog.search("zzz").isEmpty)
    }
    @Test func valuesNowAndBefore() {
        let gpu = ControlCatalog.entries[0]
        #expect(ControlCatalog.values(gpu, fields: []) == ["As macOS or you set it: PerfLimiter has not changed it."])
        let held = FieldStatus(key: FieldKey("gpu.cap"), title: "GPU", unit: "mW", capability: .experimental, method: "",
                               original: .number(0), requested: .number(20_000), applied: .number(20_000), state: .applied, note: "")
        #expect(ControlCatalog.values(gpu, fields: [held]) == ["Now: 20.0 W · before PerfLimiter: 0.0 W"])
        #expect(ControlCatalog.values(ControlCatalog.entries.first { $0.id == "ane" }!, fields: [held]) == nil)
    }
    private func held(_ name: String, _ value: Double, was: ControlValue) -> FieldStatus {
        FieldStatus(key: FieldKey(name), title: "", unit: "", capability: .direct, method: "", original: was,
                    requested: .number(value), applied: .number(value), state: .applied, note: "")
    }
    private func entry(_ id: String) -> CatalogEntry { ControlCatalog.entries.first { $0.id == id }! }
    @Test func valuesHaveTheirUnits() {
        #expect(ControlCatalog.values(entry("gpuMemory"), fields: [held("gpu.memory", 40_960, was: .number(0))]) == ["Now: 40 GB · before PerfLimiter: managed by macOS"])
        #expect(ControlCatalog.values(entry("fans"), fields: [held("fan.speed", 3000, was: .systemManaged)]) == ["Now: 3000 rpm · before PerfLimiter: managed by macOS"])
        #expect(ControlCatalog.values(entry("brightness"), fields: [held("display.brightness", 50, was: .number(80))]) == ["Now: 50 % · before PerfLimiter: 80 %"])
    }
    @Test func whatTheHelperHasNotSaidIsNotKnown() {
        #expect(ControlCatalog.values(entry("lowPower"), fields: [], known: false)?.first?.hasPrefix("Not known") == true)
        #expect(ControlCatalog.values(entry("brightness"), fields: [], known: false)?.first?.contains("has not changed it") == true)   // the app's own
        let gpu = held("gpu.cap", 20_000, was: .systemManaged)
        #expect(ControlCatalog.values(entry("gpu"), fields: [gpu], known: false)?.first?.hasPrefix("Now: 20.0 W") == true)
    }
    @Test func theBrightnessCeilingNamesBothItsSwitches() {
        let e = entry("brightness")
        #expect(e.activation.contains("Dim the built-in display while limits are on") && e.activation.contains("Optimize"))
        #expect(e.reset.contains("switch the dimming off"))
    }
    /// What the assistant may propose and what this list explains must not drift apart.
    @Test func whatTheAssistantProposesIsExplainedHere() {
        for e in AssistantBook.entries {
            if let c = e.catalog { #expect(ControlCatalog.entries.contains { $0.id == c }, "\(e.id): \(c)") }
            #expect(!e.effect.isEmpty && !e.tradeoff.isEmpty && !e.lasts.isEmpty && !e.recovery.isEmpty && !e.purpose.isEmpty, "\(e.id)")
        }
        // Nothing that is only read, or not there at all, can be proposed.
        // The battery is read-only for the helper; its limit goes through batt or a shortcut of the person, as its entry says.
        let closed = Set(ControlCatalog.entries.filter { ["READ-ONLY", "N/A"].contains($0.badge) && !$0.how.contains("through batt or your own shortcut") }.map(\.id)); #expect(closed == ["ane"]); #expect(AssistantBook.entries.allSatisfy { $0.catalog.map { !closed.contains($0) } ?? true })
    }
}
