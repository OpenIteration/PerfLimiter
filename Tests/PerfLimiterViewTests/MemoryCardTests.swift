// The sums behind the memory breakdown.
import Testing
@testable import PerfLimiter

@Suite struct MemorySums {
    @Test func thePartsAddUpToTheWholeAndAvailableIsWhatIsNotHeld() {
        let gib: UInt64 = 1_073_741_824, page: UInt64 = 16_384, perGiB = gib / page
        let m = MemoryBreakdown(internalPages: 20 * perGiB, purgeablePages: 2 * perGiB, wiredPages: 4 * perGiB, compressorPages: 3 * perGiB,
                                externalPages: 8 * perGiB, pageSize: page, totalBytes: 48 * gib)
        #expect(m.app == 18 && m.wired == 4 && m.compressed == 3 && m.cached == 10)
        #expect(m.used == 25 && m.available == 23)
        #expect(m.used + m.available == 48)
    }
    @Test func theLargestAppsComeFirstAndUnreadOnesAreLeftOut() {
        let top = MemoryBreakdown.top([("a", 5), ("b", nil), ("c", 50), ("d", 20), ("e", 1)])
        #expect(top.map(\.name) == ["c", "d", "a"])
        #expect(MemoryBreakdown.top([("b", nil)]).isEmpty)
    }
}
