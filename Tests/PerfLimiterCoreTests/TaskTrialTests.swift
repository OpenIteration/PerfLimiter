// "Did it help?" with a made-up clock, task times and power readings.
import Testing
@testable import PerfLimiterCore

private let calm = ComparisonConditions(onAC: true, lowPowerMode: false, hot: false, system: "A")

/// Six runs: `seconds` and `watts` by whether the setting was on.
private func trial(seconds: (Double, Double), watts: (Double, Double)?) -> TaskTrial {
    var t = TaskTrial(setting: "GPU 50 %", conditions: calm)
    var now = 0.0
    while let with = t.wantsSetting {
        t.start(now: now, conditions: calm)
        let s = with ? seconds.1 : seconds.0
        now += s
        let p = watts.map { w in [TaskTrial.TracePoint(at: 0, watts: with ? w.1 : w.0, seconds: s)] } ?? []
        t.finish(now: now, conditions: calm, power: p)
    }
    return t
}

@Suite struct DidItHelp {
    @Test func turnsAlternateAndTheSettingIsWantedOnlyWhileThereIsARun() {
        var t = TaskTrial(setting: "x", conditions: calm), wanted: [Bool] = []
        var now = 0.0
        while let w = t.wantsSetting { wanted.append(w); t.start(now: now, conditions: calm); now += 10; t.finish(now: now, conditions: calm) }
        #expect(wanted == [false, true, true, false, false, true])
        #expect(t.phase == .finished && t.wantsSetting == nil)
    }
    @Test func slowerButLessEnergy() {
        let t = trial(seconds: (100, 125), watts: (60, 36))
        #expect(t.result.verdict == .slower)
        #expect(t.answer[0].contains("25 % longer"))
        #expect(t.answer[1] == "It used 25 % less energy, in every pair.")
        #expect(t.answer[2] == "It did not keep 95 % of your speed.")
        #expect(t.report.contains("Run 6 (pair 3, with): 125.0 s, 4500 J") && t.report.contains("on the power adapter"))
    }
    @Test func sameSpeedAndNoReadings() {
        let t = trial(seconds: (100, 101), watts: nil)
        #expect(t.answer[0].hasPrefix("No clear difference"))
        #expect(t.answer[1].hasPrefix("Energy was not measured"))
        #expect(t.answer[2] == "It kept at least 95 % of your speed.")
    }
    @Test func readingsForPartOfARunAreNotStretched() {
        var t = TaskTrial(setting: "x", conditions: calm)
        t.start(now: 0, conditions: calm)
        t.finish(now: 100, conditions: calm, power: [.init(at: 0, watts: 50, seconds: 40)])
        #expect(t.runs[0].joules == nil && t.runs[0].coverage == 0.4)
    }
    @Test func aSlipIsNotARunAndAChangeStopsEverything() {
        var t = TaskTrial(setting: "x", conditions: calm)
        t.start(now: 0, conditions: calm); t.finish(now: 1, conditions: calm)
        #expect(t.runs.isEmpty && t.phase == .ready)
        t.start(now: 5, conditions: calm)
        var battery = calm; battery.onAC = false
        t.finish(now: 50, conditions: battery)
        #expect(t.wantsSetting == nil && t.answer == ["Stopped: The power source changed. Nothing is concluded."])
    }
    @Test func stoppingByHand() {
        var t = TaskTrial(setting: "x", conditions: calm)
        t.cancel()
        #expect(t.phase == .stopped("You stopped it.") && t.wantsSetting == nil)
        var done = trial(seconds: (10, 10), watts: nil)
        done.cancel()
        #expect(done.phase == .finished)
    }
}
