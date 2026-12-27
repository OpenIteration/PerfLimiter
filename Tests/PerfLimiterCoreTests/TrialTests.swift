// Made-up export, compile and light-use results: what may be said from them.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct Trials {
    private let off = TrialSetting(), half = TrialSetting(cpu: 100, gpu: 50)

    /// (baseline seconds, candidate seconds) per pair, with optional watt-hours.
    private func exports(_ times: [(Double, Double)], wh: (Double, Double)? = nil, kind: TrialKind = .export) -> [Trial] {
        times.enumerated().flatMap { i, t in
            [Trial(kind: kind, job: "Holiday film", setting: off, pair: i + 1, onBattery: false, brightness: 60, seconds: t.0, wattHours: wh?.0),
             Trial(kind: kind, job: "holiday film ", setting: half, pair: i + 1, onBattery: false, brightness: 62, seconds: t.1, wattHours: wh?.1)]
        }
    }
    /// (baseline drop, candidate drop) in battery points over an hour.
    private func discharges(_ drops: [(Int, Int)], seconds: Double = 3600) -> [Trial] {
        drops.enumerated().flatMap { i, d in
            [Trial(kind: .lightUse, job: "notes and web", setting: off, pair: i + 1, onBattery: true, brightness: 50, seconds: seconds, batteryStart: 90, batteryEnd: 90 - d.0),
             Trial(kind: .lightUse, job: "notes and web", setting: half, pair: i + 1, onBattery: true, brightness: 50, seconds: seconds, batteryStart: 90, batteryEnd: 90 - d.1)]
        }
    }
    private func report(_ t: [Trial], kind: TrialKind = .export, job: String = "Holiday film") -> TrialReport {
        TrialComparison.report(t, kind: kind, job: job, baseline: off, candidate: half)
    }

    @Test func slowerButCheaperIsExplainedAndOnlySuggested() {
        let r = report(exports([(100, 125), (102, 127), (98, 121)], wh: (2.0, 1.4)))
        #expect(r.headline == "CPU 100 % · GPU 50 % took about 25 % longer.")
        #expect(r.details.contains("It used about 30 % less energy per job."))
        #expect(r.suggestion?.contains("25 % longer") == true && r.suggestion?.contains("nothing is changed for you") == true)
        #expect(r.pairsCounted == 3 && r.leftOut.isEmpty && r.runtime.isEmpty)
    }

    @Test func withoutEnergyASlowerSettingIsNotRecommended() {
        let r = report(exports([(100, 125), (100, 126), (100, 124)], kind: .compile), kind: .compile)
        #expect(r.details.contains("Energy was not measured in every pair, so nothing is said about energy."))
        #expect(r.suggestion?.hasPrefix("Keep No limit") == true)
    }

    @Test func twoPairsAreNotEnough() {
        let r = report(exports([(100, 125), (100, 126)], wh: (2, 1)))
        #expect(r.headline == "At least 3 complete pairs are needed; there are 2." && r.suggestion == nil && r.runtime.isEmpty)
    }

    @Test func conditionsMustMatch() {
        var t = exports([(100, 125), (100, 126), (100, 124), (100, 125)])
        t[3].onBattery = true           // pair 2
        t[5].brightness = 80            // pair 3
        let r = report(t)
        #expect(r.pairsCounted == 2 && r.suggestion == nil)
        #expect(r.leftOut == ["Pair 2: one run was on battery and another on the power adapter.",
                              "Pair 3: the brightness differed by more than 5 points."])
    }

    @Test func otherJobsAndKindsAreNotMixedIn() {
        #expect(report(exports([(100, 125), (100, 126), (100, 124)]), job: "another film").pairsCounted == 0)
        #expect(report(exports([(100, 125), (100, 126), (100, 124)]), kind: .compile).pairsCounted == 0)
        #expect(TrialComparison.report([], kind: .export, job: "x", baseline: off, candidate: off).headline == "Choose two different settings.")
    }

    @Test func brokenRunsAreNamed() {
        var t = exports([(100, 125), (100, 126), (100, 124)])
        t[0].completed = false
        t[3].seconds = 0
        let r = report(t + [t[4]])
        #expect(r.leftOut == ["Pair 1, No limit: it did not finish.", "Pair 2, CPU 100 % · GPU 50 %: its time is missing.",
                              "Pair 3: it needs exactly one run of each setting."])
        #expect(r.pairsCounted == 0)
    }

    @Test func aHotRunSpoilsIt() {
        var t = exports([(100, 125), (100, 126), (100, 124)])
        t[1].hot = true
        #expect(report(t).headline.contains("too hot"))
    }

    @Test func repeatedDischargesGiveARangeForAFullCharge() {
        let r = report(discharges([(20, 16), (19, 15), (21, 17)]), kind: .lightUse, job: "notes and web")
        #expect(r.headline == "CPU 100 % · GPU 50 % used about 20 % less charge for the same time.")
        #expect(r.runtime == ["No limit: a full charge of this work would last about 4.8 to 5.3 hours, worked out from 3 part discharges.",
                              "CPU 100 % · GPU 50 %: a full charge of this work would last about 5.9 to 6.7 hours, worked out from 3 part discharges."])
        #expect(r.suggestion?.contains("Set the sliders yourself") == true)
    }

    @Test func noRuntimeFigureWithoutRepeatedDischarges() {
        for t in [discharges([(20, 16), (19, 15)]),                       // only two
                  discharges([(20, 16), (19, 15), (21, 17)], seconds: 600),  // too short
                  discharges([(4, 3), (4, 3), (4, 3)])] {                 // too small a drop
            let r = report(t, kind: .lightUse, job: "notes and web")
            #expect(r.runtime.isEmpty && r.suggestion == nil)
        }
        #expect(report(discharges([(20, 16), (19, 15), (21, 17)], seconds: 600), kind: .lightUse, job: "notes and web").leftOut.count == 3)
    }

    @Test func mixedDischargesAreNoClearDifference() {
        let r = report(discharges([(20, 18), (19, 21), (21, 20)]), kind: .lightUse, job: "notes and web")
        #expect(r.headline == "No clear difference in the charge used." && r.suggestion == nil && r.runtime.count == 2)
    }

    @Test func theFileKeepsThemAndABrokenFileIsNotOverwritten() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pl-trials-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TrialStore(url: dir.appendingPathComponent("trials.json"))
        #expect(store.load() == [])
        let t = exports([(100, 125)])
        try store.save(t)
        #expect(store.load() == t)
        try Data("not json".utf8).write(to: store.url)
        #expect(store.load() == nil)
    }
}
