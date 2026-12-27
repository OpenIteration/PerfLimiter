// How often the app reads, depending on who is looking.
import Testing
import Foundation
@testable import PerfLimiter

@Suite struct ReadingCadence {
    private func every(_ change: (inout Activity) -> Void) -> TimeInterval {
        var a = Activity(); change(&a); return Cadence.interval(a)
    }
    @Test func threeTiers() {
        #expect(every { _ in } == 30)
        #expect(every { $0.menuBarReading = true } == 5)
        #expect(every { $0.holding = true } == 5)
        for set in [\Activity.readingsShown, \.appsWindowShown, \.appsBusy, \.managing, \.measuring, \.comparing] {
            #expect(every { $0[keyPath: set] = true; $0.menuBarReading = true } == 1)
        }
    }
    @Test func onBatteryOnlyWhenChosen() {
        #expect(every { $0.savingOnBattery = true } == 60)
        #expect(every { $0.savingOnBattery = true; $0.menuBarReading = true } == 10)
        #expect(every { $0.savingOnBattery = true; $0.readingsShown = true } == 2)
    }
    @Test func theFirstReadingIsNotPutOff() {
        #expect(Cadence.change(from: 1, to: Activity(), hasRead: false) == nil)
        #expect(Cadence.change(from: 1, to: Activity(), hasRead: true) == 30)
        #expect(Cadence.change(from: 30, to: Activity(), hasRead: true) == nil)
    }
    @Test func aLateReadingStandsForTheWholeWait() {
        #expect(Cadence.points(0.9) == 1)
        #expect(Cadence.points(30.2) == 30)
        #expect(Cadence.points(3600) == 60)
    }
}
