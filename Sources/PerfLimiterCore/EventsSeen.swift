// EventsSeen.swift: which events of the helper are already in the history. Told by the events themselves and not only by
// their times: a clock that is set back would otherwise hide every new event until it has caught up.
import Foundation

public struct EventsSeen: Sendable {
    /// Events from before the app started belong to an earlier run.
    private var since: Date
    private var known: [CoreEvent] = []
    /// More than the helper and the app list together.
    static let most = 400
    public init(since: Date = Date()) { self.since = since }

    /// What `listed` has that was not there before, oldest first.
    public mutating func fresh(in listed: [CoreEvent], now: Date) -> [CoreEvent] {
        // The clock went back. Readings come about every 15 seconds, so what happened since then is younger than a minute.
        if now < since { since = now.addingTimeInterval(-60) }
        let new = listed.filter { !known.contains($0) }
        // What is still listed counts as the newest: forgotten, it would come back as new.
        known = Array((known.filter { !listed.contains($0) } + listed).suffix(max(Self.most, listed.count)))
        return new.filter { $0.time > since }.sorted { $0.time < $1.time }
    }
}
