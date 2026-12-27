// The whole-Mac memory warning, with made-up samples.
import Testing
import Foundation
@testable import PerfLimiterCore

private let installed: UInt64 = 16 * 1_073_741_824
private let gb: UInt64 = 1_073_741_824
private struct Run {
    var rule = SystemMemoryRule(), watch = SystemMemoryWatch(), now = 0.0
    init() { rule.enabled = true }                               // 90 % of 16 GB = 14.4 GB
    mutating func read(_ gigabytes: UInt64, seconds: Int = 1, every: Double = 4) -> Int {
        var warnings = 0
        for _ in 0..<seconds {
            now += every
            if watch.add(usedBytes: gigabytes * gb, rule: rule, installed: installed, now: now, date: Date(timeIntervalSince1970: now)) { warnings += 1 }
        }
        return warnings
    }
}

@Suite struct WholeMacMemory {
    @Test func oneWarningPerEpisode() {
        var r = Run()
        let short = r.read(15), stays = r.read(15, seconds: 10), wobble = r.read(14, seconds: 10), again = r.read(15, seconds: 10)
        #expect(short == 0 && stays == 1 && wobble == 0 && again == 0)         // 14 GB is not below 90 % of the threshold
        let calm = r.read(8, seconds: 20), next = r.read(15, seconds: 10)
        #expect(calm == 0 && next == 1)
    }
    @Test func slowReadingsStillWarnAndSleepStartsAgain() {
        var r = Run()
        let slow = r.read(15, seconds: 2, every: 30)
        #expect(slow == 1)
        var s = Run()
        let before = s.read(15), after = s.read(15, every: 3600)
        #expect(before == 0 && after == 0)
    }
    @Test func thePeakIsKeptWithTheWarningOff() {
        var r = Run(); r.rule.enabled = false
        let none = r.read(15, seconds: 20) + r.read(3)
        #expect(none == 0 && r.watch.peakBytes == 15 * gb && r.watch.peakAt == Date(timeIntervalSince1970: 4))
    }
    @Test func aThresholdInGigabytes() {
        var r = Run(); r.rule.inPercent = false; r.rule.gigabytes = 8
        let w = r.read(9, seconds: 10)
        #expect(w == 1)
    }
    @Test func aRaisedThresholdGetsItsOwnWarning() {
        var r = Run(); r.rule.percent = 80                               // 12.8 GB
        let first = r.read(13, seconds: 20); r.rule.percent = 90
        let under = r.read(13)
        #expect(first == 1 && under == 0 && !r.watch.isWarning)
        let over = r.read(15, seconds: 10)
        #expect(over == 1)
        // Raised, but still below what is in use: the same occasion.
        r.rule.percent = 92; let same = r.read(15, seconds: 30)
        #expect(same == 0 && r.watch.isWarning)
    }
    @Test func gigabytesStayBelowWhatIsInstalled() {
        var rule = SystemMemoryRule()
        #expect(rule.fitted(installed: 8 * gb) == rule, "in percent nothing changes")
        rule.inPercent = false
        #expect(rule.fitted(installed: 8 * gb).gigabytes == 7 && rule.fitted(installed: 16 * gb) == rule)
        #expect(SystemMemoryRule.mostGigabytes(installed: 48 * gb) == 47 && SystemMemoryRule.mostGigabytes(installed: gb) == 2)
    }
    @Test func newRulesAreOff() {
        #expect(!SystemMemoryRule().enabled && !SystemMemoryRule().keepSpikes)
    }
}

@Suite struct LargestAppsAtASpike {
    @Test func partsOfOneAppAddUpAndNoPathIsKept() throws {
        let top = SpikeApp.top([("Browser", "/Applications/Browser.app/Contents/MacOS/Browser", 3 * gb),
                                ("Browser Helper", "/Applications/Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper", 2 * gb),
                                ("python3", "/Users/someone/venv/bin/python3", 4 * gb), ("idle", "/bin/idle", 0), ("secret", "/bin/x", nil)], count: 2)
        #expect(top == [SpikeApp(name: "Browser", bytes: 5 * gb), SpikeApp(name: "python3", bytes: 4 * gb)])
        let text = String(decoding: try JSONEncoder().encode(top), as: UTF8.self)
        #expect(!text.contains("/") && !text.contains("someone"))
    }
    @Test func theListIsBounded() {
        var log = SpikeLog()
        for i in 0..<30 { log.add(MemorySpike(time: Date(timeIntervalSince1970: Double(i)), usedBytes: 1, apps: [])) }
        #expect(log.spikes.count == 20 && log.spikes.first?.time == Date(timeIntervalSince1970: 10))
    }
}
