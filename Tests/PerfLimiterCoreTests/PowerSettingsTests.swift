import Testing
@testable import PerfLimiterCore

/// The shape `pmset -g custom` prints on a portable Mac.
private let portable = """
Battery Power:
 Sleep On Power Button 1
 powermode            1
 standby              0
 hibernatefile        /var/vm/sleepimage
 displaysleep         5
 womp                 0
 sleep                1
 lessbright           1
AC Power:
 Sleep On Power Button 1
 powermode            0
 displaysleep         0
 womp                 1
 sleep                0
"""

@Suite struct EverydayPowerSettings {
    @Test func bothSourcesAreRead() {
        let s = PowerSettings(custom: portable)
        #expect(s.battery?.displaySleep == 5 && s.battery?.systemSleep == 1 && s.battery?.networkWake == false && s.battery?.dimsOnBattery == true && s.battery?.energyMode == 1)
        #expect(s.adapter?.displaySleep == 0 && s.adapter?.networkWake == true && s.adapter?.dimsOnBattery == nil && s.adapter?.energyMode == 0)
    }
    @Test func rowsNameTheSourceAndLeaveOutWhatIsNotListed() {
        let rows = PowerSettings(custom: portable).rows
        #expect(rows.first == .init(name: "Display sleeps", value: "Adapter: Never · Battery: After 5 min"))
        #expect(rows.contains(.init(name: "Dim the display on battery", value: "Battery: On")))
        #expect(rows.contains(.init(name: "Energy mode", value: "Adapter: Automatic · Battery: Low Power")))
    }
    @Test func aDesktopHasOneSourceAndRubbishHasNone() {
        let desktop = PowerSettings(custom: "AC Power:\n sleep                10\n")
        #expect(desktop.battery == nil && desktop.rows == [.init(name: "Mac sleeps", value: "Adapter: After 10 min")])
        #expect(PowerSettings(custom: "pmset: command not found").rows.isEmpty)
    }
}
