// What this version keeps, asks and says for somebody who comes from 2.5.0 or earlier, or goes back.
import Testing
import Foundation
@testable import PerfLimiterCore
import PerfLimiterShared

@Suite struct ComingFromAnEarlierVersion {
    @Test func aGPULimitTickedForOptimizeCountsAsInUse() {
        var c = ExperimentalConsent()
        c.keepInUse(gpuLevel: 100, optimizeGPU: true, fansFixed: false, gpuMemorySet: false)
        #expect(c.allowed == [.gpuPower])
    }
    @Test func theOptimizeTicksAreKeptWhereTheOlderVersionReadsThem() throws {
        let name = "pl-ticks-\(UUID().uuidString)", d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        #expect(OptimizeTicks.read(d) == nil)
        OptimizeTicks.write([.gpuCap, .brightness], d)
        #expect(d.stringArray(forKey: "optimizeAllowed") == ["brightness", "gpuCap"])       // the form 2.4.2 reads
        OptimizeTicks.write([], d)
        #expect(OptimizeTicks.read(d) == [])                                               // nothing ticked is an answer too
    }
    @Test func theUpdateSaysWhatItEnds() {
        #expect(HelperAccess.updateNote(limits: false, others: false, comesBack: false) == nil)
        #expect(HelperAccess.updateNote(limits: true, others: false, comesBack: true) == nil)
        #expect(HelperAccess.updateNote(limits: true, others: false, comesBack: false)?.contains("switches off") == true)
        #expect(HelperAccess.updateNote(limits: true, others: true, comesBack: true) != nil)       // fans never come back
    }
}

@Suite struct SwitchingOffForSomebodyElse {
    @Test func anAppWhoseUserIsAwayDoesNotEndThePersonsLimits() {
        #expect(!ConsoleOwner.maySwitchOff(user: 502, console: 501, owner: 501))
        #expect(!ConsoleOwner.maySwitchOff(user: 502, console: nil, owner: 501))
    }
    @Test func theOwnerThePersonAtTheScreenAndRootAlwaysMay() {
        #expect(ConsoleOwner.maySwitchOff(user: 501, console: 502, owner: 501))
        #expect(ConsoleOwner.maySwitchOff(user: 502, console: 502, owner: 501))
        #expect(ConsoleOwner.maySwitchOff(user: 0, console: 501, owner: 501))
        #expect(ConsoleOwner.maySwitchOff(user: 502, console: 501, owner: nil))
    }
}

@Suite struct AGPULimitNoRecordNames {
    @Test func itIsLiftedOnlyWhenTheRecordCannotBeRead() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("pl-journal-\(UUID().uuidString).json").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        func lifted() -> Bool { var l = false; HelperLifecycle.liftUnrecordedGPULimit(FileJournalStore(path: path)) { l = true }; return l }
        #expect(!lifted())                                                  // no record: nothing was changed
        let core = ControlCoordinator(adapters: [mode("ac", 0)], store: FileJournalStore(path: path), clock: VirtualClock())
        core.start()
        _ = core.apply(acKey, .number(1), token: core.beginSession()!)
        #expect(!lifted())                                                  // readable: the coordinator does it
        try Data("{".utf8).write(to: URL(fileURLWithPath: path))
        #expect(lifted())
    }
}

@Suite struct RestartRecordFromAnEarlierHelper {
    @Test func aSavedRestartWithoutChoicesStillLoads() throws {
        let m = try JSONDecoder().decode(RestartMark.self, from: Data(#"{"quitAt":700000000}"#.utf8))
        #expect(m.quitAt != nil && m.choices == nil)
    }
}
