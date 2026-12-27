// Weekly and monthly battery health from made-up days.
import Testing
@testable import PerfLimiterCore

private func day(_ d: String, _ cap: Double?, cycles: Int? = nil, segment: Int = 0) -> BatteryDay {
    BatteryDay(day: d, cycles: cycles, maxCapacityPercent: cap, segment: segment)
}
// 21 December 2026 is a Monday.
private let twoWeeks = [day("2026-12-21", 90, cycles: 90), day("2026-12-22", 91, cycles: 91), day("2026-12-27", 92, cycles: 92),
                        day("2026-12-28", 88, cycles: 93), day("2026-12-29", 88), day("2026-12-30", nil), day("2026-12-31", 88, cycles: 94)]

@Suite struct BatteryByWeekAndMonth {
    @Test func weeksStartOnMondayAndNeedThreeDays() {
        let w = BatteryTrend.periods(twoWeeks, by: .week)
        #expect(w.map(\.label) == ["Week of 2026-12-21", "Week of 2026-12-28"])
        #expect(w[0].meanCapacity == 91 && w[0].days == 3 && w[0].cycles == 92)
        #expect(w[1].days == 3 && w[1].cycles == 94)                       // the day without a capacity does not count
        #expect(BatteryTrend.notEnough(w, span: .week) == nil)
    }
    @Test func oneMonthIsNotATrend() {
        let m = BatteryTrend.periods(twoWeeks, by: .month)
        #expect(m.map(\.label) == [] )                                     // six readings, ten are needed
        #expect(BatteryTrend.notEnough(m, span: .month)?.hasPrefix("Not enough data yet") == true)
    }
    @Test func twoBatteriesAreNeverAveragedTogether() {
        let days = [day("2026-12-21", 70), day("2026-12-22", 70), day("2026-12-23", 70),
                    day("2026-12-24", 100, segment: 1), day("2026-12-25", 100, segment: 1), day("2026-12-26", 100, segment: 1)]
        let w = BatteryTrend.periods(days, by: .week)
        #expect(w.map(\.meanCapacity) == [70, 100] && w.map(\.segment) == [0, 1])
        #expect(BatteryTrend.notEnough(w, span: .week) != nil)             // one week of each
    }
    @Test func pointsAreSpacedByRealDays() {
        let p = BatteryTrend.points([day("2027-01-02", 89), day("2026-12-30", 90), day("broken", 50), day("2026-12-31", nil)])
        #expect(p.map(\.x) == [0, 3] && p.map(\.capacity) == [90, 89])
        #expect(BatteryTrend.points([]).isEmpty)
    }
}
