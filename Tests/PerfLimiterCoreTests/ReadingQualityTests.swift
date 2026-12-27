import Testing
import Foundation
@testable import PerfLimiterShared

@Suite struct ReadingQualities {
    private func sample(_ change: (inout TelemetrySample) -> Void) -> TelemetrySample {
        var s = TelemetrySample(); change(&s); return s
    }
    @Test func aFailedReadingIsNotZero() {
        let failed = sample { $0.gpuPowerRead = false; $0.anePowerRead = false }
        #expect(failed.quality(of: .ane) == .unavailable && failed.quality(of: .gpu) == .unavailable)
        #expect(ReadingText.neuralEngine(failed) == "No reading")
        #expect(ReadingText.watts(failed.watts(.gpu), failed.quality(of: .gpu)) == "No reading")
    }
    @Test func aReadZeroIsAReading() {
        let idle = sample { $0.anePowerRead = true }
        #expect(idle.quality(of: .ane) == .measured)
        #expect(ReadingText.neuralEngine(idle) == "≈ 0 % · 0.0 W")
    }
    @Test func anOlderHelperThatDoesNotSayIsBelievedOnlyAboveZero() {
        #expect(sample { _ in }.quality(of: .ane) == .unavailable)
        #expect(sample { $0.anePowerW = 1 }.quality(of: .ane) == .measured)
        let old = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(TelemetrySample())) as! [String: Any]
        #expect(old["anePowerRead"] == nil)          // nil is left out, so the two helpers' replies both decode
    }
    @Test func theSourceOfEachFigure() {
        let s = sample { $0.cpuPowerW = 3; $0.cpuPowerEstimated = true; $0.gpuPowerW = 2; $0.gpuPowerRead = true; $0.systemPowerW = 20 }
        #expect(s.quality(of: .cpu) == .estimated)
        #expect(s.quality(of: .chip) == .derived)
        #expect(s.quality(of: .system) == .measured)
        #expect(sample { $0.socPowerW = 9 }.quality(of: .chip) == .measured)
        #expect(ReadingText.watts(3, .estimated) == "≈ 3.0 W")
    }
    @Test func anOldFigureIsStale() {
        let s = sample { $0.systemPowerW = 20 }
        #expect(s.quality(of: .system, now: s.date.addingTimeInterval(ReadingQuality.staleAfter + 1)) == .stale)
        #expect(s.quality(of: .system, now: s.date.addingTimeInterval(1)) == .measured)
        #expect(s.quality(of: .cpu, now: s.date.addingTimeInterval(60)) == .unavailable)
        #expect(ReadingQuality.rated.aged(3600) == .rated)
    }
}

@Suite struct CPUPowerForGraphs {
    @Test(arguments: [true, false]) func noReadingIsNotZeroWatts(estimated: Bool) {
        var s = TelemetrySample()
        s.cpuPowerW = 0; s.cpuPowerEstimated = estimated
        #expect(s.cpuPowerReading == nil)
        s.cpuPowerW = 4
        #expect(s.cpuPowerReading == 4)
    }
}
