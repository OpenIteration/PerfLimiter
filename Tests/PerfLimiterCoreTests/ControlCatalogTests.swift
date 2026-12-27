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
}
