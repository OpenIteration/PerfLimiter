// The Replay page: the cursor, the pins, Back to Live, what it may reach, and what it looks like. Made-up readings.
import Testing
import SwiftUI
import AppKit
import PerfLimiterShared
@testable import PerfLimiter
@testable import PerfLimiterCore

/// A made-up afternoon: light work, a sleep, then a GPU load that is limited half way through.
enum ReplayExample {
    static let end = Date(timeIntervalSince1970: 1_800_014_400)
    static func values(_ ago: Double) -> [HistoryMetric: Double] {
        let s = -ago, wave = sin(s / 23), slow = sin(s / 310), busy = ago < 560, limited = ago < 300
        let gpu = busy ? (limited ? 38 + 3 * wave : 82 + 6 * wave) : 6 + 4 * wave, cpu = 16 + 9 * slow + 5 * wave
        var v: [HistoryMetric: Double] = [.cpuUsage: cpu, .gpuUsage: busy ? 96 + 2 * wave : 8 + 5 * wave, .gpuPower: gpu * 0.7, .cpuPower: cpu * 0.5,
                                          .systemPower: gpu * 0.7 + cpu * 0.5 + 14, .temperature: busy ? 71 + 3 * slow : 47 + 3 * slow, .memoryUsed: 21 + (busy ? 9 : 0) + slow, .memoryPressure: (300..<420).contains(ago) ? 2 : 1,
                                          .fanSpeed: busy ? 2600 + 250 * slow : 0, .batteryCharge: min(64 + ago / 900, 91)]
        if limited { v[.gpuAsked] = 40; v[.gpuCap] = 27; v[.appBudgets] = 1 }
        if ago < 180 { v[.cpuAsked] = 70 }
        return v
    }
    static func store() -> HistoryStore {
        let store = HistoryStore()
        var ago = 26.0 * 3600
        while ago >= 0 {
            // Asleep in the night, and for two minutes not long ago.
            let asleep = (9.0 * 3600...17 * 3600).contains(ago) || (640.0...760).contains(ago), step = ago > 1000 ? 30.0 : 1
            if !asleep { store.add(HistorySample(time: end.addingTimeInterval(-ago), values: values(ago), every: step, estimated: ago > 600 ? [.cpuPower] : [])) }
            ago -= step
        }
        for (ago, kind, text) in [(20 * 3600, .charger, "Running on battery at 91 %."), (6 * 3600, .charger, "Power adapter connected at 71 %."), (5 * 3600, .reminder, "Memory pressure is high. macOS is compressing memory."),
                                  (2000, .mode, "Fans handed back to macOS."), (560, .thermal, "macOS reports thermal pressure (fair). macOS manages cooling; PerfLimiter added no limit for it."), (300, .mode, "Manual limits turned on (CPU 100 %, GPU 40 %)."),
                                  (180, .mode, "Sliders moved in PerfLimiter: CPU 70 %, GPU 40 %.")] as [(Double, HistoryEvent.Kind, String)] {
            store.log(HistoryEvent(time: end.addingTimeInterval(-ago), kind: kind, text: text))
        }
        return store
    }
    @MainActor static func desk(_ store: HistoryStore? = nil, _ time: Clock = Clock()) -> ReplayDesk {
        let d = ReplayDesk(source: ReplaySource(store ?? self.store()), clock: { time.now }); d.show(); return d
    }
    final class Clock { var now = ReplayExample.end }
}
private let end = ReplayExample.end

@MainActor @Suite struct ReplayDeskTests {
    @Test func itOpensLiveAndGoesBackWhenDragged() {
        let d = ReplayExample.desk()
        #expect(d.isLive && d.moment.instant == end && d.moment[.gpuAsked] == 40 && d.timeline.to == end)
        d.drag(to: 0.5)
        #expect(!d.isLive && d.moving && d.instant == end.addingTimeInterval(-450) && d.moment[.gpuAsked] == nil && d.moment[.gpuPower]! > 50)
        d.letGo()
        #expect(!d.moving && d.change?.to == end.addingTimeInterval(-420) && d.change?.wholeMinutes == true)      // half minutes go up
        d.backToLive()
        #expect(d.isLive && d.moment[.gpuAsked] == 40)
    }
    @Test func newReadingsMoveLiveButNeverThePast() {
        let store = ReplayExample.store(), time = ReplayExample.Clock(), d = ReplayExample.desk(store, time)
        d.move(to: end.addingTimeInterval(-60))
        let before = d.timeline.id, moment = d.moment
        for i in 1...5 { store.add(HistorySample(time: end.addingTimeInterval(Double(i)), values: [.gpuPower: 99])); time.now = end.addingTimeInterval(Double(i)); d.follow() }
        #expect(d.timeline.id == before && d.moment == moment && !d.isLive)
        d.backToLive()
        #expect(d.moment[.gpuPower] == 99 && d.timeline.to == end.addingTimeInterval(5))
        store.add(HistorySample(time: end.addingTimeInterval(6), values: [.gpuPower: 77])); time.now = end.addingTimeInterval(6); d.follow()
        #expect(d.moment[.gpuPower] == 77)
    }
    /// A picture of the past does not follow the readings: the buttons look at the clock themselves.
    @Test func aNoteNewerThanThePictureCanBeReached() {
        let store = ReplayExample.store(), time = ReplayExample.Clock(), d = ReplayExample.desk(store, time)
        d.move(to: end.addingTimeInterval(-60)); d.show(.picture); d.rest()
        let late = end.addingTimeInterval(300); time.now = end.addingTimeInterval(400)
        store.log(HistoryEvent(time: late, kind: .charger, text: "Running on battery."))
        d.toNote(next: true)
        #expect(d.instant == late && d.nextNote == nil && !d.isLive)
        d.step(1); #expect(!d.isLive && d.instant > late, "still minutes ago")
        // The right edge of the old stretch is not now either.
        let e = ReplayExample.desk(ReplayExample.store(), time); time.now = time.now.addingTimeInterval(300)
        e.drag(to: 1); e.letGo(); #expect(!e.isLive)
    }
    @Test func whatStoppedBeingReadIsStillNamedWhileLive() throws {
        let store = HistoryStore(), time = ReplayExample.Clock()
        for i in 0..<240 {
            let ago = Double(240 - i) * 30
            store.add(HistorySample(time: end.addingTimeInterval(-ago), values: ago > 3600 ? [.cpuUsage: 10, .temperature: 50] : [.cpuUsage: 10], every: 30))
        }
        let d = ReplayExample.desk(store, time); d.choose(.day)
        time.now = end.addingTimeInterval(10); d.follow()
        #expect(d.isLive && d.timeline.has(.temperature) && d.moment.readings[.temperature] == nil)
        let away = try #require(d.moment.nearest[.temperature])
        #expect(away < -3500 && away > -3700)
    }
    /// "Up to now" is worked out again at once, not up to 48 minutes later.
    @Test func backToLiveComparesUpToNowAgain() {
        for r in ReplayDesk.ranges {
            let time = ReplayExample.Clock(), d = ReplayExample.desk(nil, time)
            d.choose(r); d.follow(); d.drag(to: 0.5); d.letGo(); d.follow()
            #expect(d.change!.to < end.addingTimeInterval(-300))
            time.now = end.addingTimeInterval(5); d.follow(); d.backToLive()
            #expect(d.isLive && abs(d.change!.to.timeIntervalSince(time.now)) < 61, "\(r)")
        }
        // A pin-to-pin stretch of the same length is not "the last five minutes" either.
        let d = ReplayExample.desk()
        d.move(to: end.addingTimeInterval(-480)); d.pin(.a); d.move(to: end.addingTimeInterval(-180)); d.pin(.b); d.backToLive(); d.unpin()
        #expect(d.change!.to > end.addingTimeInterval(-61))
    }
    @Test func draggedToTheRightEdgeItIsLiveAgain() {
        let d = ReplayExample.desk()
        d.drag(to: 0.5); d.drag(to: 1); #expect(d.moving); d.letGo()
        #expect(d.isLive && !d.moving)
        d.drag(to: 0.99); d.letGo(); #expect(!d.isLive)                        // nine seconds ago is the past
        // A stretch that ends in the past has no "now" at its edge.
        d.choose(.day); d.move(to: end.addingTimeInterval(-20 * 3600)); d.choose(.quarter); d.drag(to: 1); d.letGo()
        #expect(!d.isLive)
        // A note close to the edge is still a note.
        let store = ReplayExample.store(); store.log(HistoryEvent(time: end.addingTimeInterval(-200), kind: .note, text: "x"))
        let n = ReplayExample.desk(store); n.choose(.day); n.drag(to: n.timeline.fraction(of: end.addingTimeInterval(-200))); n.letGo()
        #expect(!n.isLive)
    }
    @Test func theKeysStepAndStopAtNow() {
        let d = ReplayExample.desk()
        d.step(1); #expect(d.isLive)
        d.step(-1); #expect(d.instant == end.addingTimeInterval(-5))
        d.step(-1, big: true); #expect(d.instant == end.addingTimeInterval(-55))
        d.step(1, big: true); #expect(d.instant == end.addingTimeInterval(-5))
        d.step(1); #expect(d.isLive)
        // Past the left edge the stretch comes along.
        d.toEdge(start: true); d.step(-1)
        #expect(d.timeline.holds(d.instant) && d.instant == end.addingTimeInterval(-905))
        d.toEdge(start: false); #expect(d.isLive)
    }
    /// A held key: the cursor and its figures come at once, the comparison when the key rests.
    @Test func aHeldKeyComparesOnceItRests() async {
        let d = ReplayExample.desk(); d.patience = .milliseconds(200)
        let before = d.change
        for i in 1...8 { d.step(-1); #expect(d.instant == end.addingTimeInterval(Double(-5 * i)) && d.moment.instant == d.instant) }
        #expect(d.change == before, "every press compared")
        for _ in 0..<40 where d.change == before { try? await Task.sleep(for: .milliseconds(100)) }
        #expect(d.change != before && d.change!.to <= d.instant.addingTimeInterval(60))
        let rested = d.change
        d.step(-1); d.backToLive()                                             // what was put off must not come afterwards
        #expect(d.isLive && d.change != rested)
        let live = d.change; try? await Task.sleep(for: .milliseconds(400))
        #expect(d.change == live)
    }
    @Test func theNotesAreReachedInTurnAlsoOutsideTheTimeShown() {
        let d = ReplayExample.desk()
        #expect(d.nextNote == nil)
        d.toNote(next: false); #expect(d.instant == end.addingTimeInterval(-180) && d.notesHere.count == 1 && d.notesHere[0].text.hasPrefix("Sliders"))
        d.toNote(next: false); d.toNote(next: false); d.toNote(next: false)
        #expect(d.instant == end.addingTimeInterval(-2000) && d.timeline.holds(d.instant))
        d.toNote(next: true); #expect(d.instant == end.addingTimeInterval(-560) && d.timeline.holds(d.instant))
        for _ in 0..<9 { d.toNote(next: false) }
        #expect(d.previousNote == nil && d.instant == end.addingTimeInterval(-20 * 3600))
    }
    @Test func anotherTimeKeepsTheMomentInView() {
        let d = ReplayExample.desk()
        d.choose(.day); d.move(to: end.addingTimeInterval(-5 * 3600))
        for r in ReplayDesk.ranges { d.choose(r); #expect(d.range == r && d.instant == end.addingTimeInterval(-5 * 3600) && d.timeline.holds(d.instant) && abs(d.timeline.length - r.seconds) < 1) }
        d.choose(.quarter)
        #expect(d.moment.readings[.gpuPower]?.span == 60)                     // only minutes are kept that far back
        d.choose(.minute); #expect(d.range == .quarter)                       // not offered here
    }
    @Test func twoPinsAreHeldSideBySideAndChooseTheStretch() {
        let d = ReplayExample.desk()
        d.move(to: end.addingTimeInterval(-500)); d.pin(.a)
        #expect(d.span == .last(300))
        d.move(to: end.addingTimeInterval(-100)); d.pin(.b)
        #expect(d.span == .pins && d.change?.from == end.addingTimeInterval(-480) && d.change?.to == end.addingTimeInterval(-120))
        #expect(d.b!.difference(.gpuAsked, from: d.a!) == .missing && d.b!.difference(.gpuPower, from: d.a!) != .missing)
        let a = d.a
        d.backToLive(); d.choose(.day)
        #expect(d.a == a && d.span == .pins)
        d.jump(to: .a); #expect(d.instant == a?.instant)
        d.unpin(); #expect(d.a == nil && d.b == nil && d.span != .pins && d.change != nil)
        // B before A is the same stretch.
        d.choose(.quarter); d.move(to: end.addingTimeInterval(-100)); d.pin(.a); d.move(to: end.addingTimeInterval(-500)); d.pin(.b)
        #expect(d.change?.from == end.addingTimeInterval(-480))
        d.pin(.a); #expect(d.change == nil)                                   // the same moment twice is no stretch
    }
    @Test func hiddenItHoldsNoReadingsAndComesBackWhereItWas() {
        let time = ReplayExample.Clock(), d = ReplayExample.desk(nil, time)
        d.move(to: end.addingTimeInterval(-400)); d.rest()
        #expect(d.timeline.isEmpty && d.change == nil && !d.shown)
        time.now = end.addingTimeInterval(9); d.follow(); #expect(d.timeline.isEmpty)
        d.show()
        #expect(d.instant == end.addingTimeInterval(-400) && !d.timeline.isEmpty && d.change != nil)
    }
    @Test func deletedHistoryLeavesNothingHere() {
        let store = ReplayExample.store(), d = ReplayExample.desk(store)
        d.move(to: end.addingTimeInterval(-400)); d.pin(.a); d.move(to: end.addingTimeInterval(-40)); d.pin(.b)
        store.purge(); d.forget()
        #expect(d.isLive && d.a == nil && d.b == nil && d.timeline.isEmpty && d.moment.readings.isEmpty && d.change?.lines.isEmpty != false)
        d.rest(); d.forget(); #expect(d.moment.readings.isEmpty)
    }
}

@MainActor @Suite struct ReplayCannotAct {
    /// Read-only by construction: none of its files names a way to a setting, the helper, the disk or the network.
    @Test func itsSourceNamesNoWayToAct() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var files = 0
        for folder in ["Sources/PerfLimiter", "Sources/PerfLimiterCore"] {
            for name in try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path) where name.hasPrefix("Replay") {
                files += 1
                let text = try String(contentsOf: root.appendingPathComponent(folder + "/" + name), encoding: .utf8)
                for word in ["AppModel", "EnvironmentObject", "Shared.", "HelperClient", "LimitConfig", "PerfLimiterShared", "Coordinator", "Adapter", "Process(", "URLSession", "NWConnection", "UserDefaults", "AppStorage",
                             "FileManager", ".write(to", "logEvent", ".log(", ".add(", ".purge(", ".prune(", "Timer", "NotificationCenter", "openSettings", "setCPU", "setGPU"] { #expect(!text.contains(word), "\(name): \(word)") }
            }
        }
        #expect(files == 7)
    }
    /// Everything a person can do on the page, and the history it read is the same as before.
    @Test func usingItLeavesTheHistoryAsItWas() {
        let store = ReplayExample.store(), figures = store.exportJSON(), notes = store.events, d = ReplayExample.desk(store)
        Self.useEverything(d)
        #expect(store.exportJSON() == figures && store.events == notes)
    }
    static func useEverything(_ d: ReplayDesk) {
        for r in ReplayDesk.ranges {
            d.choose(r)
            for f in [0.1, 0.4, 0.9] { d.drag(to: f); d.letGo(); d.pin(f < 0.5 ? .a : .b) }
            d.toNote(next: false); d.toNote(next: true); d.step(-1); d.step(1, big: true); d.toEdge(start: true); d.jump(to: .b)
            for s in ReplayDesk.spans(r) { d.compare(s) }
            d.unpin(); d.backToLive()
        }
    }
}

@Suite struct ReplayMarks {
    @Test func closeNotesBecomeOneSign() {
        let notes = [0.0, 5, 6, 90].map { HistoryEvent(time: end.addingTimeInterval($0), kind: .note, text: "\($0)") }
        let t = ReplayTimeline(samples: [], minutes: [], events: notes, from: end, to: end.addingTimeInterval(100))
        #expect(ReplayNoteMarks.marks(t, width: 100, apart: 4).map(\.kinds.count) == [1, 2, 1])
        #expect(ReplayNoteMarks.marks(t, width: 100, apart: 200).map(\.kinds.count) == [4])
    }
    /// Budgets or a power target alone are a limit in force too.
    @Test(arguments: [HistoryMetric.appBudgets, .gpuCap, .gpuAsked, .cpuAsked]) func everyLimitIsOnTheLimitsLane(_ m: HistoryMetric) throws {
        let t = ReplayTimeline(samples: [HistorySample(time: end, values: [.cpuUsage: 5, m: 2])], minutes: [], events: [], from: end.addingTimeInterval(-60), to: end)
        let lane = try #require(ReplayLane.all.last), other = ReplayTimeline(samples: [HistorySample(time: end, values: [.cpuUsage: 5])], minutes: [], events: [], from: end.addingTimeInterval(-60), to: end)
        #expect(lane.title == "Limits" && lane.recorded(in: t) && !lane.recorded(in: other))
        #expect(lane.shownBars(in: t).map(\.metric) == lane.bars.map(\.metric).filter { $0 == m } && lane.hasLines(in: t) == (m == .cpuAsked || m == .gpuAsked))
        // Whatever is recorded is on some lane.
        #expect(Set(ReplayLane.all.flatMap { $0.traces + $0.bars }.map(\.metric)) == Set(HistoryMetric.allCases))
        #expect(ReplayBar.part(1, of: 4, level: false) > 0.35 && ReplayBar.part(4, of: 4, level: false) == 1 && ReplayBar.part(1, of: 4, level: true) < ReplayBar.part(2, of: 4, level: true))
    }
    /// Two pins a day and a second apart must not look one second apart.
    @MainActor @Test func aTimeOnAnotherDaySaysItsDay() {
        let d = ReplayExample.desk()
        #expect(!d.showsDay && d.label(end) == ReplayTime.clock(end) && d.label(end.addingTimeInterval(-86401)).hasPrefix(ReplayTime.day(end.addingTimeInterval(-86401))))
        d.move(to: end.addingTimeInterval(-86400))
        #expect(d.showsDay && d.showsSeconds && d.label(end).contains(ReplayTime.day(end)))
        d.backToLive(); d.choose(.month); #expect(d.showsDay && !d.showsSeconds)
    }
    @Test func theScalesAreRound() {
        #expect([0.3, 1, 7, 62, 101, 2600].map(ReplayScale.top) == [0.5, 1, 10, 100, 200, 5000] && ReplayScale.top(0) == 1 && ReplayScale.top(.nan) == 1)
        #expect(ReplayLane.all.map(\.title) == ["CPU", "GPU", "Power", "Temperature", "Memory", "Fans", "Battery", "Limits"])
    }
    @MainActor @Test func theTableHoldsWhatTheLanesShowAndTheCopyLeavesNotesOut() {
        let d = ReplayExample.desk(), rows = d.timeline.rows(every: 5)
        #expect(rows.contains { $0.isGap } && rows.contains { ReplayTable.line($0).contains("Note: Manual limits turned on") } && rows.contains { ReplayTable.line($0).contains("≈") })
        let text = ReplayTable.text(rows)
        let lines = text.components(separatedBy: "\n").map { $0.components(separatedBy: "\t") }
        #expect(lines.allSatisfy { $0.count == lines[0].count } && lines[0].last == "estimated" && lines[1].last == "CPU power" && lines.last?.last == "")
        #expect(text.split(separator: "\n").count == rows.count + 1 && !text.contains("Manual limits") && text.contains("Fan speed (fastest fan) (rpm)"))
    }
}

@MainActor @Suite struct ReplaySpoken {
    private func element(_ host: NSView, _ label: String) -> NSObject? {
        func find(_ x: Any, _ depth: Int) -> NSObject? {
            guard depth < 30, let e = x as? NSObject else { return nil }
            func text(_ name: String) -> String { let s = NSSelectorFromString(name); return e.responds(to: s) ? (e.perform(s)?.takeUnretainedValue()).map { "\($0)" } ?? "" : "" }
            if text("accessibilityLabel").hasPrefix(label) { return e }
            let c = NSSelectorFromString("accessibilityChildren")
            guard e.responds(to: c), let list = e.perform(c)?.takeUnretainedValue() as? [Any] else { return nil }
            for x in list { if let hit = find(x, depth + 1) { return hit } }
            return nil
        }
        return find(host, 0)
    }
    @Test func voiceOverMovesTheCursorAndHearsThatItIsThePast() {
        for a in ["AXEnhancedUserInterface", "AXManualAccessibility"] { NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: a)) }
        let d = ReplayExample.desk()
        let host = NSHostingView(rootView: ReplayLanes(desk: d).frame(width: 640, height: 420))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        func settle() { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.3)); _ = host.accessibilityChildren() }
        settle(); settle()
        // An adjustable element says its value as a description.
        func value() -> String {
            ["accessibilityValue", "accessibilityValueDescription"].compactMap { element(host, "Time cursor")?.perform(NSSelectorFromString($0))?.takeUnretainedValue() as? String }.first { !$0.isEmpty } ?? ""
        }
        #expect(value().hasPrefix("Live. CPU use"))
        element(host, "Time cursor")?.perform(NSSelectorFromString("accessibilityPerformDecrement")); settle()
        #expect(d.instant == end.addingTimeInterval(-5) && value().hasPrefix("Replay, the past, ") && value().contains("GPU level asked for 40 %"), "\(value())")
    }
}

@MainActor @Suite struct ReplayCost {
    /// Thirty days shown and the cursor dragged across. The lanes must not be worked out again for it.
    @Test func draggingOverAMonthStaysCheap() {
        let store = HistoryStore(retentionDays: 30)
        for i in stride(from: 43_200, to: 0, by: -1) { store.add(HistorySample(time: end.addingTimeInterval(Double(-i) * 60), values: ReplayExample.values(Double(i) * 60), every: 60)) }
        let d = ReplayExample.desk(store); d.choose(.month)
        let host = NSHostingView(rootView: ReplayPage(desk: d, newest: end).frame(width: 710, height: 560))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 710, height: 560), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let clock = ContinuousClock()
        let press = clock.measure { for _ in 0..<20 { d.step(-1); host.layoutSubtreeIfNeeded() } }
        let back = clock.measure { d.backToLive() }; d.choose(.day); let choose = clock.measure { d.choose(.month) }
        print("replay, 30 days: \(press / 20) per key, back to Live \(back), choosing the range \(choose)")
        let id = d.timeline.id, took = clock.measure { for i in 0..<60 { d.drag(to: Double(i) / 60); host.layoutSubtreeIfNeeded() } }
        let released = clock.measure { d.letGo() }
        print("replay drag, debug build, 30 days: \(took / 60) per move, comparing \(released)")
        #expect(d.timeline.id == id && abs(d.timeline.length - 30 * 86400) < 1 && took < .seconds(12))
    }
}

@MainActor @Suite struct ReplayPictures {
    private func draw(_ d: ReplayDesk, _ name: String, dark: Bool, height: CGFloat = 1500, size: TextSize = .standard) {
        let page = ReplayPage(desk: d, newest: end).frame(width: 710 * min(size.scale, 1.4), height: height).padding(-16).appAccessibility(size)
        #expect(render(page, width: 710 * min(size.scale, 1.4), name: "replay-\(name)-\(dark ? "dark" : "light")", dark: dark).height > 100)
    }
    @Test(arguments: [true, false]) func itIsDrawn(dark: Bool) {
        let live = ReplayExample.desk(); draw(live, "live", dark: dark)
        let past = ReplayExample.desk(); past.move(to: end.addingTimeInterval(-420)); draw(past, "past", dark: dark)
        let pins = ReplayExample.desk(); pins.move(to: end.addingTimeInterval(-450)); pins.pin(.a); pins.move(to: end.addingTimeInterval(-150)); pins.pin(.b); draw(pins, "pins", dark: dark, height: 1900)
        let gap = ReplayExample.desk(); gap.move(to: end.addingTimeInterval(-700)); draw(gap, "gap", dark: dark, height: 560)
        let day = ReplayExample.desk(); day.choose(.day); day.move(to: end.addingTimeInterval(-5 * 3600)); draw(day, "day", dark: dark)
        draw(ReplayExample.desk(HistoryStore()), "empty", dark: dark, height: 700)
        let apart = ReplayExample.desk(); apart.move(to: end.addingTimeInterval(-86400)); apart.pin(.a); apart.move(to: end.addingTimeInterval(-1)); apart.pin(.b); draw(apart, "days-apart", dark: dark, height: 1900)
        let budgets = HistoryStore(); for i in 0..<900 { budgets.add(HistorySample(time: end.addingTimeInterval(Double(i) - 899), values: [.cpuUsage: 20, .gpuCap: 27, .appBudgets: i < 400 ? 1 : 2])) }
        draw(ReplayExample.desk(budgets), "budgets", dark: dark, height: 1100)
        let month = ReplayExample.desk(); month.choose(.month); month.move(to: end.addingTimeInterval(-86400)); draw(month, "month", dark: dark, height: 1500)
        let table = ReplayExample.desk(); table.choose(.hour)
        #expect(render(VStack(alignment: .leading) { ReplayTable(desk: table) }, width: 660, name: "replay-table-\(dark ? "dark" : "light")", dark: dark).height > 200)
        _ = render(ReplayLink {}, width: 600, name: "replay-link-\(dark ? "dark" : "light")", dark: dark)
    }
    @Test func atTheLargestTextItStillFits() {
        let d = ReplayExample.desk(); d.move(to: end.addingTimeInterval(-450)); d.pin(.a); d.move(to: end.addingTimeInterval(-150)); d.pin(.b)
        draw(d, "largest", dark: true, height: 3600, size: .largest)
        draw(d, "larger", dark: false, height: 2200, size: .larger)
    }
}

private final class SilentHelper: HelperClient {
    var asked: [String] = []
    override func status(_ done: @escaping (HelperStatus?) -> Void) { done(nil) }
    override func heartbeat(_ done: @escaping (Bool) -> Void) { done(false) }
    override func telemetry(_ done: @escaping (TelemetrySample?) -> Void) { done(nil) }
    override func beginSession(minutes: Int, _ done: @escaping (UInt64) -> Void) { asked.append("begin"); done(0) }
    override func apply(_ c: LimitConfig, _ done: @escaping (HelperStatus?) -> Void) { asked.append("apply"); done(nil) }
    override func applyAndWait(_ c: LimitConfig) { asked.append("applyAndWait") }
    override func releaseAll(_ done: @escaping (HelperStatus?) -> Void) { asked.append("releaseAll"); done(nil) }
    override func retryRestore(_ done: @escaping (HelperStatus?) -> Void) { asked.append("retry"); done(nil) }
    override func giveUpRestore(_ key: FieldKey, _ done: @escaping (HelperStatus?) -> Void) { asked.append("giveUp"); done(nil) }
    override func controlAction(_ key: FieldKey, _ action: String, _ done: @escaping (HelperStatus?) -> Void) { asked.append("control"); done(nil) }
    override func beginAppRules(automatic: Bool, _ done: @escaping (UInt64, String) -> Void) { asked.append("beginApps"); done(0, "") }
    override func setAppRules(_ r: AppRulesRequest, _ done: @escaping (AppRulesStatus?) -> Void) { asked.append("apps"); done(nil) }
}

/// The real app model over a helper that only writes down what it is asked. Part of `WholeApp`, whose tests take turns
/// because they share one home folder; without such a folder they are skipped.
extension WholeApp {
    @Test func replayingAPastWithLimitsSetsNone() async {
        let helper = SilentHelper(), m = AppModel(helper: helper)
        m.stopMonitoring()
        // Recorded with limits on; now they are off.
        let now = Date()
        for i in 0..<900 { m.history.add(HistorySample(time: now.addingTimeInterval(Double(i) - 900), values: [.gpuPower: 20, .gpuAsked: 10, .cpuAsked: 10, .gpuCap: 6, .fanSpeed: 6000])) }
        m.logEvent(.mode, "Manual limits turned on (CPU 10 %, GPU 10 %).", at: now.addingTimeInterval(-600))
        let config = m.config, kept = UserDefaults.standard.dictionaryRepresentation() as NSDictionary
        try? await Task.sleep(nanoseconds: 300_000_000)
        helper.asked = []
        m.replay.show()
        m.replay.move(to: now.addingTimeInterval(-300))
        #expect(m.replay.moment[.gpuAsked] == 10)
        ReplayCannotAct.useEverything(m.replay)
        try? await Task.sleep(nanoseconds: 2_000_000_000)              // longer than any delayed apply
        #expect(helper.asked.isEmpty, "\(helper.asked)")
        #expect(m.config == config && !m.config.enabled && kept.isEqual(to: UserDefaults.standard.dictionaryRepresentation()))
    }
    @Test func deletingTheHistoryEmptiesReplay() {
        let m = AppModel(helper: SilentHelper())
        m.stopMonitoring()
        m.history.add(HistorySample(time: Date(), values: [.gpuPower: 20]))
        // Deleted on the History page, while Replay is not on screen.
        for delete in [{ m.purgeHistory() }, { m.setHistoryRetention(m.historyRetentionDays) }] {
            m.replay.show(); m.replay.step(-1); m.replay.pin(.a); m.replay.rest()
            #expect(m.replay.a != nil)
            m.frozenHistory = m.history.view(.gpuPower, .hour, now: Date())
            delete()
            #expect(m.frozenHistory == nil, "the frozen chart kept what was deleted")
            #expect(m.replay.timeline.isEmpty && m.replay.a == nil && m.replay.isLive && m.replay.moment.readings.isEmpty)
        }
    }
}
