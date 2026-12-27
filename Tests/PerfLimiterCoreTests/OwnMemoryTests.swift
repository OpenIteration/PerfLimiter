// What happens to PerfLimiter's own readings when memory is short. Pressure is not provoked.
import Testing
import Foundation
@testable import PerfLimiterCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

@Suite struct OwnMemoryUnderPressure {
    @Test func theFineReadingsGoAndTheSavedMinutesStay() throws {
        let store = HistoryStore()
        for i in 0..<300 { store.add(HistorySample(time: now.addingTimeInterval(Double(i - 300)), values: [.cpuUsage: 50])) }
        let minutes = store.exportJSON()
        #expect(store.trimRaw(keeping: 60, now: now) == 240)
        #expect(store.trimRaw(keeping: 60, now: now) == 0)
        #expect(store.exportJSON() == minutes)
        #expect(store.view(.cpuUsage, .minute, now: now).points.contains { $0.stat != nil })
    }
    @Test func ownUseIsReportedAgainstTheSettledFigure() {
        var m = OwnMemory()
        m.observe(20_000_000, secondsSinceStart: 5)                  // still starting
        #expect(m.settledBytes == nil && m.report(now: 90_000_000).hasSuffix("it uses 90 MB itself."))
        m.observe(80_000_000, secondsSinceStart: 61)
        m.observe(500_000_000, secondsSinceStart: 900)               // the first figure stays
        #expect(m.report(now: 110_000_000).hasSuffix("110 MB itself, 30 MB more than shortly after its start."))
        #expect(m.report(now: 70_000_000).hasSuffix("no more than shortly after its start."))
        #expect(m.report(now: nil).hasSuffix("could not be read."))
    }
}
