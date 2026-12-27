// SessionLease.swift: how long the helper may go on managing without hearing from anyone.
//
// Two ends, on two clocks that no change of the time of day moves:
//   • the minutes a client asked for count sleep too: an hour is an hour;
//   • an app that checks in must do so again within `silence` seconds of the Mac being awake. It cannot
//     check in while the Mac sleeps, so sleep does not count against it. Only the owner's own
//     sign of life moves this end: a short wake by itself never does.
import Foundation

/// One look at both clocks, in seconds.
public struct SleepClock: Equatable, Sendable {
    /// Goes on while the Mac sleeps.
    public var total: Double
    /// Stands still while the Mac sleeps.
    public var awake: Double
    public init(total: Double, awake: Double) { self.total = total; self.awake = awake }
    public static func now() -> SleepClock {
        SleepClock(total: Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9, awake: Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9)
    }
}

public struct SessionLease: Equatable, Sendable {
    public static let silence = 90.0
    private var grantEnds: Double?, silentAt: Double?
    public init() {}

    /// A new session: whatever was granted or heard before is over.
    public mutating func grant(_ seconds: Double, at t: SleepClock) { grantEnds = t.total + seconds; silentAt = nil }
    /// The owner's app is alive.
    public mutating func checkedIn(at t: SleepClock) { silentAt = t.awake + Self.silence }

    public func secondsLeft(at t: SleepClock) -> Double {
        max(0, (grantEnds ?? t.total) - t.total, (silentAt ?? t.awake) - t.awake)
    }
    public func expired(at t: SleepClock) -> Bool { secondsLeft(at: t) <= 0 }
}

/// Tells that the Mac slept since the last look, also when macOS announced no wake (it does not
/// for the short wakes in the middle of a longer sleep).
public struct SleepNotice: Sendable {
    private var asleep: Double?
    public init() {}
    private static func slept(_ t: SleepClock) -> Double { t.total - t.awake }
    public func hasSlept(at t: SleepClock) -> Bool { asleep.map { Self.slept(t) - $0 > 1 } ?? false }
    /// The same, and from now on only a later sleep counts.
    public mutating func look(at t: SleepClock) -> Bool { defer { asleep = Self.slept(t) }; return hasSlept(at: t) }
}
