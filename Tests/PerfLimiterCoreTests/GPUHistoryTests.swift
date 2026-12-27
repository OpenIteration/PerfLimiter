// GPU level asked, target held and power seen, from made-up samples; and the work-rate sentence.
import Testing
import Foundation
@testable import PerfLimiterCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

@Suite struct GPUAskedBesideSeen {
    @Test func nothingIsRecordedWithoutALimit() {
        #expect(HistoryMetric.gpuLimit(level: nil, capWatts: nil).isEmpty)
        #expect(HistoryMetric.gpuLimit(level: 100, capWatts: 0).isEmpty)
        #expect(HistoryMetric.gpuLimit(level: 40, capWatts: 24) == [.gpuAsked: 40, .gpuCap: 24])
    }
    @Test func theTargetIsNotCountedAsEnergyAndAGapStaysAGap() {
        let h = HistoryStore()
        for i in 0..<30 {
            let limited = i >= 20
            var v: [HistoryMetric: Double] = [.gpuPower: limited ? 22 : 55]
            v.merge(HistoryMetric.gpuLimit(level: limited ? 40 : 100, capWatts: limited ? 24 : nil)) { a, _ in a }
            h.add(HistorySample(time: now.addingTimeInterval(Double(i - 30)), values: v))
        }
        let held = h.view(.gpuCap, .minute, now: now), seen = h.view(.gpuPower, .minute, now: now)
        #expect(held.points.filter { $0.stat != nil }.count == 10 && held.observedSeconds == 10)
        #expect(held.wattHours == nil && seen.wattHours != nil)
        #expect(h.view(.gpuAsked, .minute, now: now).mean == 40)
    }
    @Test func theWorkRateIsGivenOnlyWhenBothWereMeasured() {
        #expect(GPUThroughput.text(free: 40, capped: 22, level: 40, date: "24 Dec 2026")?.contains("did 55 % of the work") == true)
        #expect(GPUThroughput.text(free: 0, capped: 22, level: 40, date: "x") == nil)
        #expect(GPUThroughput.text(free: .nan, capped: 1, level: 40, date: "x") == nil)
    }
}
