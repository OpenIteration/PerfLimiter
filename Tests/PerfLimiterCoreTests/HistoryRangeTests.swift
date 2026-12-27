// The 30-day range, the period before, and the note filter. All readings are made up.
import Testing
import Foundation
@testable import PerfLimiterCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private func store(_ readings: [(daysAgo: Double, cpu: Double)], keep: Int = 30) -> HistoryStore {
    let s = HistoryStore(retentionDays: keep)
    for r in readings { s.add(HistorySample(time: now.addingTimeInterval(-r.daysAgo * 86400), values: [.cpuUsage: r.cpu])) }
    return s
}

@Suite struct ThirtyDayRange {
    @Test func itCoversWhatCanBeKept() {
        #expect(HistoryRange.month.seconds == 30 * 86400)
        #expect(Int(HistoryRange.month.seconds / HistoryRange.month.step) == 180)
        let v = store([(29.5, 10), (15, 20), (0.001, 90)]).view(.cpuUsage, .month, now: now)
        #expect(v.points.count == 180 && v.min == 10 && v.peak == 90)
        #expect(v.points.filter { $0.stat != nil }.count == 3)
    }
    @Test func pruningStillEndsAtTheRetentionPeriod() {
        let s = store([(20, 10), (0.001, 90)], keep: 7)
        s.prune(now: now)
        #expect(s.view(.cpuUsage, .month, now: now).min == 90)
    }
}

@Suite struct PeriodBefore {
    @Test func saysWhatThereWasOrThatThereIsNothing() {
        #expect(store([(0.01, 50)]).previousPeriodText(.cpuUsage, .day, now: now) == "The 24 h before: no readings kept.")
    }
    @Test func aFewReadingsAreNotCompared() {
        #expect(store([(1.5, 50), (0.01, 50)]).previousPeriodText(.cpuUsage, .day, now: now) == "The 24 h before: too few readings to compare.")
    }
    @Test func enoughReadingsGiveTheFiguresAndTheirCoverage() {
        let s = HistoryStore()
        // Twenty of the sixty seconds before the last minute.
        for i in 0..<20 { s.add(HistorySample(time: now.addingTimeInterval(Double(i) - 100), values: [.cpuUsage: i < 10 ? 20 : 40])) }
        #expect(s.previousPeriodText(.cpuUsage, .minute, now: now) == "The 1 min before: min 20 % · mean 30 % · peak 40 % (readings cover 33 % of it).")
    }
}

@Suite struct NoteFilter {
    @Test func newestFirstAndByKind() {
        let events = [HistoryEvent(time: now.addingTimeInterval(-20), kind: .charger, text: "a"),
                      HistoryEvent(time: now, kind: .thermal, text: "b"),
                      HistoryEvent(time: now.addingTimeInterval(-10), kind: .charger, text: "c")]
        #expect(events.newestFirst(of: nil).map(\.text) == ["b", "c", "a"])
        #expect(events.newestFirst(of: .charger).map(\.text) == ["c", "a"])
        #expect(events.newestFirst(of: .note).isEmpty)
        #expect(Set(HistoryEvent.Kind.listed.map(\.title)).count == 7)
    }
}
