// ReplayDesk.swift — where the Replay page stands: which stretch, which instant, the two pins, what is compared.
//
// It is given two ways to read the history and nothing else. It does not know the app, its settings, the helper
// or the disk, so looking at the past cannot bring a past setting back (ReplayTests in both test targets check it).
import SwiftUI
import PerfLimiterCore

/// The only thing Replay gets from the app.
struct ReplaySource {
    /// A copy of one stretch.
    let stretch: (Date, Date) -> ReplayTimeline
    /// Every note that is still kept, in order of time.
    let notes: () -> [HistoryEvent]
    init(stretch: @escaping (Date, Date) -> ReplayTimeline, notes: @escaping () -> [HistoryEvent]) { self.stretch = stretch; self.notes = notes }
    init(_ store: HistoryStore) {
        self.init(stretch: { store.replay(from: $0, to: $1) }, notes: { store.events.sorted { $0.time < $1.time } })
    }
}

@MainActor final class ReplayDesk: ObservableObject {
    enum Pin: String { case a = "A", b = "B" }
    /// What "What changed?" looks at: from pin to pin, or so many seconds up to the cursor.
    enum Span: Hashable { case pins, last(Double) }
    static let ranges: [HistoryRange] = [.quarter, .hour, .day, .week, .month]

    private let source: ReplaySource
    @Published private(set) var range = HistoryRange.quarter
    @Published private(set) var timeline: ReplayTimeline
    /// nil: Live, the newest reading.
    @Published private(set) var cursor: Date?
    @Published private(set) var a: ReplayMoment?
    @Published private(set) var b: ReplayMoment?
    @Published private(set) var span = Span.last(300)
    @Published private(set) var change: ReplayChange?
    /// A key was pressed just now, and more may follow. The comparison waits until it rests, and what was compared last stays.
    private var stepping: Task<Void, Never>?
    /// How long that is: longer than a held key takes to repeat.
    var patience = Duration.milliseconds(250)
    /// The cursor is being dragged. The comparison waits until it rests.
    @Published private(set) var moving = false
    /// What the page shows, and what a picture of the hardware can follow: one instant and what was read then.
    @Published private(set) var moment: ReplayMoment
    /// The newest time known when the page last looked.
    private(set) var now: Date
    private var comparedAt = Date.distantPast
    /// What `change` holds is the time up to now, not a stretch of the past or from pin to pin.
    private var comparedLive = false
    /// Who is on screen and wants the readings: this page, or a picture that follows its instant.
    enum Viewer { case page, picture }
    private var viewers: Set<Viewer> = []
    var shown: Bool { !viewers.isEmpty }
    /// The lane somebody came for; marked until the page goes.
    @Published private(set) var lane: String?

    private let clock: () -> Date

    init(source: ReplaySource, clock: @escaping () -> Date = Date.init) {
        let now = clock()
        self.source = source; self.clock = clock; self.now = now
        timeline = ReplayTimeline(samples: [], minutes: [], events: [], from: now, to: now)
        moment = ReplayMoment(instant: now)
    }

    var isLive: Bool { cursor == nil }
    /// The instant looked at.
    var instant: Date { cursor ?? now }

    // MARK: coming and going

    func show(_ viewer: Viewer = .page) {
        let now = clock()
        viewers.insert(viewer)
        self.now = max(now, self.now)
        if isLive { self.now = now; load(to: now) } else { load(from: timeline.from, to: timeline.to) }
    }
    /// The page will mark this lane, now or when it opens.
    func look(at lane: String?) { self.lane = lane }
    /// Hidden, the page keeps where it was but not the readings. One page may come before the other has gone.
    func rest(_ viewer: Viewer = .page) {
        viewers.remove(viewer)
        if viewer == .page { stepping?.cancel(); stepping = nil; change = nil; lane = nil }
        if !shown { clear() }
    }
    private func clear() {
        moving = false; change = nil
        stepping?.cancel(); stepping = nil
        timeline = ReplayTimeline(samples: [], minutes: [], events: [], from: timeline.from, to: timeline.to)
    }
    /// The history was deleted or shortened: nothing of it stays here either.
    func forget() {
        let now = clock()
        cursor = nil; a = nil; b = nil; change = nil; moving = false; self.now = now
        if case .pins = span { span = Self.spans(range)[1] }
        if shown { load(to: now) } else { moment = ReplayMoment(instant: now); clear() }
    }
    /// Called when the app has a new reading while the page is on screen. In the past nothing moves.
    func follow() {
        guard shown else { return }
        let now = clock()
        guard isLive else { if now > self.now { self.now = now }; return }
        self.now = now
        if isUpToDate(now) { moment = newest() } else { load(to: now) }
    }
    private func isUpToDate(_ now: Date) -> Bool { now >= timeline.to && now.timeIntervalSince(timeline.to) < max(0.9, range.seconds / 900) }
    private func newest() -> ReplayMoment {
        var m = source.stretch(now.addingTimeInterval(-90), now).moment(at: now)
        // What was not read in these 90 seconds may have been earlier in the stretch on screen.
        let gone = HistoryMetric.allCases.filter { timeline.has($0) && m.readings[$0] == nil && m.nearest[$0] == nil }
        guard !gone.isEmpty else { return m }
        let whole = timeline.moment(at: now)
        for metric in gone { m.nearest[metric] = whole.nearest[metric] ?? whole.readings[metric]?.away }
        return m
    }
    /// A picture of the past does not follow the readings, so the time is looked at when a hand moves.
    private func lookAtClock() { now = max(now, clock()) }

    // MARK: the stretch

    func choose(_ r: HistoryRange) {
        guard r != range, Self.ranges.contains(r) else { return }
        range = r
        if case .last(let s) = span, !Self.spans(r).contains(.last(s)) { span = Self.spans(r)[1] }
        if let c = cursor { load(around: c) } else { load(to: now) }
    }
    /// The stretches "What changed?" offers for a range; the second is the usual one.
    static func spans(_ r: HistoryRange) -> [Span] {
        switch r {
        case .minute, .quarter: return [.last(60), .last(300)]
        case .hour: return [.last(300), .last(900), .last(1800)]
        case .day: return [.last(900), .last(3600), .last(10800), .last(43200)]
        case .week: return [.last(3600), .last(86400), .last(3 * 86400)]
        case .month: return [.last(86400), .last(604_800)]
        }
    }
    private func load(from: Date, to: Date) {
        timeline = source.stretch(from, to)
        moment = isLive ? timeline.moment(at: now) : timeline.moment(at: instant)
        compare()
    }
    private func load(to end: Date) { load(from: end.addingTimeInterval(-range.seconds), to: end) }
    /// The instant in the middle, or as far right as there are readings.
    private func load(around t: Date) { load(to: min(now, t.addingTimeInterval(range.seconds / 2))) }

    // MARK: the cursor

    func move(to t: Date) {
        lookAtClock()
        cursor = min(t, now)
        if timeline.holds(instant) { moment = timeline.moment(at: instant); compare() } else { load(around: instant) }
    }
    func drag(to fraction: Double) {
        moving = true
        cursor = timeline.instant(at: fraction)
        moment = timeline.moment(at: instant)
    }
    func letGo() {
        guard moving else { return }
        moving = false
        lookAtClock()
        if atNow { backToLive() } else { compare() }
    }
    /// The cursor was put on the right edge of a stretch that ends now. A note there is still a note.
    private var atNow: Bool {
        guard let c = cursor, now.timeIntervalSince(timeline.to) <= max(range.step, 30), timeline.to.timeIntervalSince(c) <= range.step / 2 else { return false }
        return !timeline.events.contains { abs($0.time.timeIntervalSince(c)) < 0.5 }
    }
    /// Arrow keys and VoiceOver. `big` goes ten steps. Past the edge the stretch moves along.
    func step(_ by: Int, big: Bool = false) {
        lookAtClock()
        let t = instant.addingTimeInterval(Double(by) * range.step * (big ? 10 : 1))
        if by > 0, isLive || t >= now { backToLive(); return }
        cursor = min(t, now)
        if !timeline.holds(instant) { load(around: instant); return }
        moment = timeline.moment(at: instant)
        stepping?.cancel()
        stepping = Task { [weak self, patience] in
            try? await Task.sleep(for: patience)
            if !Task.isCancelled { self?.compare() }
        }
    }
    func toEdge(start: Bool) { if start { move(to: timeline.from) } else { backToLive() } }
    func backToLive() {
        lookAtClock()
        moving = false; cursor = nil
        // What is loaded still ends now: nothing to load again.
        if !timeline.isEmpty, abs(timeline.length - range.seconds) < 1, isUpToDate(now) { moment = newest(); compare() } else { load(to: now) }
    }

    // MARK: how a time is written

    /// The day belongs to it as soon as anything in view was not today: a clock time alone would pass for today's.
    var showsDay: Bool { range.seconds >= 86400 || [timeline.from, timeline.to, instant].contains { !isToday($0) } }
    func isToday(_ d: Date) -> Bool { Calendar.current.isDate(d, inSameDayAs: now) }
    var showsSeconds: Bool { range.seconds < 86400 }
    func label(_ d: Date) -> String { ReplayTime.short(d, day: showsDay || !isToday(d), seconds: showsSeconds) }

    // MARK: notes

    var nextNote: HistoryEvent? { isLive ? nil : source.notes().next(after: instant) }
    var previousNote: HistoryEvent? { source.notes().previous(before: instant) }
    func toNote(next: Bool) { if let e = next ? nextNote : previousNote { move(to: e.time) } }
    /// The notes that belong to the instant: the ones right at it, or else the last one before it.
    var notesHere: [HistoryEvent] {
        let near = range.step / 2, here = timeline.events.filter { abs($0.time.timeIntervalSince(instant)) <= near }
        return here.isEmpty ? timeline.events.previous(before: instant).map { [$0] } ?? [] : here
    }

    // MARK: pins

    func pin(_ p: Pin) {
        if p == .a { a = moment } else { b = moment }
        if a != nil, b != nil { span = .pins }
        compare()
    }
    func unpin() {
        a = nil; b = nil
        if span == .pins { span = Self.spans(range)[1] }
        compare()
    }
    func jump(to p: Pin) { if let m = p == .a ? a : b { move(to: m.instant) } }

    // MARK: What changed?

    func compare(_ s: Span) { span = s; compare() }
    private func compare() {
        stepping?.cancel(); stepping = nil
        guard viewers.contains(.page), !moving else { return }
        let from: Date, to: Date
        switch span {
        case .pins:
            guard let a, let b else { change = nil; return }
            from = min(a.instant, b.instant); to = max(a.instant, b.instant)
        case .last(let s):
            // Live, the stretch moves with every reading; working it out every ten seconds is enough, and for days less often.
            if isLive, comparedLive, change != nil, now.timeIntervalSince(comparedAt) < max(10, s / 900), now >= comparedAt, change?.length == s { return }
            to = instant; from = to.addingTimeInterval(-s)
        }
        comparedAt = now; comparedLive = isLive && span != .pins
        let length = to.timeIntervalSince(from), first = from.addingTimeInterval(-length - 60), last = min(now, to.addingTimeInterval(60))
        let loaded = !timeline.isEmpty && timeline.from <= first && timeline.to >= last
        change = ReplayChange(loaded ? timeline : source.stretch(first, last), from: from, to: to)
    }
}
