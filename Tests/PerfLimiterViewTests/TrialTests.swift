// "Did it help?" driven with pretend hands: what is switched, and that the own setting comes back.
import Testing
import Foundation
import PerfLimiterCore
@testable import PerfLimiter

@MainActor private final class Pretend {
    var log: [String] = []
    var time = 0.0
    var onAC = true
    var untouched = true
    lazy var model = TrialModel(hands: .init(
        set: { [unowned self] in log.append($0 ? "limit" : "own") },
        restore: { [unowned self] in log.append("restore") },
        untouched: { [unowned self] in untouched },
        now: { [unowned self] in time },
        date: { [unowned self] in Date(timeIntervalSince1970: time) },
        conditions: { [unowned self] in ComparisonConditions(onAC: onAC, lowPowerMode: false, hot: false, system: "A") },
        power: { from, to in [TaskTrial.TracePoint(at: 1, watts: 20, seconds: to.timeIntervalSince(from))] }))
    func run(_ seconds: Double) { model.start(); time += seconds; model.finishRun() }
}

@MainActor @Suite struct TrialSteps {
    @Test func switchesInTurnsAndPutsTheOwnSettingBack() {
        let p = Pretend()
        p.model.begin()
        for _ in 0..<6 { p.run(20) }
        #expect(p.log.last == "restore" && !p.model.underWay)
        #expect(p.model.trial?.phase == .finished && p.model.trial?.runs.count == 6)
        #expect(p.model.trial?.runs[0].joules == 400)
        p.model.keep()
        #expect(p.log.last == "limit" && p.model.trial == nil)
    }
    @Test func stoppingQuittingOrAChangePutItBack() {
        for way in 0..<3 {
            let p = Pretend()
            p.model.begin(); p.run(20); p.run(20)
            #expect(p.log.last == "limit")
            if way == 0 { p.model.stop() } else if way == 1 { p.model.quitting() } else { p.onAC = false; p.run(20) }
            #expect(p.log.last == "restore" && !p.model.underWay)
        }
    }
    @Test func aSettingChangedByHandIsLeftAlone() {
        for byRelease in [false, true] {
            let p = Pretend()
            p.model.begin(); p.run(20); p.model.start()
            if byRelease { p.model.abandon() } else { p.untouched = false; p.time += 20; p.model.finishRun() }
            #expect(!p.model.underWay && p.model.trial?.runs.count == 1)
            #expect(p.log == ["own", "limit"])                       // nothing switched afterwards
        }
    }
    @Test func keepDoesNothingWhileItIsUnderWay() {
        let p = Pretend()
        p.model.begin()
        p.model.keep()
        #expect(p.model.underWay)
        p.model.close()
        #expect(p.model.trial == nil && p.log.last == "restore")
    }
}
