// BatteryTrend.swift — the recorded battery-health readings by day, week and month.
// Figures only as they were read: no projection, and two battery packs are never mixed.
import Foundation

public enum BatteryTrend {
    public enum Span: String, CaseIterable, Sendable {
        case week = "Weeks", month = "Months"
        /// Days with a reading that a week or a month needs before it is summed up.
        public var daysNeeded: Int { self == .week ? 3 : 10 }
    }

    public struct Period: Sendable, Equatable {
        public var label: String            // "Week of 2026-12-21" or "2026-12"
        public var segment: Int
        public var days: Int
        public var meanCapacity: Double
        public var cycles: Int?             // the highest count read in the period
    }

    /// One drawn point: `x` is days since the first reading.
    public struct Point: Sendable, Equatable { public var x: Int; public var day: String; public var capacity: Double; public var segment: Int; public var cycles: Int? }

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2; c.minimumDaysInFirstWeek = 4
        return c
    }
    private static func date(_ day: String) -> Date? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    public static func points(_ days: [BatteryDay]) -> [Point] {
        let dated = days.compactMap { d in date(d.day).flatMap { at in d.maxCapacityPercent.map { (at, d, $0) } } }.sorted { $0.0 < $1.0 }
        guard let first = dated.first?.0 else { return [] }
        return dated.map { Point(x: calendar.dateComponents([.day], from: first, to: $0.0).day ?? 0, day: $0.1.day, capacity: $0.2, segment: $0.1.segment, cycles: $0.1.cycles) }
    }

    /// Oldest first. Periods with too few readings are left out.
    public static func periods(_ days: [BatteryDay], by span: Span) -> [Period] {
        var order: [String] = [], groups: [String: (label: String, segment: Int, days: [BatteryDay])] = [:]
        for d in days.sorted(by: { $0.day < $1.day }) {
            guard d.maxCapacityPercent != nil, let at = date(d.day) else { continue }
            let label: String
            if span == .month { label = String(d.day.prefix(7)) } else {
                guard let start = calendar.dateInterval(of: .weekOfYear, for: at)?.start else { continue }
                let c = calendar.dateComponents([.year, .month, .day], from: start)
                label = String(format: "Week of %04d-%02d-%02d", c.year!, c.month!, c.day!)
            }
            let key = "\(d.segment)|\(label)"
            if groups[key] == nil { order.append(key); groups[key] = (label, d.segment, []) }
            groups[key]?.days.append(d)
        }
        return order.compactMap { key in
            guard let g = groups[key], g.days.count >= span.daysNeeded else { return nil }
            let caps = g.days.compactMap(\.maxCapacityPercent)
            return Period(label: g.label, segment: g.segment, days: g.days.count, meanCapacity: caps.reduce(0, +) / Double(caps.count), cycles: g.days.compactMap(\.cycles).max())
        }
    }

    /// Why nothing is summed up yet, or nil when at least two periods of one battery can be compared.
    public static func notEnough(_ periods: [Period], span: Span) -> String? {
        let most = Dictionary(grouping: periods, by: \.segment).values.map(\.count).max() ?? 0
        let unit = span == .week ? "weeks" : "months"
        return most >= 2 ? nil : "Not enough data yet: two \(unit) with readings on at least \(span.daysNeeded) days each are needed."
    }
}
