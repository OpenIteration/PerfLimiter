// OwnMemory.swift — what PerfLimiter does when macOS says memory is short: drop what it can rebuild
// and say how much it uses itself. No app is ever closed or paused for this.
import Foundation

public struct OwnMemory: Sendable {
    /// PerfLimiter's footprint once it had settled after its start.
    public private(set) var settledBytes: UInt64?
    public init() {}
    public static let settleSeconds: TimeInterval = 60

    public mutating func observe(_ bytes: UInt64, secondsSinceStart: TimeInterval) {
        if settledBytes == nil, secondsSinceStart >= Self.settleSeconds, bytes > 0 { settledBytes = bytes }
    }

    public func report(now bytes: UInt64?) -> String {
        let head = "macOS reports memory pressure. PerfLimiter dropped readings it keeps only for itself"
        guard let bytes, bytes > 0 else { return head + "; its own memory use could not be read." }
        func mb(_ b: UInt64) -> Int { Int((Double(b) / 1_000_000).rounded()) }
        var text = head + "; it uses \(mb(bytes)) MB itself"
        if let s = settledBytes {
            text += bytes > s ? ", \(mb(bytes) - mb(s)) MB more than shortly after its start." : ", no more than shortly after its start."
        } else { text += "." }
        return text
    }
}
