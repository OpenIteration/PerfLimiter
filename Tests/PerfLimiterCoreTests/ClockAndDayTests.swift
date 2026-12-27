// The date is changed by a person, or written another way: what is kept in the history does not depend on it.
import Testing
import Foundation
@testable import PerfLimiterCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let day = 86400.0

@Suite struct ClockChanges {
    @Test func aStepAheadIsNotBelievedUntilItHasHeldForADay() {
        var c = ClockTrust(now: t0, steady: 0)
        let normal = c.trusts(t0.addingTimeInterval(10 * day), steady: 10 * day)
        #expect(normal, "ten days asleep are not a step")
        let ahead = t0.addingTimeInterval(40 * day)
        let first = c.trusts(ahead, steady: 10 * day + 300)
        let soon = c.trusts(ahead.addingTimeInterval(3600), steady: 10 * day + 3900)
        #expect(!first && !soon)
        let back = c.trusts(t0.addingTimeInterval(10 * day + 7200), steady: 10 * day + 7200)
        #expect(back, "the right date again")
        _ = c.trusts(ahead, steady: 10 * day + 7500)
        let settled = c.trusts(ahead.addingTimeInterval(day), steady: 11 * day + 7500)
        #expect(settled)
    }
    @Test func aDateDoubtedAtTheStartNeedsADayToo() {
        var c = ClockTrust(now: t0, steady: 0)
        c.doubt(now: t0, steady: 0)
        let early = c.trusts(t0.addingTimeInterval(3600), steady: 3600), later = c.trusts(t0.addingTimeInterval(day), steady: day)
        #expect(!early && later)
    }
    private func minutes(_ h: HistoryStore, from: Date) {
        for i in 0..<300 { h.add(HistorySample(time: from.addingTimeInterval(Double(i)), values: [.gpuPower: 30])) }
    }
    @Test func aMinuteWithAFarDateDoesNotEmptyTheMemory() {
        let h = HistoryStore(retentionDays: 7)
        minutes(h, from: t0)
        let before = h.storedMinutes
        minutes(h, from: t0.addingTimeInterval(30 * day))
        #expect(h.storedMinutes > before)
    }
    @Test func openedWithAFarDateTheFileStays() throws {
        let dir = NSTemporaryDirectory() + "plclock-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let files = HistoryFiles(directory: dir), h = HistoryStore(retentionDays: 7)
        minutes(h, from: t0); files.flush(h)
        let size = files.bytesOnDisk, ahead = HistoryStore(retentionDays: 7)
        let doubtful = files.load(into: ahead, now: t0.addingTimeInterval(30 * day))
        #expect(doubtful && files.bytesOnDisk == size && ahead.storedMinutes == 4)
        let right = HistoryStore(retentionDays: 7)
        let again = files.load(into: right, now: t0.addingTimeInterval(400))
        #expect(!again && right.storedMinutes == 4)
    }

    @Test func eventsAreTakenOnceAlsoAfterTheClockWentBack() {
        func e(_ s: Double, _ text: String) -> CoreEvent { CoreEvent(time: t0.addingTimeInterval(s), key: nil, text: text) }
        var seen = EventsSeen(since: t0)
        let old = e(-50, "before the start"), a = e(100, "a"), b = e(200, "b")
        let first = seen.fresh(in: [old, b, a], now: t0.addingTimeInterval(210)).map(\.text)
        #expect(first == ["a", "b"])
        let c = e(-7000, "after the change")
        let second = seen.fresh(in: [old, a, b, c], now: t0.addingTimeInterval(-6990)).map(\.text)
        #expect(second == ["after the change"])
        // The helper was silent for a moment: its list comes again.
        let none = seen.fresh(in: [], now: t0.addingTimeInterval(-6980)), third = seen.fresh(in: [old, a, b, c], now: t0.addingTimeInterval(-6970))
        #expect(none.isEmpty && third.isEmpty)
    }
    /// The app's own list keeps an event for the whole run, while the helper's moves on, 20 at a time.
    @Test func anEventThatStaysListedIsTakenOnce() {
        func e(_ i: Int) -> CoreEvent { CoreEvent(time: t0.addingTimeInterval(Double(i)), key: nil, text: "\(i)") }
        let own = e(1), helper = (2...1001).map(e)
        var seen = EventsSeen(since: t0), taken: [String] = []
        for i in helper.indices {
            let listed = [own] + helper[max(0, i - 19)...i]
            taken += seen.fresh(in: listed, now: t0.addingTimeInterval(2000)).map(\.text)
        }
        #expect(taken == (1...1001).map(String.init), "each once, in order")
    }
}

@Suite struct BatteryDayNames {
    @Test func theKeyIsTheSameEverywhere() {
        let utc = TimeZone(identifier: "UTC")!
        #expect(BatteryDay.key(for: Date(timeIntervalSince1970: 1_798_243_200), in: utc) == "2026-12-26")
    }
    /// As DateFormatter wrote them up to 2.5.0 in these regions.
    @Test(arguments: ["ar_EG", "ar_SA", "fa_IR", "th_TH", "ja_JP@calendar=japanese", "en_US"]) func daysAlreadySavedAreReadBack(region: String) throws {
        let f = DateFormatter(); f.locale = Locale(identifier: region); f.calendar = f.locale.calendar
        f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
        let days: [BatteryDay] = (0..<4).map { i in
            BatteryDay(day: f.string(from: Date(timeIntervalSince1970: 1_798_243_200 + Double(i) * day)), cycles: 90, maxCapacityPercent: 91, segment: 0)
        }
        let h = HistoryStore()
        h.loadBatteryDays(try JSONEncoder().encode(days))
        #expect(h.batteryDays.map(\.day) == ["2026-12-26", "2026-12-27", "2026-12-28", "2026-12-29"], "\(days.map(\.day))")
        #expect(BatteryTrend.points(h.batteryDays).map(\.x) == [0, 1, 2, 3])
    }
}
