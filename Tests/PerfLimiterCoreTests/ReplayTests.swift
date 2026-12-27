// Replay: one instant, gaps, sources, notes, and "What changed?". Made-up readings throughout.
import Testing
import Foundation
@testable import PerfLimiterCore

private let zero = Date(timeIntervalSince1970: 1_800_000_000)          // a whole minute
private func at(_ s: Double) -> Date { zero.addingTimeInterval(s) }
private func sample(_ s: Double, _ values: [HistoryMetric: Double], every: Double = 1, estimated: Set<HistoryMetric> = []) -> HistorySample {
    HistorySample(time: at(s), values: values, every: every, estimated: estimated)
}
private func minute(_ n: Int, _ mean: Double, seconds: Double = 60, n count: Int = 60, estimated: Bool = false) -> HistoryBucket {
    var s = Stat(mean); s.sum = mean * Double(count); s.n = count; s.min = mean - 1; s.max = mean + 1
    return HistoryBucket(t: Int(zero.timeIntervalSince1970) + n * 60, seconds: seconds, stats: [HistoryMetric.gpuPower.rawValue: s], joules: [:], estimated: estimated ? [HistoryMetric.gpuPower.rawValue] : nil)
}
private func timeline(_ samples: [HistorySample], minutes: [HistoryBucket] = [], events: [HistoryEvent] = [], _ from: Double, _ to: Double) -> ReplayTimeline {
    ReplayTimeline(samples: samples, minutes: minutes, events: events, from: at(from), to: at(to))
}
private func timeline(_ from: Double, _ to: Double) -> ReplayTimeline { timeline([], from, to) }
private func timeline(minutes: [HistoryBucket], _ from: Double, _ to: Double) -> ReplayTimeline { timeline([], minutes: minutes, from, to) }
private func timeline(minutes: [HistoryBucket] = [], events: [HistoryEvent], _ from: Double, _ to: Double) -> ReplayTimeline { timeline([], minutes: minutes, events: events, from, to) }
private func note(_ s: Double, _ text: String = "note") -> HistoryEvent { HistoryEvent(time: at(s), kind: .note, text: text) }

@Suite struct ReplayInstant {
    @Test func theNearestReadingIsGivenWithItsDistanceAndNothingInBetween() {
        let t = timeline([sample(0, [.gpuPower: 10]), sample(2, [.gpuPower: 20])], 0, 60)
        #expect(t.reading(.gpuPower, at: at(0.5))?.value == 10)
        #expect(abs((t.reading(.gpuPower, at: at(0.5))?.away ?? 0) + 0.5) < 0.001)       // half a second before the instant
        #expect(t.reading(.gpuPower, at: at(1.5))?.value == 20 && t.reading(.gpuPower, at: at(1.5))!.away > 0)
        #expect(t.reading(.gpuPower, at: at(1))?.value == 10)                            // half way: the earlier one, never 15
        #expect(t.reading(.gpuPower, at: at(2))?.away == 0)
    }
    @Test func aGapHasNoValueButSaysHowFarTheNearestReadingIs() {
        let t = timeline([sample(0, [.gpuPower: 10]), sample(1, [.gpuPower: 10]), sample(100, [.gpuPower: 90]), sample(101, [.gpuPower: 90])], 0, 200)
        #expect(t.reading(.gpuPower, at: at(1.9)) != nil)
        for s in [3.0, 50, 98, 103, 199] { #expect(t.reading(.gpuPower, at: at(s)) == nil, "\(s)") }
        let m = t.moment(at: at(40))
        #expect(m[.gpuPower] == nil && m.nearest[.gpuPower] == -39)
        #expect(t.moment(at: at(90)).nearest[.gpuPower] == 10)
        #expect(m.nearest[.cpuPower] == nil && !t.has(.cpuPower))                        // never read here at all
        #expect(ReplayWords.missing(.gpuPower, in: m) == "not read; nearest 39 s before")
        #expect(ReplayWords.missing(.cpuPower, in: m) == "not recorded in this time")
    }
    /// With nothing on screen PerfLimiter reads every 30 seconds. That is not a gap.
    @Test func slowReadingsAreNotGaps() {
        let t = timeline((0...10).map { sample(Double($0) * 30, [.cpuUsage: Double($0)], every: 30) }, 0, 300)
        #expect(t.gaps.isEmpty && t.reading(.cpuUsage, at: at(44))?.value == 1 && t.runs(.cpuUsage, across: 100).count == 1)
        let late = timeline([sample(0, [.cpuUsage: 1], every: 30), sample(120, [.cpuUsage: 2], every: 30)], 0, 120)
        #expect(late.reading(.cpuUsage, at: at(60)) == nil && late.gaps.count == 1)
    }
    @Test func oneMetricCanBeMissingWhileOthersAreRead() {
        let t = timeline([sample(0, [.cpuUsage: 5, .cpuPower: 3]), sample(1, [.cpuUsage: 6]), sample(2, [.cpuUsage: 7]), sample(3, [.cpuUsage: 8, .cpuPower: 4])], 0, 10)
        #expect(t.runs(.cpuPower, across: 1000).count == 2 && t.runs(.cpuUsage, across: 1000).count == 1)
        #expect(t.moment(at: at(1.5)).readings.keys.sorted { $0.rawValue < $1.rawValue } == [.cpuUsage])
        #expect(t.gaps == [at(3)...at(10)])                                             // nothing is said about the time after the last reading
    }
    @Test func nothingAtAllIsAnEmptyTimelineAndNoCrash() {
        let t = timeline(0, 60)
        #expect(t.isEmpty && t.gaps == [at(0)...at(60)] && t.moment(at: at(5)).readings.isEmpty && t.rows(every: 5).count == 1)
        #expect(timeline(60, 0).length == 0 && timeline(60, 0).rows(every: 5).isEmpty && timeline(60, 0).gaps.isEmpty)
        #expect(timeline([sample(0, [.cpuUsage: .nan, .gpuUsage: .infinity])], 0, 60).columns.isEmpty)
    }
}

@Suite struct ReplaySources {
    @Test func anEstimateIsNeverJoinedToAMeasurement() {
        let s = (0..<10).map { sample(Double($0), [.cpuPower: 5], estimated: $0 < 5 ? [.cpuPower] : []) }
        let t = timeline(s, 0, 10), runs = t.runs(.cpuPower, across: 1000)
        #expect(runs.map(\.estimated) == [true, false])
        #expect(runs[0].end < runs[1].start)
        #expect(t.reading(.cpuPower, at: at(2))?.estimated == true && t.reading(.cpuPower, at: at(7))?.estimated == false)
        #expect(t.moment(at: at(7)).difference(.cpuPower, from: t.moment(at: at(2))) == .otherSource)
        #expect(t.moment(at: at(8)).difference(.cpuPower, from: t.moment(at: at(6))) == .by(0))
        #expect(t.moment(at: at(8)).difference(.gpuPower, from: t.moment(at: at(6))) == .missing)
        #expect(ReplayWords.value(t.reading(.cpuPower, at: at(2))!, .cpuPower) == "≈ 5.0 W")
    }
    @Test func minutesComeBeforeTheSingleReadingsAndNeverTwice() {
        // Single readings begin in the middle of minute 2; the summary of that minute knows its first half too.
        let s = stride(from: 150.0, through: 300, by: 1).map { sample($0, [.gpuPower: 50]) }
        let t = timeline(s, minutes: [minute(0, 10), minute(1, 20), minute(2, 30), minute(3, 99)], 0, 300)
        #expect(t.frames.filter(\.isMinute).map(\.start) == [0, 60, 120].map { at($0).timeIntervalSince1970 })
        #expect(t.readingsFrom == at(180) && t.hasMinutes)
        #expect(t.reading(.gpuPower, at: at(170))?.value == 30 && t.reading(.gpuPower, at: at(170))?.span == 60)
        #expect(t.reading(.gpuPower, at: at(181))?.value == 50 && t.reading(.gpuPower, at: at(181))?.span == 0)
        #expect(t.runs(.gpuPower, across: 500).count == 1 && t.gaps.isEmpty)
        // Where single readings reach back past the left edge, no minute is used.
        #expect(!timeline(s, minutes: [minute(2, 30), minute(3, 99)], 160, 300).hasMinutes)
    }
    @Test func aMinuteThatWasOnlyPartlySeenIsNotJoined() {
        let t = timeline(minutes: [minute(0, 10), minute(1, 20, seconds: 9, n: 9), minute(2, 30), minute(3, 30), minute(6, 40)], 0, 420)
        #expect(t.runs(.gpuPower, across: 420).count == 4)
        #expect(t.gaps == [at(240)...at(360)] && t.reading(.gpuPower, at: at(300)) == nil)
    }
    /// "Read less often on battery" reads once a minute, which can skip a clock minute without skipping a reading.
    @Test func oneReadingAMinuteMaySkipAClockMinute() {
        let t = timeline(minutes: [minute(0, 10, n: 1), minute(2, 20, n: 1), minute(4, 20, n: 60)], 0, 300)
        #expect(t.reading(.gpuPower, at: at(90))?.value == 20 && t.reading(.gpuPower, at: at(200)) == nil)
    }
    @Test func aClockSetBackKeepsOnlyTheNewerReadings() {
        let s = (0..<20).map { sample(Double($0), [.gpuPower: 1]) } + (10..<30).map { sample(Double($0) + 0.5, [.gpuPower: 2]) }
        let t = timeline(s, 0, 30)
        #expect(zip(t.frames, t.frames.dropFirst()).allSatisfy { $0.start < $1.start })
        #expect(t.reading(.gpuPower, at: at(15))?.value == 2 && t.reading(.gpuPower, at: at(5))?.value == 1)
    }
    /// Back an hour for two minutes, then right again: only what was read twice is replaced.
    @Test func aClockPutRightAgainHidesNothingThatWasReadOnce() {
        let old = stride(from: -7200.0, through: 0, by: 1), back = stride(from: -3600.0, through: -3480, by: 1), on = stride(from: 150.0, through: 300, by: 1)
        let store = HistoryStore()
        for (part, watts) in [(old, 1.0), (back, 2), (on, 3)] { for s in part { store.add(sample(s, [.gpuPower: watts])) } }
        let t = store.replay(from: at(-7200), to: at(300))
        #expect(t.gaps.allSatisfy { $0.lowerBound >= at(0) } && t.gaps.count == 1, "\(t.gaps)")
        #expect(t.reading(.gpuPower, at: at(-1800))?.value == 1 && t.reading(.gpuPower, at: at(-3550))?.value == 2 && t.reading(.gpuPower, at: at(200))?.value == 3)
        #expect(zip(t.frames, t.frames.dropFirst()).allSatisfy { $0.start < $1.start })
    }
}

@Suite struct ReplayDrawing {
    @Test func aSpikeSurvivesOnANarrowChart() {
        let s = (0..<900).map { sample(Double($0), [.gpuPower: $0 == 433 ? 88 : 5]) }
        let runs = timeline(s, 0, 900).runs(.gpuPower, across: 50)
        #expect(runs.count == 1 && runs[0].points.count == 50 && runs[0].points.map(\.high).max() == 88)
        #expect(runs[0].points.allSatisfy { (0...1).contains($0.x) })
    }
    @Test func aShortGapStillBreaksALongChart() {
        let m = (0..<1440).filter { $0 != 700 }.map { minute($0, 10) }
        #expect(timeline(minutes: m, 0, 86400).runs(.gpuPower, across: 300).count == 2)
    }
    @Test func theAxisGoesBothWays() {
        let t = timeline(100, 200)
        #expect(t.instant(at: 0.25) == at(125) && t.fraction(of: at(125)) == 0.25)
        #expect(t.instant(at: -3) == at(100) && t.instant(at: 9) == at(200) && t.holds(at(200)) && !t.holds(at(201)))
    }
    @Test func theRowsSayTheSameAndANightIsOneLine() {
        let m = [minute(0, 10), minute(1, 30)] + [minute(100, 50)]
        let rows = timeline(minutes: m, events: [note(50 * 60, "in the night")], 0, 102 * 60).rows(every: 60)
        #expect(rows.map(\.isGap) == [false, false, true, true, true, false, true])
        #expect(rows[0].means[.gpuPower] == 10 && rows[3].events.map(\.text) == ["in the night"] && rows[5].means[.gpuPower] == 50)
        #expect(rows[2].start == at(120) && rows[2].end == at(3000) && rows.last?.end == at(102 * 60))
    }
    /// With no window open there is a reading every 30 seconds. The lanes draw a line there, so the table has figures there.
    @Test func aSlowReadingFillsTheRowsItStandsFor() {
        let read = (0...31).map { (i: Int) -> HistorySample in
            sample(Double(i) * 30 - 30, [.systemPower: Double(i)], every: 30, estimated: i == 3 ? [.systemPower] : [])
        }
        let t = timeline(read, 0, 910)
        let rows = t.rows(every: 5)
        #expect(t.gaps.isEmpty && rows.count == 182 && !rows.contains(where: \.isGap))
        #expect(rows[1].means[.systemPower] == 2 && rows[7].means[.systemPower] == 3 && rows[8].estimated == [.systemPower] && rows[181].means[.systemPower] == 31)
        // Minutes under a finer step likewise, and a real silence stays one.
        let m = timeline(minutes: [minute(0, 10), minute(1, 20), minute(4, 30)], 0, 300).rows(every: 5)
        #expect(m.filter(\.isGap).map(\.start) == [at(120)] && m.first { $0.isGap }?.end == at(240) && m[13].means[.gpuPower] == 20)
    }
    /// Live, both edges move on with every reading. Only the first and the last row may change with it.
    @Test func aStretchThatMovesOnKeepsItsRows() {
        let all = (0..<2000).map { sample(Double($0), [.gpuPower: Double($0 % 40)]) }
        for step in [5.0, 60] {
            let a = timeline(Array(all[0...1000]), 100, 1000).rows(every: step), b = timeline(Array(all[0...1001]), 101, 1001).rows(every: step)
            #expect(Set(a.map(\.id)).count == a.count)
            #expect(a.dropFirst().dropLast() == b.dropFirst().dropLast() || a.dropFirst(2).dropLast(2).allSatisfy(b.contains), "step \(step)")
            #expect(b.filter { !a.contains($0) }.count <= 3)
            #expect(a.dropFirst().allSatisfy { Int($0.start.timeIntervalSince1970) % Int(step) == 0 })
            #expect(a.first?.start == at(100) && a.last?.end == at(1000))
        }
    }
    @Test func theNotesAreSteppedThroughInOrder() {
        let e = timeline(events: [note(30, "b"), note(10, "a"), note(300, "outside")], 0, 60).events
        #expect(e.map(\.text) == ["a", "b"])
        #expect(e.next(after: at(10))?.text == "b" && e.previous(before: at(10)) == nil && e.next(after: at(0))?.text == "a" && e.next(after: at(30)) == nil)
        #expect(e.previous(before: at(60))?.text == "b")
    }
}

@Suite struct ReplayWhatChanged {
    private func steps(_ low: Double, _ high: Double, wobble: Double = 0) -> [HistorySample] {
        (1...600).map { (i: Int) -> HistorySample in
            let level: Double = i <= 300 ? low : high, off: Double = i.isMultiple(of: 2) ? wobble : -wobble
            return sample(Double(i), [.gpuPower: level + off, .cpuUsage: 20])
        }
    }
    @Test func theStretchIsHeldAgainstTheOneOfEqualLengthBefore() throws {
        let t = timeline(steps(10, 40), events: [note(100, "before"), note(300, "edge"), note(301, "in"), note(600, "last")], 0, 600)
        let c = try #require(ReplayChange(t, from: at(300), to: at(600)))
        #expect(c.beforeFrom == at(0) && c.length == 300 && !c.wholeMinutes && !c.tooThin)
        let gpu = try #require(c.lines.first { $0.metric == .gpuPower })
        #expect(gpu.before == 10 && gpu.during == 40 && gpu.verdict == .differs(30))
        #expect(c.coverageBefore > 0.99 && c.coverageDuring > 0.99)
        #expect(c.events.map(\.text) == ["in", "last"] && c.eventsBefore.map(\.text) == ["before", "edge"])
        #expect(ReplayWords.verdict(gpu) == "+30.0 W")
        #expect(ReplayWords.verdict(c.lines.first { $0.metric == .cpuUsage }!) == "no difference")
        #expect(ReplayWords.summary(c).contains("One figure differs"))
    }
    @Test func aDifferenceSmallerThanTheUpsAndDownsIsSaidToBe() throws {
        let c = try #require(ReplayChange(timeline(steps(30, 32, wobble: 5), 0, 600), from: at(300), to: at(600)))
        let gpu = try #require(c.lines.first { $0.metric == .gpuPower })
        guard case .withinItsSwings(let d) = gpu.verdict else { Issue.record("\(gpu.verdict)"); return }
        #expect(abs(d - 2) < 0.001 && ReplayWords.verdict(gpu) == "+2.0 W, within its ups and downs")
        #expect(ReplayWords.summary(c).contains("Nothing differs"))
    }
    @Test func tooFewReadingsGiveNoDifference() throws {
        // The first stretch was read for its last 60 of 300 seconds.
        let c = try #require(ReplayChange(timeline(steps(10, 40).filter { $0.time > at(240) }, 0, 600), from: at(300), to: at(600)))
        #expect(c.tooThin && abs(c.coverageBefore - 0.2) < 0.01 && c.lines.allSatisfy { $0.verdict == .tooThin })
        #expect(ReplayWords.summary(c).hasPrefix("Too little was read to compare: 100 %") && !ReplayWords.verdict(c.lines[0]).contains("+"))
        let none = try #require(ReplayChange(timeline(0, 600), from: at(300), to: at(600)))
        #expect(none.lines.isEmpty && ReplayWords.summary(none).hasPrefix("Nothing was read"))
    }
    @Test func anEstimateIsNotComparedWithAMeasurement() throws {
        let s = (1...120).map { sample(Double($0), [.cpuPower: $0 <= 60 ? 4 : 9], estimated: $0 <= 60 ? [.cpuPower] : []) }
        let c = try #require(ReplayChange(timeline(s, 0, 120), from: at(60), to: at(120)))
        #expect(c.lines[0].verdict == .otherSource && ReplayWords.verdict(c.lines[0]).hasPrefix("not comparable"))
        let both = (1...120).map { sample(Double($0), [.cpuPower: $0 <= 60 ? 4 : 9], estimated: [.cpuPower]) }
        let e = try #require(ReplayChange(timeline(both, 0, 120), from: at(60), to: at(120)))
        #expect(e.lines[0].verdict == .differs(5) && e.lines[0].estimatedBefore && e.lines[0].estimatedDuring && c.lines[0].estimatedBefore && !c.lines[0].estimatedDuring)
    }
    @Test func onlyMinutesKeptMeansWholeMinutesAreCompared() throws {
        let t = timeline(minutes: (0..<10).map { minute($0, $0 < 5 ? 10 : 20) }, 0, 600)
        let c = try #require(ReplayChange(t, from: at(310), to: at(590)))
        #expect(c.wholeMinutes && c.from == at(300) && c.to == at(600) && c.lines[0].before == 10 && c.lines[0].during == 20)
        #expect(ReplayChange(t, from: at(310), to: at(312))!.length == 60)
        #expect(ReplayChange(t, from: at(310), to: at(310)) == nil && ReplayChange(t, from: at(310), to: at(300)) == nil)
        // The newest minute is not over yet, so the stretch ends before it.
        let open = timeline(minutes: (0..<10).map { minute($0, 10) }, 0, 580)
        #expect(ReplayChange(open, from: at(300), to: at(580))!.to == at(540))
    }
    /// A minute knows its lowest and highest. A steady mean over a wild load is not a steady load.
    @Test func theSwingsInsideAMinuteCount() throws {
        func wild(_ n: Int, _ mean: Double) -> HistoryBucket { var b = minute(n, mean); b.stats["gpuPower"]!.min = 10; b.stats["gpuPower"]!.max = 90; return b }
        let t = timeline(minutes: (0..<10).map { wild($0, $0 < 5 ? 50 : 51) }, 0, 600)
        for length in [60.0, 300] {
            let c = try #require(ReplayChange(t, from: at(300), to: at(300 + length)))
            #expect(c.lines[0].verdict == .withinItsSwings(1) && ReplayWords.summary(c).contains("Nothing differs"))
        }
    }
    @Test func aLimitIsToldByHowLongItWasThere() throws {
        let s = (1...200).map { sample(Double($0), $0 > 150 ? [.cpuUsage: 1, .gpuAsked: 40] : [.cpuUsage: 1]) }
        let c = try #require(ReplayChange(timeline(s, 0, 200), from: at(100), to: at(200)))
        let h = try #require(c.held.first)
        #expect(h.metric == .gpuAsked && h.shareBefore == 0 && abs(h.shareDuring - 0.5) < 0.01 && !c.lines.contains { $0.metric == .gpuAsked })
        #expect(ReplayWords.held(h.during, h.shareDuring, h.metric) == "40 % for 50 % of the time" && ReplayWords.held(h.before, h.shareBefore, h.metric) == "none recorded")
    }
    @Test func aLimitSaysHowItDiffersAndIsCounted() throws {
        func change(_ a: [HistoryMetric: Double], _ b: [HistoryMetric: Double]) throws -> ReplayChange {
            try #require(ReplayChange(timeline((1...200).map { sample(Double($0), (($0 <= 100) ? a : b).merging([.cpuUsage: 1]) { x, _ in x }) }, 0, 200), from: at(100), to: at(200)))
        }
        func said(_ a: [HistoryMetric: Double], _ b: [HistoryMetric: Double]) throws -> String { ReplayWords.difference(try #require(try change(a, b).held.first)) }
        #expect(try said([:], [.cpuAsked: 70]) == "only in this stretch" && said([.cpuAsked: 70], [:]) == "only in the stretch before")
        #expect(try said([.cpuAsked: 70], [.cpuAsked: 70]) == "the same" && said([.cpuAsked: 70], [.cpuAsked: 40]) == "−30 points")
        #expect(try ReplayWords.summary(change([:], [.cpuAsked: 70, .appBudgets: 2])).hasSuffix("2 limits differ.") && !ReplayWords.summary(change([.gpuCap: 9], [.gpuCap: 9])).contains("limit"))
        // Memory pressure is no limit, and is told by its highest level.
        let p = try change([.memoryPressure: 1], [.memoryPressure: 4]), h = try #require(p.held.first)
        #expect(ReplayWords.held(h.during, h.shareDuring, h.metric) == "up to critical" && ReplayWords.held(h.before, h.shareBefore, h.metric) == "normal" && ReplayWords.difference(h) == "higher" && !p.lines.contains { $0.metric.isLevel } && !ReplayWords.summary(p).contains("limit"))
    }
    /// One reading a side has no ups and downs to be larger than.
    @Test func twoReadingsAreNotCalledClear() throws {
        let t = timeline(minutes: (0..<4).map { var b = minute($0, Double($0)); b.stats["gpuPower"] = Stat(Double($0) * 10); return b }, 0, 240)
        let c = try #require(ReplayChange(t, from: at(120), to: at(180)))
        #expect(c.lines[0].verdict == .swingsUnknown(10) && ReplayWords.verdict(c.lines[0]) == "+10.0 W, too few readings to know its ups and downs" && ReplayWords.summary(c).contains("Nothing differs"))
    }
    @Test func droppedNotesAreAdmitted() throws {
        let many = (0..<HistoryStore.maxEvents).map { note(200 + Double($0) / 10) }
        let t = timeline(steps(1, 2), events: many, 0, 600)
        #expect(t.eventsCompleteFrom == at(200) && ReplayChange(t, from: at(300), to: at(600))!.eventsMayBeMissing)
        #expect(!ReplayChange(timeline(steps(1, 2), events: [note(500)], 0, 600), from: at(300), to: at(600))!.eventsMayBeMissing)
    }
    /// The wording never turns "at the same time" into "because".
    @Test func noCauseIsNamed() throws {
        let c = try #require(ReplayChange(timeline(steps(10, 40), events: [note(400)], 0, 600), from: at(300), to: at(600)))
        let said = ([ReplayWords.coincidence, ReplayWords.summary(c)] + c.lines.map(ReplayWords.verdict)).joined(separator: " ").lowercased()
        for word in ["because", "caused", "due to", "thanks to", "result of", "made it", "saved", "helped"] { #expect(!said.contains(word), "\(word)") }
        #expect(ReplayWords.coincidence.contains("does not show"))
    }
}

@Suite struct ReplayWording {
    @Test func spansAndFigures() {
        #expect([0.4, 45, 60, 200, 7500, 90000, 180_000].map(ReplayWords.span) == ["0.4 s", "45 s", "1 min", "3 min 20 s", "2 h 5 min", "1 day 1 h", "2 days 2 h"])
        #expect(ReplayWords.value(2412, .fanSpeed) == "2,412 rpm" && ReplayWords.value(1, .appBudgets) == "1 app" && ReplayWords.value(6.14, .gpuPower) == "6.1 W" && ReplayWords.value(120.4, .systemPower) == "120 W")
        #expect(ReplayWords.difference(-0.01, .gpuPower) == "no difference" && ReplayWords.difference(-2, .gpuPower) == "−2.0 W" && ReplayWords.difference(7, .cpuUsage) == "+7 points" && ReplayWords.difference(-1, .cpuUsage) == "−1 point")
        #expect(ReplayWords.note(ReplayReading(value: 5, low: 1, high: 9, span: 60, estimated: true), .gpuPower) == "minute, 1.0 to 9.0, estimated")
        #expect(ReplayWords.note(ReplayReading(value: 5, away: -2), .gpuPower) == "read 2 s before")
    }
    @Test func memoryPressureIsAWordAndTheHighestCounts() {
        let r = ReplayReading(value: 1.2, low: 1, high: 2, span: 60)
        #expect([1.0, 2, 4].map { ReplayWords.value($0, .memoryPressure) } == ["normal", "warning", "critical"])
        #expect(ReplayWords.value(r, .memoryPressure) == "warning" && ReplayWords.note(r, .memoryPressure) == "minute, normal to warning")
        let t = timeline((0..<10).map { sample(Double($0), [.memoryPressure: $0 == 4 ? 2 : 1]) }, 0, 10)
        #expect(t.rows(every: 10).first?.means[.memoryPressure] == 2)
        #expect(ReplayWords.difference(.memoryPressure, from: t.moment(at: at(1)), to: t.moment(at: at(4))) == "higher")
    }
    @Test func everyMetricHasItsPlace() { #expect(Set(HistoryMetric.replayOrder) == Set(HistoryMetric.allCases) && HistoryMetric.replayOrder.count == HistoryMetric.allCases.count) }
}

@Suite struct ReplayFromTheStore {
    @Test func theStoreGivesACopyThatIncludesTheMinuteUnderWay() {
        let store = HistoryStore()
        for i in 0..<1200 { store.add(sample(Double(i), [.gpuPower: 7, .fanSpeed: 0])) }
        store.log(note(600, "plugged in"))
        let t = store.replay(from: at(0), to: at(1200))
        #expect(t.events.count == 1 && t.gaps.isEmpty && t.hasMinutes)
        #expect(t.reading(.gpuPower, at: at(5))?.value == 7 && t.reading(.gpuPower, at: at(1199))?.span == 0)
        #expect(t.reading(.fanSpeed, at: at(1199))?.value == 0)                          // a fan at rest is a reading
        let before = store.storedMinutes
        store.purge()
        #expect(before > 0 && !t.isEmpty && store.replay(from: at(0), to: at(1200)).isEmpty)
    }
    @Test func theNewFiguresAreSavedAndOlderLinesStillLoad() {
        let store = HistoryStore()
        store.add(sample(0, [.fanSpeed: 2300, .cpuAsked: 50, .appBudgets: 2])); store.add(sample(61, [.cpuUsage: 1]))
        let lines = store.takeUnsavedLines() + [#"{"b":{"t":1799999940,"seconds":60,"stats":{"cpuUsage":[1,3,120,60]},"joules":{}}}"#]
        let again = HistoryStore(); again.load(lines: lines, now: at(100))
        let t = again.replay(from: at(-60), to: at(60))
        #expect(t.moment(at: at(30))[.fanSpeed] == 2300 && t.moment(at: at(30))[.cpuAsked] == 50 && t.moment(at: at(-30))[.cpuUsage] == 2)
    }
    @Test func whatIsRecordedBesides() {
        #expect(HistoryMetric.alsoHeld(cpuLevel: nil, appBudgets: 0, fans: []).isEmpty)
        #expect(HistoryMetric.alsoHeld(cpuLevel: nil, appBudgets: 0, fans: [], memoryPressure: 2) == [.memoryPressure: 2])
        #expect(HistoryMetric.alsoHeld(cpuLevel: 100, appBudgets: 0, fans: [0, .nan]) == [.fanSpeed: 0])
        #expect(HistoryMetric.alsoHeld(cpuLevel: 40, appBudgets: 2, fans: [1200, 1300]) == [.cpuAsked: 40, .appBudgets: 2, .fanSpeed: 1300])
    }
    /// Thirty days of minutes, the most that is ever kept: opening it must stay unnoticed.
    @Test func amonthIsReadQuickly() {
        let m = (0..<43_200).map { i -> HistoryBucket in
            var b = minute(i, 10); for x in HistoryMetric.allCases { b.stats[x.rawValue] = Stat(5) }; return b }
        let clock = ContinuousClock(); var t = timeline(0, 1), runs = 0
        let build = clock.measure { t = timeline(minutes: m, 0, 43_200 * 60) }
        let draw = clock.measure { for x in HistoryMetric.allCases { runs += t.runs(x, across: 600).count } }
        let look = clock.measure { for i in 0..<100 { runs += t.moment(at: at(Double(i) * 20_000)).readings.count } }
        print("replay month, debug build: read \(build), draw \(draw), 100 instants \(look)")
        #expect(runs == HistoryMetric.allCases.count * 101)
        #expect(build < .seconds(20))
    }
}
