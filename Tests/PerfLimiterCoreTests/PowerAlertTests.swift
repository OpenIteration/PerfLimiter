// The battery notes, driven by simulated readings.
import Testing
import Foundation
@testable import PerfLimiterCore

private struct Run {
    var config = PowerAlertConfig(), state = PowerAlertState(), time = 0.0
    init(_ change: (inout PowerAlertConfig) -> Void) { change(&config) }
    mutating func read(_ percent: Double?, ac: Bool, charging: Bool = false, full: Bool = false, after: Double = 15) -> [PowerAlert] {
        time += after
        return PowerAlerts.evaluate(percent: percent, onAC: ac, isCharging: charging, fullyCharged: full, time: time, config: config, state: &state).map(\.alert)
    }
}

@Suite struct BatteryNotesEnd {
    private func holds(_ a: PowerAlert, _ percent: Double?, ac: Bool, charging: Bool = false, full: Bool = false) -> Bool {
        a.stillHolds(percent: percent, onAC: ac, isCharging: charging, fullyCharged: full, config: PowerAlertConfig())
    }
    @Test func aNoteEndsWithWhatItToldOf() {
        #expect(holds(.low, 20, ac: false) && holds(.low, 12, ac: false) && !holds(.low, 20, ac: true, charging: true) && !holds(.low, 60, ac: false))
        #expect(holds(.unplugged, 50, ac: false) && !holds(.unplugged, 50, ac: true))
        for a in [PowerAlert.fallingOnAdapter, .chargingPaused] {
            #expect(holds(a, 70, ac: true) && !holds(a, 70, ac: true, charging: true) && !holds(a, 70, ac: false) && !holds(a, 100, ac: true, full: true))
        }
    }
    /// macOS may go on saying "charged" for a while as the charge falls; the note is about the fall.
    @Test func aFallHoldsWhileMacOSStillSaysCharged() {
        var r = Run { $0.fallingOnAdapter = true }
        let full = r.read(100, ac: true, full: true), fell = r.read(95, ac: true, full: true)
        #expect(full.isEmpty && fell == [.fallingOnAdapter] && holds(.fallingOnAdapter, 95, ac: true, full: true))
        #expect(!holds(.fallingOnAdapter, 95, ac: true, charging: true, full: true) && !holds(.fallingOnAdapter, 95, ac: false, full: true))
        #expect(!holds(.chargingPaused, 95, ac: true, full: true))
    }
}

@Suite struct BatteryNotes {
    @Test func everyoneIsOffUntilChosen() {
        var r = Run { _ in }
        #expect(!r.config.anyOn)
        let all = [r.read(90, ac: true), r.read(10, ac: false), r.read(60, ac: true, after: 700), r.read(50, ac: true, after: 700)]
        #expect(all.flatMap { $0 }.isEmpty)
    }
    @Test func lowIsSaidOnceAndAgainOnlyAfterARecovery() {
        var r = Run { $0.low = true; $0.lowAt = 20 }
        let first = r.read(21, ac: false), second = r.read(20, ac: false), third = r.read(19, ac: false), wobble = r.read(22, ac: false), down = r.read(19, ac: false)
        #expect(first.isEmpty && second == [.low] && third.isEmpty && wobble.isEmpty && down.isEmpty)
        let up = r.read(26, ac: false), again = r.read(20, ac: false)
        #expect(up.isEmpty && again == [.low])
    }
    @Test func unpluggingIsSaidOnTheChangeOnly() {
        var r = Run { $0.unplugged = true }
        let start = r.read(80, ac: false), plug = r.read(80, ac: true, charging: true), pull = r.read(81, ac: false), later = r.read(80, ac: false)
        #expect(start.isEmpty && plug.isEmpty && pull == [.unplugged] && later.isEmpty)
    }
    @Test func aFallOnTheAdapterIsSaidOnce() {
        var r = Run { $0.fallingOnAdapter = true }
        let a = r.read(80, ac: true), b = r.read(76, ac: true), c = r.read(75, ac: true), d = r.read(70, ac: true)
        #expect(a.isEmpty && b.isEmpty && c == [.fallingOnAdapter] && d.isEmpty)
        // While it is charging there is nothing to say, whatever the figures did before.
        var charging = Run { $0.fallingOnAdapter = true }
        let e = charging.read(80, ac: true), f = charging.read(70, ac: true, charging: true), g = charging.read(69, ac: true)
        #expect(e.isEmpty && f.isEmpty && g.isEmpty)
    }
    @Test func aPauseHasToLastAndSleepDoesNotCount() {
        var r = Run { $0.chargingPaused = true }
        var seen = [PowerAlert]()
        for _ in 0..<40 { seen += r.read(80, ac: true) }              // 585 s
        #expect(seen.isEmpty)
        let asleep = r.read(80, ac: true, after: 3600)                // timing starts again
        #expect(asleep.isEmpty)
        for _ in 0..<41 { seen += r.read(80, ac: true) }
        #expect(seen == [.chargingPaused])
    }
    @Test func aFullBatteryIsNotAPause() {
        var r = Run { $0.chargingPaused = true }
        var seen = [PowerAlert]()
        for _ in 0..<60 { seen += r.read(100, ac: true, full: true) }
        for _ in 0..<60 { seen += r.read(96, ac: true) }
        #expect(seen.isEmpty)
    }
    @Test func noReadingSaysNothingAboutTheLevel() {
        var r = Run { $0.low = true; $0.unplugged = true }
        let a = r.read(nil, ac: true), b = r.read(nil, ac: false)
        #expect(a.isEmpty && b == [.unplugged])
    }
}

@Suite struct ReadyForTravel {
    @Test func noPercentageOrTimeIsPromised() {
        for steps in [TravelGuide.steps(percent: 42, onAC: true, lowPowerModeOn: false), TravelGuide.steps(percent: nil, onAC: false, lowPowerModeOn: true),
                      TravelGuide.steps(percent: 100, onAC: true, lowPowerModeOn: false)] {
            let text = steps.joined(separator: " ")
            #expect(!text.contains("hours") && !text.contains("will last"))
        }
        #expect(TravelGuide.steps(percent: 42, onAC: false, lowPowerModeOn: true)[0] == "The battery is at 42 %. Plug in before you leave.")
        #expect(!TravelGuide.steps(percent: 42, onAC: false, lowPowerModeOn: true).joined().contains("Low Power Mode"))
    }
}
