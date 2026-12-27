// A call or a file copy in the middle of pausing, and days of readings on a virtual clock.
// The processes are a made-up table; nothing running on this Mac is looked at or signalled.
import Testing
import Foundation
@testable import PerfLimiterCore

private final class Table: ProcessActuator, HoldLedger {
    var records: [ProcessRecord] = [], stopped: Set<Int32> = [], disk: [HoldEntry] = []
    func add(_ pid: Int32, _ name: String, _ path: String, parent: Int32 = 1) {
        records.append(ProcessRecord(id: ProcessIdentity(pid: pid, startSec: UInt64(pid), startUsec: 0), parent: parent, uid: 501, name: name, path: path))
    }
    var ids: Set<ProcessIdentity> { Set(records.map(\.id)) }
    func look(_ i: ProcessIdentity) -> ProcessLook { ids.contains(i) ? (stopped.contains(i.pid) ? .stopped : .running) : .gone }
    func pause(_ p: Int32) -> Bool { stopped.insert(p); return true }
    func resume(_ p: Int32) -> Bool { stopped.remove(p); return true }
    func setBackground(_ p: Int32, _ on: Bool) -> Bool { true }
    func isBackground(_ p: Int32) -> Bool { false }
    func watchedByShell(_ p: Int32) -> Bool { false }
    func offspring(of roots: Set<ProcessIdentity>) -> [Offspring] { [] }
    func write(_ e: [HoldEntry]) -> Bool { disk = e; return true }
    func read() -> [HoldEntry]? { disk }

    /// What may be paused: everything the "Never pause" list does not cover.
    func wanted(neverPause: [String]) -> Set<ProcessIdentity> {
        ids.subtracting(NeverSlow.covered(records, typed: neverPause, shownNames: { _ in [] }))
    }
}

private func mac() -> Table {
    let t = Table()
    t.add(10, "Meet", "/Applications/Meet.app/Contents/MacOS/Meet")
    t.add(11, "Meet Helper", "/Applications/Meet.app/Contents/Frameworks/Meet Helper.app/Contents/MacOS/Meet Helper", parent: 10)
    t.add(20, "Finder", "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder")
    t.add(21, "cp", "/bin/cp", parent: 20)
    t.add(30, "Render", "/Applications/Render.app/Contents/MacOS/Render")
    return t
}

@Suite struct PausingAroundACallOrACopy {
    @Test func aListedAppItsHelpersAndWhatItStartedAreNeverStopped() {
        let t = mac(), keeper = HoldKeeper(actuator: t, ledger: t, guarded: { true })
        keeper.admit(t.wanted(neverPause: ["Meet", "Finder"]))
        for id in t.ids { keeper.pause(id) }
        #expect(t.stopped == [30])
    }
    @Test func addingACallToTheListWhileItIsPausedResumesItAtOnce() {
        let t = mac(), keeper = HoldKeeper(actuator: t, ledger: t, guarded: { true })
        keeper.admit(t.wanted(neverPause: []))
        for id in t.ids { keeper.pause(id) }
        #expect(t.stopped == [10, 11, 20, 21, 30])
        keeper.admit(t.wanted(neverPause: ["Meet"]))
        #expect(t.stopped == [20, 21, 30])
        keeper.releaseAll()
        #expect(t.stopped.isEmpty)
    }
    @Test func sleepAndTheWatchdogGoingAwayBothResumeEverything() {
        var watched = true
        let t = mac(), keeper = HoldKeeper(actuator: t, ledger: t, guarded: { watched })
        keeper.admit(t.ids)
        for id in t.ids { keeper.pause(id) }
        keeper.suspend(true)
        #expect(t.stopped.isEmpty && !keeper.pause(t.records[0].id))
        keeper.suspend(false)
        for id in t.ids { keeper.pause(id) }
        watched = false
        keeper.admit(t.ids)
        #expect(t.stopped.isEmpty)
    }
}

@Suite struct VirtualDaysStayBounded {
    /// Three days at one reading every five seconds, one day kept, a sentence a minute.
    @Test func historyAndEventsStopGrowing() {
        let store = HistoryStore(retentionDays: 1)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var minutes: [Int] = []
        for n in 0..<(3 * 17_280) {
            let now = start.addingTimeInterval(Double(n) * 5)
            store.add(HistorySample(time: now, values: [.systemPower: 20, .cpuUsage: Double(n % 100)]))
            if n % 12 == 0 { store.log(HistoryEvent(time: now, kind: .note, text: "reading \(n)")) }
            if n % 17_280 == 17_279 { minutes.append(store.storedMinutes) }
        }
        #expect(minutes.count == 3 && minutes.allSatisfy { $0 <= 1441 } && minutes[2] == minutes[1])
        #expect(store.events.count == HistoryStore.maxEvents)
        let end = start.addingTimeInterval(3 * 86400)
        let quarter = store.view(.cpuUsage, .quarter, now: end)
        #expect(quarter.observedSeconds <= HistoryRange.quarter.seconds)
    }
}
