// The Mac's battery and a UPS kept apart, and old readings named as old. The dictionaries are made up.
import Testing
import Foundation
import IOKit.ps
@testable import PerfLimiterCore
@testable import PerfLimiterShared

private func source(_ type: String, _ extra: [String: Any]) -> [String: Any] {
    [kIOPSTypeKey: type, kIOPSCurrentCapacityKey: 40, kIOPSMaxCapacityKey: 100].merging(extra) { $1 }
}
private func parse(_ sources: [[String: Any]]) -> BatteryReading {
    var r = BatteryReading(facts: BatteryFacts(hasBattery: false, modelIdentifier: "Mac16,5"))
    BatteryReader.apply(sources: sources, to: &r)
    return r
}

@Suite struct PowerSources {
    @Test func aUPSIsNeverTheMacsBattery() {
        let r = parse([source(kIOPSUPSType, [kIOPSNameKey: "Desk UPS", kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
                                              kIOPSTimeToEmptyKey: 34, "Hardware Serial Number": "XYZ123"])])
        #expect(!r.facts.hasBattery && r.facts.chargePercent == nil)
        #expect(r.ups == [UPSReading(name: "Desk UPS", chargePercent: 40, onItsBattery: true, isCharging: false, minutesRemaining: 34)])
        #expect(!String(describing: r.ups).contains("XYZ123"))
    }
    @Test func bothAtOnceStayApart() {
        let r = parse([source(kIOPSInternalBatteryType, [kIOPSCurrentCapacityKey: 81, kIOPSPowerSourceStateKey: kIOPSACPowerValue,
                                                          kIOPSIsChargingKey: true, kIOPSTimeToFullChargeKey: 25, kIOPSBatteryHealthKey: "Good"]),
                       source(kIOPSUPSType, [kIOPSPowerSourceStateKey: kIOPSACPowerValue, kIOPSTimeToEmptyKey: 90])])
        #expect(r.facts.hasBattery && r.facts.chargePercent == 81 && r.onAC && r.isCharging && r.minutesRemaining == 25)
        #expect(r.facts.condition == .normal)
        #expect(r.ups.count == 1 && r.ups[0].name == "UPS" && !r.ups[0].onItsBattery && r.ups[0].minutesRemaining == nil)
    }
    @Test func missingAndUnknownFieldsStayUnknown() {
        let r = parse([[kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSMaxCapacityKey: 0, kIOPSTimeToEmptyKey: -1], ["Type": "Teapot"]])
        #expect(r.facts.hasBattery && r.facts.chargePercent == nil && r.minutesRemaining == nil && r.ups.isEmpty)
        #expect(r.facts.condition == .unknown)
    }
}

@Suite struct OldReadings {
    private func reading(ageSeconds: Double, simulated: Bool = false) -> (BatteryReading, Date) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var r = BatteryReading(facts: BatteryFacts(modelIdentifier: "Mac16,5"))
        r.takenAt = now.addingTimeInterval(-ageSeconds); r.simulated = simulated
        return (r, now)
    }
    @Test func aReadingGoesStaleAfterTwoMinutes() {
        let (fresh, now) = reading(ageSeconds: 119), (old, _) = reading(ageSeconds: 121), (test, _) = reading(ageSeconds: 900, simulated: true)
        #expect(!fresh.isStale(now: now) && old.isStale(now: now) && !test.isStale(now: now))
        #expect(old.age(now: now) == 121)
    }
    @Test func beforeTheFirstReadingNothingIsClaimed() {
        let r = BatteryReading.notYet
        #expect(!r.hasArrived && !r.facts.hasBattery && r.isStale(now: Date()))
    }
}
