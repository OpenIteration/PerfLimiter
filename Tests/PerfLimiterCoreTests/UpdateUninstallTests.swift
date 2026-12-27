// A helper update and both ways of uninstalling, on pretend hardware. The order of calls is the
// one in Resources/install-helper.sh and Resources/uninstall.sh.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct HelperUpdate {
    /// install-helper.sh stops the old helper (SIGTERM) and starts the new one.
    @Test func withoutResumeTheUpdateLeavesEverythingAsItWas() {
        let h = SimulatedHelper(resume: false)
        h.limitsOn()
        #expect(h.stop()?.clean == true)
        #expect(h.untouched && h.core.ownedCount == 0)
        h.boot()
        #expect(h.untouched && h.core.mode == .monitoring && h.token == nil)
    }

    @Test func withResumeTheNewHelperKeepsTheTrueOriginal() {
        let h = SimulatedHelper(resume: true)
        h.limitsOn()
        #expect(h.stop() == nil)
        #expect(h.gpu.hardware == .systemManaged)           // a GPU cap never outlives the helper
        #expect(h.ac.hardware == .number(1))                // the energy mode stays, on record
        #expect(h.store.file?.records.first { $0.key == acKey }?.baseline.value == .number(0))
        h.boot()
        #expect(h.limited)
        #expect(h.core.records.first { $0.key == acKey }?.baseline.value == .number(0))
        h.core.turnOff(reason: "test")
        #expect(h.untouched)
    }

    /// A journal in the format PerfLimiter 2.5.0 writes is still understood.
    @Test func theJournalOfTheReleasedHelperIsRestored() throws {
        let dir = NSTemporaryDirectory() + "perflimiter-update-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let journal = #"""
        {"generation":7,"intent":"managing","records":[{"applied":{"number":{"_0":1}},"attempts":0,"baseline":{"automatic":false,"confidence":"verified","source":"pmset -g custom","timestamp":788000000,"unit":"","value":{"number":{"_0":0}}},"expected":{"number":{"_0":1}},"generation":7,"key":{"field":"power.mode","scope":"ac"},"phase":"applied","requested":{"number":{"_0":1}},"schema":1,"session":"00000000-0000-0000-0000-000000000001","timestamp":788000000,"txn":"00000000-0000-0000-0000-000000000002"}],"schema":1,"session":"00000000-0000-0000-0000-000000000001","updated":788000000}
        """#
        try Data(journal.utf8).write(to: URL(fileURLWithPath: dir + "/journal.json"))
        let ac = mode("ac", 1)
        let c = ControlCoordinator(adapters: [ac], store: FileJournalStore(path: dir + "/journal.json"), clock: VirtualClock())
        #expect(c.start().clean && ac.hardware == .number(0))
    }
}

@Suite struct HelperUninstall {
    /// uninstall.sh: stop the helper, then run its `--recover`.
    @Test(arguments: [false, true])
    func theScriptGivesEverythingBack(_ resume: Bool) {
        let h = SimulatedHelper(resume: resume)
        h.limitsOn()
        h.stop()
        let core = ControlCoordinator(adapters: [h.gpu, h.ac], store: h.store, clock: VirtualClock())
        #expect(HelperLifecycle.recover(core: core).clean)
        #expect(h.untouched && core.ownedCount == 0 && core.mode == .disabled)
    }

    /// The script keeps the helper and its records when something cannot be restored (exit 3).
    @Test func aRestoreThatFailsKeepsTheRecord() {
        let h = SimulatedHelper(resume: true)
        h.limitsOn()
        h.stop()
        h.ac.failRelease = true
        let core = ControlCoordinator(adapters: [h.gpu, h.ac], store: h.store, clock: VirtualClock())
        #expect(!HelperLifecycle.recover(core: core).clean)
        #expect(core.ownedCount == 1 && h.store.file?.records.first?.baseline.value == .number(0))
        h.ac.failRelease = false                            // the script is run again
        let again = ControlCoordinator(adapters: [h.gpu, h.ac], store: h.store, clock: VirtualClock())
        #expect(HelperLifecycle.recover(core: again).clean && h.untouched)
    }

    /// The app's own Uninstall button: the helper is told to stop for good.
    @Test func theShutdownRequestLeavesNothingToResume() {
        let h = SimulatedHelper(resume: true)
        h.limitsOn()
        #expect(h.stop(persistDisabled: true)?.clean == true)
        #expect(h.untouched && h.core.mode == .disabled && !h.state.cleanStop)
        h.boot()
        #expect(h.untouched && h.token == nil)
    }
}
