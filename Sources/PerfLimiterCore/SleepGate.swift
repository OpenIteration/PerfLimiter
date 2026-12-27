// SleepGate.swift: between "going to sleep" and "awake again" the periodic check waits.
//
// After a sleep the lease looks expired and the GPU driver has forgotten its cap. Both are put
// right by the wake handler, but the 5-second timer can fire before that handler runs. Without
// this it would switch the limits off, or take the forgotten cap for somebody else's change.
public struct SleepGate: Sendable {
    /// Seconds of uptime, which stands still while the Mac sleeps. A wake that is never
    /// announced must not stop the checks for good.
    public static let longest = 120.0
    private var since: Double?
    public init() {}
    public mutating func willSleep(_ now: Double) { since = now }
    public mutating func didWake() { since = nil }
    public func holds(_ now: Double) -> Bool { since.map { now - $0 < Self.longest } ?? false }
}
