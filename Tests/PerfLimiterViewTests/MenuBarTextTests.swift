// The menu bar's order and its two-line style.
import Testing
import AppKit
@testable import PerfLimiter

@Suite struct MenuBarLines {
    @Test func theOrderAndTheStackFollowTheChoice() {
        #expect(MenuBarText.lines(stacked: false, gpuFirst: false, cpu: "45", gpu: "12") == ("45·12", nil))
        #expect(MenuBarText.lines(stacked: false, gpuFirst: true, cpu: "45", gpu: "12") == ("12·45", nil))
        #expect(MenuBarText.lines(stacked: true, gpuFirst: false, cpu: "45", gpu: "12") == ("45", "12"))
        #expect(MenuBarText.lines(stacked: true, gpuFirst: true, cpu: "45", gpu: "12") == ("12", "45"))
    }
    @MainActor @Test func theStackedPictureFitsTheBarAndIsATemplate() {
        let i = MenuBarText.stackedImage(symbol: "gauge.with.dots.needle.67percent", top: "100", bottom: "7", bold: false, described: "CPU 100, GPU 7")
        #expect(i.isTemplate && i.size.height <= 22 && i.size.width < 45)
        #expect(i.accessibilityDescription == "CPU 100, GPU 7")
    }
}

@Suite struct MenuBarReadings {
    @Test func chosenReadingsInOneOrderAndUnreadOnesLeftOut() {
        let all = Set(MenuBarReading.allCases)
        #expect(MenuBarText.extras(all, batteryPercent: 81.4, temperatureC: 47.2, fanRPM: [1800, 2300], watts: 23.6) == "81% 47° 2300rpm 24W")
        #expect(MenuBarText.extras(all, batteryPercent: nil, temperatureC: 0, fanRPM: [], watts: nil) == "")
        #expect(MenuBarText.extras([.power, .battery], batteryPercent: 50, temperatureC: 40, fanRPM: [1000], watts: 10) == "50% 10W")
    }
    @Test func theSoundIsOnlyForPluggingIn() {
        #expect(ChargingSound.plays(wasOnAC: false, onAC: true))
        #expect(!ChargingSound.plays(wasOnAC: nil, onAC: true) && !ChargingSound.plays(wasOnAC: true, onAC: true) && !ChargingSound.plays(wasOnAC: true, onAC: false))
    }
}
