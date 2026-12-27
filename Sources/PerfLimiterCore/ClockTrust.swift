// ClockTrust.swift: whether the date can be believed before saved history is dropped for its age. A date set far ahead,
// by mistake or for a test, makes everything look old, and what is dropped does not come back with the right date.
import Foundation

public struct ClockTrust: Sendable {
    /// A larger step than this is not the clock being put right.
    static let step = 3600.0
    /// After such a step the new date counts once it has held for a day.
    static let settles = 86400.0
    /// Date minus running time, while it is believed.
    private var believed: Double?
    private var odd: (offset: Double, since: Double)?

    /// Seconds since the Mac started, sleep included. Nobody can set it.
    public static func steadyNow() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    public init(now: Date = Date(), steady: Double = steadyNow()) { believed = now.timeIntervalSince1970 - steady }

    /// The date looks wrong from the start.
    public mutating func doubt(now: Date = Date(), steady: Double = steadyNow()) {
        believed = nil
        odd = (now.timeIntervalSince1970 - steady, steady)
    }

    public mutating func trusts(_ now: Date, steady: Double = steadyNow()) -> Bool {
        let offset = now.timeIntervalSince1970 - steady
        if let b = believed, abs(offset - b) <= Self.step { believed = offset; odd = nil; return true }
        guard let o = odd, abs(offset - o.offset) <= Self.step else { odd = (offset, steady); return false }
        guard steady - o.since >= Self.settles else { return false }
        believed = offset; odd = nil
        return true
    }
}
