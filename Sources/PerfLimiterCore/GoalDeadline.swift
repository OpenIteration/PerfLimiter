// GoalDeadline.swift: "make it to 5 PM". The energy that is left, less a reserve, over the hours that
// are left, is what the WHOLE Mac may use on average. It is put beside what the whole Mac used lately.
// It is a figure to read. Nothing turns it into a GPU limit: a plan holds levels, never these watts.
import Foundation

/// What the whole Mac used lately while it ran on its battery.
public struct RecentUse: Equatable, Sendable {
    public var watts: Double
    /// Time the readings cover.
    public var seconds: Double
    public var until: Date
    public init(watts: Double, seconds: Double, until: Date) { self.watts = watts; self.seconds = seconds; self.until = until }

    /// Less than this, or older, says nothing about now.
    public static let leastSeconds = 120.0, staleAfter = 120.0

    /// From the last 15 minutes of whole-Mac power. `since` = when the Mac began to run on its battery.
    public init?(_ view: HistoryView, since: Date, now: Date) {
        guard view.metric == .systemPower, !view.estimated else { return nil }
        let points = view.points.filter { $0.start >= since && $0.start <= now }.compactMap { p in p.stat.map { (p.start, $0.mean) } }.filter { $0.1.isFinite && $0.1 > 0 }
        let covered = Double(points.count) * view.range.step
        guard let last = points.last?.0, covered >= Self.leastSeconds, now.timeIntervalSince(last) <= Self.staleAfter else { return nil }
        self.init(watts: points.reduce(0) { $0 + $1.1 } / Double(points.count), seconds: covered, until: last)
    }
}

public struct BatteryPower: Equatable, Sendable {
    public var hasBattery: Bool, onAC: Bool
    /// Energy left now; nil when it could not be read, or the reading is old.
    public var availableWh: Double?
    public var chargePercent: Double?
    public var recent: RecentUse?
    public init(hasBattery: Bool, onAC: Bool, availableWh: Double? = nil, chargePercent: Double? = nil, recent: RecentUse? = nil) {
        self.hasBattery = hasBattery; self.onAC = onAC; self.availableWh = availableWh; self.chargePercent = chargePercent; self.recent = recent
    }
}

public struct BatteryDeadline: Equatable, Sendable {
    public enum Standing: Equatable, Sendable { case noBattery, onAdapter, noReading, pastReserve, budgetOnly, within, over }
    public let standing: Standing
    /// The whole Mac's average until the end; nil when it cannot be worked out.
    public let budgetWatts: Double?
    public let recent: RecentUse?
    /// In words, most important first.
    public let lines: [String]

    public static let wholeMac = "This is a figure for the whole Mac: screen, chip, memory and everything plugged in. It is never sent to the GPU as a power limit."

    public init(_ b: BatteryPower, reservePercent: Int, now: Date, end: Date, clock: (Date) -> String) {
        func done(_ s: Standing, _ lines: [String], budget: Double? = nil, recent: RecentUse? = nil) -> (Standing, Double?, RecentUse?, [String]) { (s, budget, recent, lines) }
        let r: (Standing, Double?, RecentUse?, [String])
        let w = { (v: Double) in String(format: v < 10 ? "%.1f W" : "%.0f W", v) }
        if !b.hasBattery {
            r = done(.noBattery, ["This Mac has no battery, so there is no battery deadline."])
        } else if b.onAC {
            r = done(.onAdapter, ["The Mac is on its power adapter. A battery deadline starts once it runs on its battery."])
        } else if let wh = b.availableWh, let p = b.chargePercent, wh > 0, p > 0 {
            let reserve = wh / p * Double(reservePercent), hours = end.timeIntervalSince(now) / 3600
            if p <= Double(reservePercent) {
                r = done(.pastReserve, ["The battery is at \(Int(p.rounded())) %, which is already the reserve of \(reservePercent) %."])
            } else if let budget = GoalPlanner.budget(usableWh: wh, reserveWh: reserve, hoursRemaining: hours) {
                let first = "To reach \(clock(end)) with \(reservePercent) % left, the whole Mac may use \(w(budget.averageWatts)) on average "
                    + String(format: "(%.0f Wh in the battery, %.0f Wh kept back, %.1f h).", wh, reserve, hours)
                let about = "The energy is estimated from the battery’s charge and voltage, and use changes with what you do."
                if let u = b.recent {
                    let minutes = max(Int((u.seconds / 60).rounded()), 1), over = u.watts > budget.averageWatts
                    let lasts = clock(now.addingTimeInterval((wh - reserve) / u.watts * 3600))
                    r = done(over ? .over : .within, [
                        first,
                        "In \(minutes) min of recent readings on battery it used \(w(u.watts)): " + (over ? "too much for this deadline. At that rate the reserve is reached at about \(lasts)."
                                                                                                    : "that fits, as long as it stays there."),
                        about,
                    ], budget: budget.averageWatts, recent: u)
                } else {
                    r = done(.budgetOnly, [first, "There is no recent reading of what the Mac uses on its battery, so whether that is enough is not known yet. It takes about two minutes on battery.", about], budget: budget.averageWatts)
                }
            } else { r = done(.noReading, ["The end is too close or too far away to work out a figure."]) }
        } else {
            r = done(.noReading, ["The energy left in the battery could not be read just now, so no figure is given."])
        }
        (standing, budgetWatts, recent) = (r.0, r.1, r.2)
        lines = r.1 == nil ? r.3 : r.3 + [Self.wholeMac]
    }

    /// Why the goal cannot start.
    public var problem: String? { [.noBattery, .onAdapter, .pastReserve].contains(standing) ? lines.first : nil }
}
