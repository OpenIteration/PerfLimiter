// Made-up journals: what the recovery view lists, and what it may not say.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct RecoveryPlans {
    private func field(_ field: String, _ state: FieldState, scope: String = "system", title: String = "A setting",
                       original: ControlValue? = nil, applied: ControlValue? = nil, note: String = "") -> FieldStatus {
        FieldStatus(key: FieldKey(field, scope: scope), title: title, unit: "", capability: .experimental, method: "test",
                    original: original, requested: applied, applied: applied, state: state, note: note, lastCheck: Date(timeIntervalSince1970: 5))
    }
    private func facts(_ fields: [FieldStatus] = [], answering: Bool = true) -> RecoveryFacts {
        var f = RecoveryFacts()
        f.helperInstalled = true; f.helperAnswering = answering; f.helperFields = fields
        return f
    }

    @Test func keepAwakeIsListedWithoutTheHelper() {
        var f = RecoveryFacts()
        f.keepAwake = true
        let r = Recovery.plan(f)
        #expect(r.items.map(\.title) == ["Keep awake"] && r.items[0].state == .held && r.headline == "1 change is active")
    }

    @Test func optimizeNamesItsRealButton() {
        var f = RecoveryFacts(); f.optimizeOn = true
        #expect(Recovery.plan(f).items[0].undo.contains("“Turn off & restore”"))
    }

    @Test func nothingHeld() {
        let r = Recovery.plan(facts([field("gpu.cap", .managedByMacOS)]))
        #expect(r.items.isEmpty && r.headline == "PerfLimiter holds nothing" && r.notes.isEmpty)
    }

    @Test func anUnreadableRecordIsNeverAnAllClear() {
        var f = facts([field("gpu.cap", .managedByMacOS)])
        f.recordUnreadable = true
        let r = Recovery.plan(f)
        #expect(r.headline == "What is changed now is not fully known" && r.notes.contains { $0.contains("cannot be read") })
    }

    @Test func aHeldSettingSaysWhatItWasAndHowToUndoIt() {
        var f = facts([field("gpu.cap", .applied, title: "GPU power cap", original: .systemManaged, applied: .number(34_000))])
        f.gpuPowerW = 31.4
        let item = Recovery.plan(f).items[0]
        #expect(item.state == .held && item.title == "GPU power cap")
        #expect(item.detail == "Before: managed by macOS · set by PerfLimiter: 34.0 W · the GPU draws 31 W now")
        #expect(item.undo.contains("GPU slider to 100 %") && item.byHand?.contains("plctl off") == true)
        #expect(item.field == nil)          // nothing to retry
    }

    @Test func everyControlHasItsOwnWayBack() {
        let keys = ["gpu.cap", "power.mode", "display.brightness", "fan.speed", "gpu.memory"]
        let items = Recovery.plan(facts(keys.map { field($0, .applied, scope: $0 == "fan.speed" ? "0" : "system") })).items
        #expect(items.count == 5)
        #expect(Set(items.map(\.undo)).count == 5)
        #expect(items.allSatisfy { !$0.undo.isEmpty && $0.byHand != nil && $0.undo.contains("Restore everything") })
    }

    @Test func valuesAreSaidInPlainUnits() {
        var f = facts([field("power.mode", .applied, scope: "battery", original: .number(0), applied: .number(1)),
                       field("fan.speed", .applied, scope: "1", original: .systemManaged, applied: .number(3000)),
                       field("gpu.memory", .applied, original: .number(0), applied: .number(40 * 1024))])
        f.fanRPM = [2100, 2980]
        let d = Recovery.plan(f).items.map(\.detail)
        #expect(d[0] == "Before: Automatic · set by PerfLimiter: Low Power")
        #expect(d[1] == "Before: managed by macOS · set by PerfLimiter: 3000 rpm · this fan turns at 2980 rpm now")
        #expect(d[2] == "Before: managed by macOS · set by PerfLimiter: 40 GB")
        #expect(Recovery.plan(f).items[0].byHand?.contains("on battery") == true)
    }

    @Test func anUnfinishedRestoreComesFirstAndCanBeRetried() {
        let r = Recovery.plan(facts([field("gpu.cap", .applied),
                                     field("fan.speed", .restorePending, scope: "0", note: "The controller refused.")]))
        #expect(r.headline == "1 setting is waiting to be given back")
        #expect(r.items.map(\.state) == [.restorePending, .held])
        #expect(r.items[0].field == FieldKey("fan.speed", scope: "0"))
        #expect(r.items[0].detail.contains("The controller refused.") && r.items[0].undo.hasPrefix("Press Retry."))
    }

    @Test func aChangeThePersonMadeIsNotCountedAsActive() {
        let r = Recovery.plan(facts([field("power.mode", .userOverride, scope: "ac")]))
        #expect(r.headline == "PerfLimiter holds nothing")
        #expect(r.items.map(\.state) == [.leftToYou])
        #expect(r.items[0].undo.hasPrefix("Nothing to undo"))
    }

    @Test func aSilentHelperIsNeverAnAllClear() {
        #expect(Recovery.plan(facts(answering: false)).headline == "What is changed now is not fully known")
        var f = facts([field("gpu.cap", .applied), field("fan.speed", .restorePending, scope: "0")], answering: false)
        f.pausesApps = true; f.appBudgets = 2
        let r = Recovery.plan(f)
        #expect(r.items.allSatisfy { $0.state == .unknown })
        #expect(r.items.allSatisfy { $0.field == nil })       // no Retry that cannot be carried out
        #expect(r.items.contains { $0.undo == "When the helper answers again, press Retry." })
        #expect(r.notes.contains { $0.contains("not answering") })
    }

    @Test func holdsThatAreInNoJournalAreListedToo() {
        var f = facts()
        f.pausesApps = true; f.appBudgets = 1; f.optimizeOn = true; f.sustainedPerformance = true; f.extraBrightness = true; f.resumeAfterRestart = true
        let r = Recovery.plan(f)
        #expect(r.items.map(\.id) == ["sustained", "optimize", "cpu.budget", "apps", "brightness.extra"])
        #expect(r.items.map(\.title)[3] == "1 app budget")
        #expect(r.headline == "5 changes are active")
        #expect(r.notes.contains { $0.contains("after a restart") })
    }

    @Test func withoutAHelperOnlyTheAppsOwnChangesAreListed() {
        var f = RecoveryFacts()
        f.helperFields = [field("gpu.cap", .applied)]       // left from before it was removed
        f.userFields = [field("display.brightness", .applied, title: "Brightness", original: .number(72), applied: .number(55))]
        let r = Recovery.plan(f)
        #expect(r.items.map(\.title) == ["Brightness"] && r.items[0].detail == "Before: 72 % · set by PerfLimiter: 55 %")
        #expect(r.headline == "1 change is active" && r.notes.isEmpty)
    }
}
