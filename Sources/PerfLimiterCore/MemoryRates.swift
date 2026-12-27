// MemoryRates.swift: how fast memory is being paged and swapped, from two readings of the
// counters macOS keeps since it started.
import Foundation

public struct PageCounters: Equatable, Sendable {
    public var pageIns: UInt64, pageOuts: UInt64, swapIns: UInt64, swapOuts: UInt64
    public var pageSize: UInt64
    /// Monotonic seconds.
    public var time: Double
    public init(pageIns: UInt64, pageOuts: UInt64, swapIns: UInt64, swapOuts: UInt64, pageSize: UInt64, time: Double) {
        self.pageIns = pageIns; self.pageOuts = pageOuts; self.swapIns = swapIns; self.swapOuts = swapOuts
        self.pageSize = pageSize; self.time = time
    }
}

/// Megabytes (1024² bytes) per second.
public struct PageRates: Equatable, Sendable {
    public var pageIn: Double, pageOut: Double, swapIn: Double, swapOut: Double

    /// Nil when there is nothing to divide: the same moment, or a counter that went back.
    public init?(from a: PageCounters, to b: PageCounters) {
        let seconds = b.time - a.time
        guard seconds > 0.2, b.pageIns >= a.pageIns, b.pageOuts >= a.pageOuts, b.swapIns >= a.swapIns, b.swapOuts >= a.swapOuts else { return nil }
        func rate(_ n: UInt64) -> Double { Double(n) * Double(b.pageSize) / 1_048_576 / seconds }
        pageIn = rate(b.pageIns - a.pageIns); pageOut = rate(b.pageOuts - a.pageOuts)
        swapIn = rate(b.swapIns - a.swapIns); swapOut = rate(b.swapOuts - a.swapOuts)
    }
}
