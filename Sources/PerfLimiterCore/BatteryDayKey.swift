// BatteryDayKey.swift: the name of a day in the battery record, the same in every region, calendar and number setting.
import Foundation

extension BatteryDay {
    /// yyyy-MM-dd in the Gregorian calendar with plain digits, by the local day.
    public static func key(for date: Date, in zone: TimeZone = .current) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = zone
        let d = c.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }

    /// Up to 2.5.0 the day was written in the Mac's own calendar and digits. Such days are read back here; one that
    /// cannot be told for certain stays as it is.
    static func repaired(_ days: [BatteryDay]) -> [BatteryDay] {
        var out: [BatteryDay] = []
        for var d in days {
            d.day = plain(d.day)
            if let i = out.firstIndex(where: { $0.day == d.day }) { out[i] = d } else { out.append(d) }
        }
        return out
    }

    private static let years = 2020...2050
    static func plain(_ day: String) -> String {
        let digits = String(day.map { ch -> Character in ch.wholeNumberValue.flatMap { "\($0)".first } ?? ch })
        let p = digits.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, !years.contains(p[0]) else { return digits }
        let utc = TimeZone(identifier: "UTC")!
        // The same year number means years far apart in these calendars, so at most one of them fits.
        for id in [Calendar.Identifier.buddhist, .persian, .islamicUmmAlQura, .japanese] {
            var c = Calendar(identifier: id); c.timeZone = utc
            var parts = DateComponents(year: p[0], month: p[1], day: p[2])
            if id == .japanese { parts.era = c.component(.era, from: Date(timeIntervalSince1970: 1_780_000_000)) }
            guard let date = c.date(from: parts) else { continue }
            let key = key(for: date, in: utc)
            if let y = Int(key.prefix(4)), years.contains(y) { return key }
        }
        return digits
    }
}
