// Keep awake, with a pretend assertion: none is ever asked of this Mac.
import Testing
import Foundation
@testable import PerfLimiterCore

private final class Pretend: SleepAssertion {
    var held = 0, asked: [Double] = [], refuses = false
    func take(seconds: Double) -> Bool { if refuses { return false }; held += 1; asked.append(seconds); return true }
    func drop() { held -= 1 }
}

@Suite struct KeepingAwake {
    private let start = Date(timeIntervalSince1970: 1000)

    @Test func itEndsAtTheDeadlineAndOnlyThen() {
        let p = Pretend(), k = KeepAwake(assertion: p)
        #expect(k.start(minutes: 30, now: start, thermal: .nominal) && p.asked == [1800] && k.endsAt == start.addingTimeInterval(1800))
        k.check(now: start.addingTimeInterval(1799), thermal: .fair)
        #expect(k.active && p.held == 1)
        k.check(now: start.addingTimeInterval(1800), thermal: .nominal)
        #expect(!k.active && p.held == 0 && k.lastEnd == .timeUp)
    }
    @Test func heatEndsItAndRefusesANewOne() {
        let p = Pretend(), k = KeepAwake(assertion: p)
        k.start(minutes: 30, now: start, thermal: .nominal)
        k.check(now: start, thermal: .serious)
        #expect(!k.active && p.held == 0 && k.lastEnd == .tooHot)
        #expect(!k.start(minutes: 30, now: start, thermal: .critical) && p.held == 0)
    }
    @Test func oneAtATimeAndCancelAndReleaseDropIt() {
        let p = Pretend(), k = KeepAwake(assertion: p)
        k.start(minutes: 30, now: start, thermal: .nominal)
        k.start(minutes: 60, now: start, thermal: .nominal)
        #expect(p.held == 1 && p.asked.last == 3600)
        k.end(.released)
        k.end(.cancelled)
        #expect(p.held == 0 && k.lastEnd == .released)
    }
    @Test func timesAreBoundedAndARefusalHoldsNothing() {
        let p = Pretend(), k = KeepAwake(assertion: p)
        k.start(minutes: 100_000, now: start, thermal: .nominal)
        #expect(p.asked == [86_400])
        k.end(.cancelled)
        p.refuses = true
        #expect(!k.start(minutes: 5, now: start, thermal: .nominal) && !k.active)
    }
}
