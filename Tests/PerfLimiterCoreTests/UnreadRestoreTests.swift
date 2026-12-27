// What cannot be read is not guessed: values written but not read back, and a damaged journal.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct ValueThatCouldNotBeReadBack {
    /// 0 is the person's, 1 is held, 2 is written and every read after it fails.
    private func rewriteWithoutReads(_ ac: FakeAdapter, _ store: MemoryJournalStore) -> ControlCoordinator {
        let (c, _) = rig([ac], store: store)
        let t = c.beginSession()!
        #expect(c.apply(acKey, .number(1), token: t) == .applied(.number(1)))
        ac.afterWrite = { ac.failRead = true }
        guard case .failed(let why) = c.apply(acKey, .number(2), token: t) else { Issue.record("must fail"); return c }
        #expect(why.contains("restore pending"))
        ac.afterWrite = nil
        return c
    }

    @Test func theOriginalComesBackOnceReadsWork() {
        let ac = mode("ac", 0)
        let c = rewriteWithoutReads(ac, MemoryJournalStore())
        #expect(!c.retryPending().clean)                    // still unreadable: the value stays on record
        ac.failRead = false
        #expect(c.turnOff(reason: "test").clean)
        #expect(ac.hardware == .number(0) && c.ownedCount == 0)
    }

    @Test func aValueThePersonChoseMeanwhileStays() {
        let ac = mode("ac", 0)
        let c = rewriteWithoutReads(ac, MemoryJournalStore())
        ac.failRead = false
        ac.hardware = .number(3)
        #expect(c.turnOff(reason: "test").items.map(\.outcome) == [.keptUserChange(.number(3))])
        #expect(ac.hardware == .number(3))
    }

    /// The helper dies during the second write, and the first read of the next one fails.
    @Test func afterACrashAFailedFirstReadChangesNothing() {
        let ac = mode("ac", 0), store = MemoryJournalStore()
        let (c, _) = rig([ac], store: store)
        let t = c.beginSession()!
        _ = c.apply(acKey, .number(1), token: t)
        var duringWrite: JournalFile?
        ac.duringApply = { duringWrite = store.file }
        _ = c.apply(acKey, .number(2), token: t)
        ac.duringApply = nil
        store.file = duringWrite
        #expect(ac.hardware == .number(2) && duringWrite?.records.first?.phase == .intent)
        ac.failRead = true
        let next = ControlCoordinator(adapters: [ac], store: store, clock: VirtualClock())
        #expect(!next.start().clean)
        #expect(!next.retryPending(automatic: true).clean)
        ac.failRead = false
        #expect(next.retryPending(automatic: true).items.map(\.outcome) == [.restored(.number(0))])
        #expect(ac.hardware == .number(0))
    }

    @Test func aConfirmedValueLeavesNoSecondCandidate() {
        let ac = mode("ac", 0)
        let c = rewriteWithoutReads(ac, MemoryJournalStore())
        #expect(c.records.first?.possiblyWritten == [.number(2)])
        ac.failRead = false
        let t = c.beginSession()!
        #expect(c.apply(acKey, .number(1), token: t) == .applied(.number(1)))
        #expect(c.records.first?.possiblyWritten == nil)
        ac.hardware = .number(2)                            // now it is the person's own
        #expect(c.turnOff(reason: "test").items.map(\.outcome) == [.keptUserChange(.number(2))])
    }
}

@Suite struct DamagedJournal {
    private func damaged(keeping bytes: Int, _ body: (String, FakeAdapter) throws -> Void) throws {
        let dir = NSTemporaryDirectory() + "perflimiter-damaged-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = dir + "/journal.json", ac = mode("ac", 0)
        let c = ControlCoordinator(adapters: [ac], store: FileJournalStore(path: path), clock: VirtualClock())
        c.start()
        _ = c.apply(acKey, .number(1), token: c.beginSession()!)
        let whole = try Data(contentsOf: URL(fileURLWithPath: path))
        #expect(whole.count > 300)
        try whole.prefix(bytes < 0 ? whole.count + bytes : bytes).write(to: URL(fileURLWithPath: path))
        try body(path, ac)
    }

    @Test(arguments: [0, 1, 300, -1])
    func uninstallDoesNotCallItRestored(bytes: Int) throws {
        try damaged(keeping: bytes) { path, ac in
            let before = try Data(contentsOf: URL(fileURLWithPath: path))
            let c = ControlCoordinator(adapters: [ac], store: FileJournalStore(path: path), clock: VirtualClock())
            let report = HelperLifecycle.recover(core: c)
            #expect(!report.clean && report.remaining.contains("cannot be read"))
            #expect(c.mode == .recoveryPending)
            #expect(!c.events.contains { $0.text.contains("macOS manages everything again") })
            #expect(HelperLifecycle.recoverStatus(owned: c.ownedCount, journalReadable: c.journalIsHealthy,
                                                  stuckProcesses: 0, processRecordReadable: true) == .unreadableRecord)
            #expect(!c.retryPending(automatic: true).clean && c.mode == .recoveryPending)
            c.giveUp(acKey)
            #expect(c.mode == .recoveryPending)
            #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == before)      // kept as it was
            var asked = false
            HelperLifecycle.handBackInterruptedFans(FileJournalStore(path: path)) { asked = true }
            #expect(asked)
        }
    }

    /// The way forward the uninstaller names: move the file aside, then uninstall again.
    @Test func withoutTheDamagedFileTheUninstallCanFinish() throws {
        try damaged(keeping: 0) { path, ac in
            try FileManager.default.removeItem(atPath: path)
            let c = ControlCoordinator(adapters: [ac], store: FileJournalStore(path: path), clock: VirtualClock())
            #expect(HelperLifecycle.recover(core: c).clean && c.journalIsHealthy)
        }
    }

    @Test func exitStatus() {
        func s(_ owned: Int, _ journal: Bool, _ stuck: Int, _ processes: Bool) -> Int32 {
            HelperLifecycle.recoverStatus(owned: owned, journalReadable: journal, stuckProcesses: stuck, processRecordReadable: processes).rawValue
        }
        #expect(s(0, true, 0, true) == 0)
        #expect(s(1, true, 0, true) == 3 && s(0, true, 1, true) == 3)
        #expect(s(0, false, 0, true) == 4 && s(0, true, 0, false) == 4)
    }
}
