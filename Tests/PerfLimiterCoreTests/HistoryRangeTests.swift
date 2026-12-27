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
    /// Single readings are kept for 15 minutes, so the 15 before come from the minutes.
    @Test func theQuarterHourBeforeIsThere() {
        let s = HistoryStore()
        for i in 0..<3600 { s.add(HistorySample(time: now.addingTimeInterval(Double(i) - 3600), values: [.cpuUsage: i < 2700 ? 20 : 80])) }
        #expect(s.previousPeriodText(.cpuUsage, .quarter, now: now).hasPrefix("The 15 min before: min 20 % · mean 20 % · peak 20 %"), "\(s.previousPeriodText(.cpuUsage, .quarter, now: now))")
    }
    /// The minute in which this period began belongs to it, not to the one before.
    @Test func aJumpAtTheBoundaryIsNotInThePeriodBefore() {
        for (range, length) in [(HistoryRange.quarter, 900), (.hour, 3600)] {
            let s = HistoryStore(), late = now.addingTimeInterval(25)
            for i in 0..<(2 * length) { s.add(HistorySample(time: late.addingTimeInterval(Double(i - 2 * length)), values: [.cpuUsage: i <= length ? 20 : 80])) }
            let text = s.previousPeriodText(.cpuUsage, range, now: late)
            #expect(text.hasPrefix("The \(range.rawValue) before: min 20 % · mean 20 % · peak 20 %"), "\(text)")
        }
    }
}

@Suite struct MeanOverTime {
    /// Closed for 23 hours at 8 W, open for one at 30 W: readings every 30 seconds, then every second.
    @Test func secondsCountNotReadings() throws {
        let s = HistoryStore()
        for i in 0..<(23 * 120) { s.add(HistorySample(time: now.addingTimeInterval(Double(i) * 30 - 86400), values: [.systemPower: 8], every: 30)) }
        for i in 0..<3600 { s.add(HistorySample(time: now.addingTimeInterval(Double(i) - 3600), values: [.systemPower: 30])) }
        let v = s.view(.systemPower, .day, now: now), mean = try #require(v.mean), wh = try #require(v.wattHours)
        #expect(abs(mean - 8.92) < 0.1 && v.min == 8 && v.peak == 30, "\(mean)")
        #expect(abs(mean - wh / (v.observedSeconds / 3600)) < 0.1, "the mean and the energy agree")
    }
    @Test func alsoInsideOnePointAndInTheLastMinutes() throws {
        let s = HistoryStore()
        for i in 0..<10 { s.add(HistorySample(time: now.addingTimeInterval(Double(i) * 30 - 600), values: [.cpuUsage: 10], every: 30)) }
        for i in 0..<300 { s.add(HistorySample(time: now.addingTimeInterval(Double(i) - 300), values: [.cpuUsage: 50])) }
        let quarter = try #require(s.view(.cpuUsage, .quarter, now: now).mean), week = try #require(s.view(.cpuUsage, .week, now: now).points.last?.stat?.mean)
        #expect(abs(quarter - 30) < 2 && abs(week - 30) < 2, "\(quarter) \(week)")
    }
    @Test func aViewKnowsWhenItEnds() {
        for r in HistoryRange.allCases { #expect(store([(0.001, 5)]).view(.cpuUsage, r, now: now).end == now, "\(r)") }
    }
}

@Suite struct OlderMinutes {
    private func line(_ stats: String) -> String { #"{"b":{"t":1799999940,"seconds":60,"stats":{\#(stats)},"joules":{"cpuPower":0}}}"# }
    @Test func aCPUPowerOfZeroFromBeforeIsNoReading() {
        let s = HistoryStore(); s.load(lines: [line(#""cpuPower":[0,0,0,60],"cpuUsage":[5,5,300,60]"#)], now: now)
        let v = s.view(.cpuPower, .hour, now: now)
        #expect(v.mean == nil && v.wattHours == nil && s.view(.cpuUsage, .hour, now: now).mean == 5)
    }
    @Test func otherMinutesStayAsTheyWere() {
        let old = HistoryStore(); old.load(lines: [line(#""cpuPower":[0,4,120,60]"#)], now: now)
        #expect(old.view(.cpuPower, .hour, now: now).mean == 2)
        let new = HistoryStore(); new.load(lines: [line(#""cpuPower":[0,0,0,60],"memoryPressure":[1,1,60,60]"#)], now: now)
        #expect(new.view(.cpuPower, .hour, now: now).mean == 0)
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
