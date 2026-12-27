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
    /// Days were saved the way the person's region writes them: maybe in other digits, and in its calendar.
    /// Its years tell which one, because all readings are from 2026 or later.
    private static func date(_ day: String) -> Date? {
        let p = day.split(separator: "-").compactMap { number($0) }
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        var c = calendar, year = p[0]
        switch year {
        case 1400..<1440: c = Calendar(identifier: .persian)
        case 1440..<1500: c = Calendar(identifier: .islamicUmmAlQura)
        case 2500..<2700: year -= 543                      // Buddhist: the same months and days
        default: break
        }
        c.timeZone = calendar.timeZone
        return c.date(from: DateComponents(year: year, month: p[1], day: p[2]))
    }
    private static func number(_ s: Substring) -> Int? {
        var n = 0
        guard !s.isEmpty, s.count <= 4 else { return nil }
        for c in s {
            guard let d = c.wholeNumberValue, (0...9).contains(d) else { return nil }
            n = n * 10 + d
        }
        return n
    }
    /// "2026-12-21"
    private static func plain(_ d: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func points(_ days: [BatteryDay]) -> [Point] {
        let dated = days.compactMap { d in date(d.day).flatMap { at in d.maxCapacityPercent.map { (at, d, $0) } } }.sorted { $0.0 < $1.0 }
        guard let first = dated.first?.0 else { return [] }
        return dated.map { Point(x: calendar.dateComponents([.day], from: first, to: $0.0).day ?? 0, day: plain($0.0), capacity: $0.2, segment: $0.1.segment, cycles: $0.1.cycles) }
    }

    /// Oldest first. Periods with too few readings are left out.
    public static func periods(_ days: [BatteryDay], by span: Span) -> [Period] {
        var order: [String] = [], groups: [String: (label: String, segment: Int, days: [BatteryDay])] = [:]
        let read = days.filter { $0.maxCapacityPercent != nil }
        let dated: [(at: Date, day: BatteryDay)] = read.compactMap { d in date(d.day).map { (at: $0, day: d) } }
        for (at, d) in dated.sorted(by: { $0.at < $1.at }) {
            let label: String
            if span == .month { label = String(plain(at).prefix(7)) } else {
                guard let start = calendar.dateInterval(of: .weekOfYear, for: at)?.start else { continue }
                label = "Week of " + plain(start)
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
