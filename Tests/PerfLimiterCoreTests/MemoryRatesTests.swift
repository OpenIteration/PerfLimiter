import Testing
@testable import PerfLimiterCore

@Suite struct PagingRates {
    private func counters(_ pages: UInt64, at time: Double) -> PageCounters {
        PageCounters(pageIns: pages, pageOuts: pages / 2, swapIns: 0, swapOuts: pages, pageSize: 16_384, time: time)
    }
    @Test func pagesPerSecondBecomeMegabytes() throws {
        let r = try #require(PageRates(from: counters(100, at: 10), to: counters(228, at: 12)))
        #expect(r.pageIn == 1 && r.pageOut == 0.5 && r.swapIn == 0 && r.swapOut == 1)
    }
    @Test func nothingIsInventedWithoutTwoReadings() {
        #expect(PageRates(from: counters(100, at: 10), to: counters(200, at: 10)) == nil)
        #expect(PageRates(from: counters(100, at: 10), to: counters(50, at: 12)) == nil)
    }
}
