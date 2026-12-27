// Sleep is simulated: `total` goes on, `awake` stands still.
import Testing
import Foundation
@testable import PerfLimiterCore

private func at(_ total: Double, _ awake: Double) -> SleepClock { SleepClock(total: total, awake: awake) }

@Suite struct SessionLeases {
    @Test func theMinutesAskedForCountSleepToo() {
        var l = SessionLease(); #expect(l.expired(at: at(0, 0)))
        l.grant(3600, at: at(100, 100))
        #expect(!l.expired(at: at(3699, 200)) && l.expired(at: at(3700, 200)))
    }
    @Test func aNightWithShortWakesDoesNotEndTheLimitsOfAnAppThatChecksIn() {
        var l = SessionLease(); l.grant(120, at: at(0, 0))
        var total = 0.0, awake = 0.0
        for _ in 0..<20 {                                               // 20 minutes asleep, then 30 s awake
            l.checkedIn(at: at(total, awake))
            total += 1200; awake += 4
            #expect(!l.expired(at: at(total, awake)))
            total += 26; awake += 26
        }
    }
    @Test func shortWakesNeverExtendTheLeaseOfASilentApp() {
        var l = SessionLease(); l.grant(120, at: at(0, 0)); l.checkedIn(at: at(10, 10))
        #expect(!l.expired(at: at(5000, 99)) && l.expired(at: at(5000, 100)))
    }
    @Test func aNewSessionForgetsTheAppOfTheOneBefore() {
        var l = SessionLease(); l.checkedIn(at: at(0, 0)); l.grant(10, at: at(0, 0))
        #expect(l.secondsLeft(at: at(0, 0)) == 10 && l.expired(at: at(10, 10)))
    }
    @Test func aSleepIsNoticedOnceWithoutAnyAnnouncement() {
        var n = SleepNotice()
        #expect(!n.look(at: at(1000, 500)) && !n.look(at: at(1005, 505)))
        #expect(n.hasSlept(at: at(2000, 506)))
        #expect(n.look(at: at(2000, 506)) && !n.look(at: at(2005, 511)))
    }
    @Test func theRealClocksGoForward() {
        let a = SleepClock.now(), b = SleepClock.now()
        #expect(b.total >= a.total && b.awake >= a.awake && a.total >= a.awake - 1)
    }
}

/// What cannot be run in a test is read as text.
@Suite struct SourcesReadAsText {
    private func text(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
    @Test func powerIsDividedByAClockThatNeverGoesBack() throws {
        let all = try text("Sources/PerfLimiterShared/Telemetry.swift")
        let from = try #require(all.range(of: "private final class IOReportSampler")), to = try #require(all.range(of: "public enum ChipClocks"))
        #expect(!all[from.upperBound..<to.lowerBound].contains("Date()"))
    }
    @Test func theHelperPassesOnThatNobodyAskedJustNow() throws {
        let all = try text("Sources/PerfLimiterHelper/Engine.swift")
        // Every place that lets a control go says so, except "reset", which a person presses.
        let released = all.components(separatedBy: "core.releaseField(").count - 1, passedOn = all.components(separatedBy: "keepingChoice: byItself").count - 1
        #expect(passedOn == 4 && released == passedOn + 1 && !all.contains("leaseUntil"))
    }
    @Test func everyAppThatLeavesIsAskedAbout() throws {
        #expect(try text("Sources/PerfLimiterHelper/Engine.swift").contains("HelperLifecycle.quitMatters(ends: ends, clean: clean, mode: core.mode)"))
    }
    @Test func theQuickCheckRunsItsLoadOutsideTheTerminal() throws {
        #expect(try text("scripts/verify.sh").contains("$BENCH --own-session $mode"))
    }
    @Test func theUninstallersNameTheGPUMemoryLimit() throws {
        for path in ["scripts/uninstall.sh", "Resources/uninstall.sh"] { #expect(try text(path).contains("sysctl iogpu.wired_limit_mb=0")) }
    }
}
