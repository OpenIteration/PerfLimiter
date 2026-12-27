// HelperReach.swift: whether the app may say that the helper is answering.

public struct HelperReach: Equatable, Sendable {
    public var reachable: Bool
    /// Status replies in a row that did not come or could not be read.
    public var unreadable: Int
    public init(reachable: Bool = false, unreadable: Int = 0) { self.reachable = reachable; self.unreadable = unreadable }

    /// The connection broke or was closed: nothing is known until it answers again.
    public mutating func disconnected() { reachable = false }
    /// A heartbeat alone does not make a helper reachable whose status cannot be read.
    public mutating func heartbeat(_ ok: Bool) { reachable = ok && unreadable < 2 }
    /// One missing reply may be chance; two are not. A helper that never answered counts nothing.
    public mutating func statusMissing() {
        if reachable || unreadable > 0 { unreadable = min(unreadable + 1, 9) }
        if unreadable >= 2 { reachable = false }
    }
    public mutating func statusRead() { unreadable = 0; reachable = true }
}
