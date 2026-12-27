// Replaying what Optimize recorded gives the same decisions.
import Testing
import Foundation
@testable import PerfLimiterCore

private func reading(_ t: Double, _ percent: Double?, ac: Bool = false, asleep: Bool? = nil) -> PolicyInput {
    var i = PolicyInput(time: t, batteryPercent: percent, onAC: ac, gpuSustained: true)
    i.context = PolicyContext(cpuLoad: 0.5, memoryPressure: 1, idleSeconds: 3, displayAsleep: asleep, excludedApps: 2)
    return i
}
/// A drain from 60 % to 5 %, then the charger.
private func drainThenCharge(_ n: Int) -> PolicyInput {
    let t: Double = Double(n) * 30
    if n >= 100 { let up: Double = 6 + Double(n - 100); return reading(t, up, ac: true) }
    let down: Double = 60 - Double(n) * 0.55
    return reading(t, down)
}
private let day: [PolicyInput] = (0..<120).map(drainThenCharge)

@Suite struct ReplayableDecisions {
    @Test func aReplayGivesTheSameDecisionsAlsoAfterSavingAndLoading() throws {
        var record = PolicyRecord(), state = PolicyState()
        for i in day { _ = record.evaluate(i, state: &state) }
        let loaded = try JSONDecoder().decode(PolicyRecord.self, from: JSONEncoder().encode(record))
        let again = loaded.replay()
        #expect(again.count == 120)
        let same = zip(again, record.events).filter { $0.band == $1.band && $0.asked == $1.asked }.count
        #expect(same == 120)
        #expect(Set(record.events.map(\.band)).isSuperset(of: [.normal, .balanced, .saver, .reserve, .desk]))
    }
    @Test func eachChangeKeepsWhatItReplaced() {
        var record = PolicyRecord(), state = PolicyState()
        for i in day { _ = record.evaluate(i, state: &state) }
        let changes = record.events.enumerated().filter { $0.element.replaced != nil }
        #expect(!changes.isEmpty)
        for (n, e) in changes where n > 0 { #expect(e.replaced == record.events[n - 1].asked) }
    }
    @Test func theRecordIsBoundedAndStillReplaysFromItsOldestReading() {
        var record = PolicyRecord(), state = PolicyState()
        for n in 0..<700 { _ = record.evaluate(reading(Double(n) * 30, max(5, 90 - Double(n) * 0.2)), state: &state) }
        #expect(record.events.count == PolicyRecord.most)
        #expect(record.replay().map(\.band) == record.events.map(\.band))
    }
    @Test func theTrendIsInPointsPerHourAndUnknownAtFirst() {
        var record = PolicyRecord(), state = PolicyState()
        for n in 0..<11 { _ = record.evaluate(reading(Double(n) * 30, 50 - Double(n) * 0.1), state: &state) }
        #expect(record.events[0].input.context.batteryTrend == nil)
        #expect(abs((record.events[10].input.context.batteryTrend ?? 0) + 12) < 0.001)
    }
    @Test func aDecisionExpires() {
        var state = PolicyState()
        let d = Policy.evaluate(reading(100, 15), state: &state)
        #expect(d.isCurrent(at: 160) && !d.isCurrent(at: 161))
    }
    @Test func aSleepingDisplayIsNotDimmed() {
        var a = PolicyState(), b = PolicyState()
        let awake = Policy.evaluate(reading(0, 15), state: &a), asleep = Policy.evaluate(reading(0, 15, asleep: true), state: &b)
        #expect(awake.actions.first { $0.control == .brightness }?.value != nil)
        #expect(asleep.actions.first { $0.control == .brightness }?.value == nil)
        #expect(asleep.actions.first { $0.control == .gpuCap }?.value != nil)
    }
}
