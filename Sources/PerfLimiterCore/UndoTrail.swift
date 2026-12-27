// UndoTrail.swift: the last changes of PerfLimiter's own settings, with what was there before.
// It knows only what it was told: a change without a known old value is never listed.
import Foundation

public struct UndoTrail<Value: Equatable> {
    public struct Change: Identifiable {
        public let id: Int, setting: String, title: String, before: Value
        public fileprivate(set) var after: Value, at: Double
    }
    public static var most: Int { 20 }
    /// Steps of one drag or a quick run of clicks on a stepper are one change.
    public static var together: Double { 1.5 }

    public private(set) var changes: [Change] = []
    private var next = 0
    public init() {}
    public var last: Change? { changes.last }

    /// Returns the change to offer now, or nil when the setting is back where it was.
    @discardableResult
    public mutating func note(_ setting: String, title: String, from before: Value, to after: Value, at time: Double) -> Change? {
        guard before != after else { return nil }
        if let l = changes.last, l.setting == setting, l.after == before, time - l.at < Self.together, time >= l.at {
            changes[changes.count - 1].after = after; changes[changes.count - 1].at = time
            if l.before == after { changes.removeLast(); return nil }
            return changes.last
        }
        next += 1
        changes.append(Change(id: next, setting: setting, title: title, before: before, after: after, at: time))
        if changes.count > Self.most { changes.removeFirst() }
        return changes.last
    }

    /// Takes a change off the list and says what to put back; nil when something newer has changed the
    /// setting since, so that an old value never replaces a choice it knows nothing about.
    public mutating func takeBack(_ id: Int, now: (String) -> Value?) -> Change? {
        guard let i = changes.firstIndex(where: { $0.id == id }) else { return nil }
        let c = changes.remove(at: i)
        return now(c.setting) == c.after ? c : nil
    }
    public mutating func forgetAll() { changes = [] }
}
