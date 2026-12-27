// One reading leads to one part, and the recorded past says only what it holds.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct MachineReadingTests {
    let t = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func everyReadingOfThePanelHasAPart() {
        let all = PanelMetric.allCases.map(PanelReading.meter) + PanelSensor.allCases.map(PanelReading.small)
        #expect(all.map { MachineReading($0).part } == [.cpu, .gpu, .neural, .memory, .sensor, .power, .power, .memory, .fan(0), .battery])
        #expect(Set(MachineReading.allCases.map(\.title)).count == MachineReading.allCases.count)
    }
    @Test func whatWasNotReadSaysSoAndIsNeverAZero() {
        let m = ReplayMoment(instant: t, readings: [.cpuUsage: ReplayReading(value: 41, low: 12, high: 88, span: 60), .cpuPower: ReplayReading(value: 9.5, estimated: true)], nearest: [.temperature: -200])
        let cpu = MachinePast.lines(.cpu, at: m)
        #expect(cpu.map(\.value) == ["41 %", "≈ 9.5 W", "No limit recorded"] && cpu.map(\.read) == [true, true, false] && cpu[0].note == "minute, 12 to 88" && cpu[1].note == "estimated")
        #expect(MachinePast.lines(.sensor, at: m) == [.init(name: "Average in the chip", value: "Not read then", note: "nearest reading 3 min 20 s before", read: false)])
        #expect(MachinePast.lines(.battery, at: m)[0].value == MachinePast.nothing && MachinePast.lines(.neural, at: m) == MachinePast.none)
        for p in [MachinePart.cpu, .gpu, .neural, .media, .memory, .sensor, .fan(0), .battery, .display, .power] {
            #expect(MachinePast.lines(p, at: ReplayMoment(instant: t)).allSatisfy { !$0.read && !$0.value.contains("0") } && MachinePast.unheld(p).hasPrefix("The history keeps"))
        }
    }
    /// Asleep, nothing was read. That is no statement about a limit.
    @Test func aGapDeniesNoLimit() {
        #expect(MachinePast.lines(.gpu, at: ReplayMoment(instant: t, nearest: [.gpuUsage: 90])).allSatisfy { $0.value != "No limit recorded" })
        #expect(MachinePast.lines(.gpu, at: ReplayMoment(instant: t, readings: [.gpuAsked: ReplayReading(value: 40)]))[2].value == "40 %")
    }
    @Test func oneSpeedIsNotGivenOutAsEveryFansOwn() {
        let m = ReplayMoment(instant: t, readings: [.fanSpeed: ReplayReading(value: 2600)])
        #expect(MachinePast.lines(.fan(1), at: m, fans: 2)[0].name == "Fastest of the 2 fans" && MachinePast.unheld(.fan(1), fans: 2).contains("which fan"))
        #expect(MachinePast.lines(.fan(0), at: m, fans: 1)[0].name == "Turning" && !MachinePast.unheld(.fan(0)).contains("which fan"))
    }
}
