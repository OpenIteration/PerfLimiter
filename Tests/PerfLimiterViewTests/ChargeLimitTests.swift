// The highest charge, with a pretend tool. No test asks batt, Shortcuts or a battery for anything.
import Testing
import Foundation
import SwiftUI
import PerfLimiterShared
@testable import PerfLimiterCore
@testable import PerfLimiter

private let folder = ProcessInfo.processInfo.environment["PERFLIMITER_PICTURES"]

private final class PretendTools: ChargeRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var said: [[String]] = []
    var asked: [[String]] { lock.withLock { said } }
    var changes: [[String]] { asked.filter { ["limit", "run", "charge"].contains($0[1]) } }
    var tools: Set<String> = [], limit = 80, charge = 80, offered = Array(10...100), names = "", answer: ChargeAnswer?, takes = true, control = true, phase = "Idle", broken = false, once = false, slow = 0.0
    func has(_ tool: String) -> Bool { tools.contains(tool) }
    func run(_ tool: String, _ words: [String], within seconds: Double) async -> ChargeAnswer {
        lock.withLock { said.append([(tool as NSString).lastPathComponent] + words) }
        if slow > 0 { try? await Task.sleep(nanoseconds: UInt64(slow * 1e9)) }
        switch words.first {
        case "status":
            if broken { return ChargeAnswer(end: .exit(1), errors: "batt daemon is not running") }
            return ChargeAnswer(end: .exit(0), out: """
            {"charging":{"chargeLimitPending":false},"battery":{"currentChargePercent":\(charge),"state":"notCharging"},"configuration":{"enabled":\(limit < 100),"upperLimitPercent":\(limit),"chargeOnceTargetPercent":\(once ? "100" : "null")},
             "calibration":{"phase":"\(phase)"},"compatibility":{"chargingControl":\(control),"supportedLimits":\(offered)}}
            """)
        case "list": return answer.flatMap { $0.end == .notStarted ? $0 : nil } ?? ChargeAnswer(end: .exit(0), out: names)
        default:
            if let answer { return answer }
            if words.first == "limit", takes, let v = Int(words[1]) { limit = v; once = false }
            if words.first == "charge", takes { once = words[1] == "full" }
            return ChargeAnswer(end: .exit(0))
        }
    }
}
private func os(_ a: Int, _ b: Int) -> OperatingSystemVersion { OperatingSystemVersion(majorVersion: a, minorVersion: b, patchVersion: 0) }
@MainActor private func model(_ t: PretendTools, _ v: OperatingSystemVersion = os(27, 3)) -> (ChargeLimitModel, UserDefaults) {
    let name = "charge-test-\(UUID().uuidString)", d = UserDefaults(suiteName: name)!; d.removePersistentDomain(forName: name)
    return (ChargeLimitModel(runner: t, defaults: d, version: v), d)
}
private let brew = "/opt/homebrew/bin/batt"

@MainActor @Suite struct MaximumCharge {
    @Test func from20To100WithBattAndOneCommandForOnePress() async {
        let t = PretendTools(); t.tools = [brew]; let (m, _) = model(t)
        #expect(t.asked.isEmpty, "nothing at launch")
        await m.look(); #expect(m.choices == Array(20...100) && m.chosen == 80 && t.changes.isEmpty)
        for v in [75, 50, 35, 20, 60] { m.chosen = v }; #expect(t.changes.isEmpty, "moving the slider sends nothing")
        m.chosen = 20; await m.set(simulated: false)
        #expect(t.changes == [["batt", "limit", "20"]] && m.step == .set(20) && m.batt?.limit == 20 && !m.canSet(simulated: false))
        await m.set(simulated: false); #expect(t.changes.count == 1, "it is set already")
        m.chosen = 100; await m.set(simulated: false); #expect(t.changes.last == ["batt", "limit", "100"] && m.step == .set(100) && m.batt?.limit == 100)
        #expect(m.lastAsked == nil, "with a reading there is no need for a memory")
    }
    @Test func backTo100InOnePress() async {
        let t = PretendTools(); t.tools = [brew]; t.limit = 40; let (m, _) = model(t); #expect(!m.canFree(simulated: false), "not before it was read"); await m.look()
        await m.free(simulated: true); #expect(t.changes.isEmpty && m.canFree(simulated: false))
        await m.free(simulated: false); #expect(t.changes == [["batt", "limit", "100"]] && m.step == .set(100) && !m.canFree(simulated: false)); await m.free(simulated: false); #expect(t.changes.count == 1)
        let u = PretendTools(); u.names = "PerfLimiter Charge 80"; var (n, _) = model(u); await n.look(); await n.free(simulated: false); #expect(u.changes.isEmpty && !n.canFree(simulated: false), "its shortcut is not made yet")
        u.names += "\nPerfLimiter Charge 100"; (n, _) = model(u); await n.look(); await n.free(simulated: false); #expect(u.changes == [["shortcuts", "run", "PerfLimiter Charge 100"]] && n.step == .asked(100))
    }
    @Test func chargingStopsWhereItIsAndGoesOn() async {
        let t = PretendTools(); t.tools = [brew]; t.limit = 90; t.charge = 62; let (m, d) = model(t); #expect(!m.canStop(simulated: false)); await m.look()
        await m.stop(simulated: true); #expect(t.changes.isEmpty && m.canStop(simulated: false) && !m.canGoOn(simulated: false))
        t.charge = 63                                                         // it charged on since the page was read
        async let a: Void = m.stop(simulated: false); async let b: Void = m.stop(simulated: false); _ = await (a, b)
        #expect(t.changes == [["batt", "limit", "63"]] && m.batt?.limit == 63 && m.stopped == .init(at: 63, before: 90) && !m.canStop(simulated: false))
        // Remembered over a restart of the app, and nothing is sent by that.
        let n = ChargeLimitModel(runner: t, defaults: d, version: os(27, 3)); await n.look(); #expect(n.stopped?.before == 90 && t.changes.count == 1)
        await n.goOn(simulated: false); #expect(t.changes.last == ["batt", "limit", "90"] && n.batt?.limit == 90 && n.stopped == nil && t.changes.count == 2)
        // Another limit, from here or from somewhere else, ends it: there is nothing to go back to.
        await n.stop(simulated: false); n.chosen = 70; await n.set(simulated: false); #expect(n.stopped == nil && !n.canGoOn(simulated: false) && t.limit == 70)
        await n.stop(simulated: false); t.limit = 95; await n.look(); #expect(n.stopped == nil)
    }
    @Test func everyPercentGoesOutAsItStands() async {
        let t = PretendTools(); t.tools = [brew]; let (m, _) = model(t); await m.look()
        for p in 20...100 where p != 80 { m.chosen = p; await m.set(simulated: false); #expect(t.limit == p && m.step == .set(p)) }
        #expect(t.changes == (20...100).filter { $0 != 80 }.map { ["batt", "limit", "\($0)"] })
    }
    @Test func fullOnceAndBack() async {
        let t = PretendTools(); t.tools = [brew]; t.limit = 80; t.charge = 70; let (m, _) = model(t); #expect(!m.canChargeOnce(simulated: false)); await m.look()
        await m.chargeOnce(true, simulated: true); await m.chargeOnce(false, simulated: false); #expect(t.changes.isEmpty)
        async let a: Void = m.chargeOnce(true, simulated: false); async let b: Void = m.chargeOnce(true, simulated: false); _ = await (a, b)
        #expect(t.changes == [["batt", "charge", "full"]] && m.batt?.once == true && m.batt?.limit == 80 && !m.canStop(simulated: false) && m.step == .idle)
        await m.chargeOnce(false, simulated: false); #expect(t.changes.last == ["batt", "charge", "cancel"] && m.batt?.once == false && m.canStop(simulated: false))
        t.takes = false; await m.chargeOnce(true, simulated: false); if case .failed(let w) = m.step { #expect(w.contains("not charging to 100 %")) } else { Issue.record("\(m.step)") }
        t.takes = true; t.limit = 100; await m.look(); #expect(!m.canChargeOnce(simulated: false), "no limit, nothing to do once")
        let u = PretendTools(); u.names = "PerfLimiter Charge 80"; let (n, _) = model(u); await n.look(); await n.chargeOnce(true, simulated: false); #expect(u.changes.isEmpty, "only batt can")
    }
    @Test func whenThereIsNothingToStop() async {
        func can(_ set: (PretendTools) -> Void) async -> Bool { let t = PretendTools(); t.tools = [brew]; t.limit = 100; t.charge = 50; set(t); let (m, _) = model(t); await m.look(); let c = m.canStop(simulated: false); await m.stop(simulated: false); #expect(t.changes.count == (c ? 1 : 0)); return c }
        #expect(await can { _ in }); #expect(await !can { $0.charge = 19 }, "under 20 %"); #expect(await !can { $0.limit = 50 }, "held already"); #expect(await !can { $0.limit = 40 })
        #expect(await !can { $0.phase = "Charging" }, "batt calibrates"); #expect(await !can { $0.offered = [80, 85, 90, 95, 100] }, "no such level on this Mac"); #expect(await !can { $0.tools = [] }, "without batt")
        let t = PretendTools(); t.tools = [brew]; t.limit = 100; t.charge = 50; t.takes = false; let (m, _) = model(t); await m.look(); await m.stop(simulated: false)
        #expect(m.stopped == nil && t.changes.count == 1); if case .failed = m.step {} else { Issue.record("\(m.step)") }
    }
    @Test func whatTheBatteryDoesNow() {
        var b = BatteryReading.notYet; #expect(b.chargingWords == nil)
        b.takenAt = Date(); #expect(b.chargingWords == nil, "no battery"); b.facts.hasBattery = true; #expect(b.chargingWords == "On battery")
        b.onAC = true; #expect(b.chargingWords == "Not charging, on the power adapter"); b.fullyCharged = true; #expect(b.chargingWords == "Full, on the power adapter"); b.isCharging = true; #expect(b.chargingWords == "Charging")
    }
    @Test func twoPressesWhileItIsAskedAreOne() async {
        let t = PretendTools(); t.tools = [brew]; let (m, _) = model(t); await m.look(); m.chosen = 45; t.slow = 0.05
        async let a: Void = m.set(simulated: false); async let b: Void = m.set(simulated: false); _ = await (a, b)
        #expect(t.changes == [["batt", "limit", "45"]])
    }
    @Test func onlyWhatTheMacTakesIsOffered() async {
        let t = PretendTools(); t.tools = ["/usr/local/bin/batt"]; t.offered = [80, 85, 90, 95, 100]; let (m, _) = model(t); await m.look()
        #expect(m.choices == [80, 85, 90, 95, 100]); m.chosen = 20; await m.set(simulated: false); #expect(t.changes.isEmpty)
        #expect(ChargeLimitPlan.command(20, .batt([80, 100]), batt: brew) == nil && ChargeLimitPlan.command(15, .batt([15]), batt: brew) == nil && ChargeLimitPlan.command(50, .batt([50]), batt: nil) == nil)
        #expect(ChargeLimitPlan.steps(offered: [10, 15, 20, 22, 25, 100, 105]) == [20, 22, 25, 100] && ChargeLimitPlan.nearest(.nan, in: [20]) == nil && ChargeLimitPlan.nearest(62, in: [20, 60, 65]) == 60)
    }
    @Test func aTestModeAndACalibrationSendNothing() async {
        let t = PretendTools(); t.tools = [brew]; let (m, _) = model(t); await m.look(); m.chosen = 50
        await m.set(simulated: true); #expect(t.changes.isEmpty && !m.canSet(simulated: true))
        t.phase = "Discharging"; await m.look(); await m.set(simulated: false); #expect(t.changes.isEmpty)
        // The real runner starts nothing in a picture or test run.
        if HelperClient.readOnly { let r = await RealChargeRunner().run("/usr/bin/true", [], within: 5); #expect(r == ChargeAnswer(end: .notStarted)) }
    }
    @Test func whatWentWrongIsSaid() async {
        func after(_ set: (PretendTools) -> Void) async -> String {
            let t = PretendTools(); t.tools = [brew]; let (m, _) = model(t); await m.look(); m.chosen = 50; set(t); await m.set(simulated: false)
            #expect(t.changes.count == 1, "never tried again by itself"); if case .failed(let w) = m.step { return w }; return "\(m.step)"
        }
        #expect(await after { $0.answer = ChargeAnswer(end: .exit(1), errors: "error: permission denied") }.contains("Not allowed"))
        let late = await after { $0.answer = ChargeAnswer(end: .tooLong) }; #expect(late.contains("may or may not") && late.contains("batt reports 80 % now"))
        #expect(await after { $0.answer = ChargeAnswer(end: .exit(2), errors: "first\nunsupported value\n") }.contains("It said: unsupported value"))
        #expect(await after { $0.takes = false }.contains("reports 80 %"), "an exit without an error is not taken for a limit")
        #expect(await after { $0.answer = ChargeAnswer(end: .notStarted) }.contains("could not be started"))
    }
    @Test func aSilentServiceAndAMacThatCannot() async {
        let t = PretendTools(); t.tools = [brew]; t.broken = true; var (m, _) = model(t); await m.look()
        if case .cannot(let w) = m.found { #expect(w.contains("not running")) } else { Issue.record("\(m.found)") }; #expect(!m.canSet(simulated: false))
        let u = PretendTools(); u.tools = [brew]; u.control = false; (m, _) = model(u, os(15, 7)); await m.look(); if case .cannot = m.found {} else { Issue.record("\(m.found)") }
        let v = PretendTools(); (m, _) = model(v, os(26, 3)); await m.look(); #expect(v.asked.isEmpty); if case .cannot(let w) = m.found { #expect(w.contains("26.4")) } else { Issue.record("\(m.found)") }
        for bad in ["", "{}", "[1]", #"{"configuration":{"upperLimitPercent":400}}"#, #"{"configuration":{"upperLimitPercent":"80"}}"#] { #expect(BattStatus(json: Data(bad.utf8)) == nil) }
    }
    @Test func withoutBattApplesFiveValuesThroughShortcuts() async {
        let t = PretendTools(); t.names = "Morning\nPerfLimiter Charge 80\nMy PerfLimiter Charge 95\nPerfLimiter Charge 100\n"; let (m, d) = model(t); await m.look()
        #expect(m.found == .ready(.shortcuts(made: [80, 100])) && m.choices == [80, 85, 90, 95, 100] && m.lastAsked == nil)
        m.chosen = 95; #expect(m.missingShortcut == "PerfLimiter Charge 95"); await m.set(simulated: false); #expect(t.changes.isEmpty)
        t.answer = ChargeAnswer(end: .exit(1), errors: "The operation was cancelled."); m.chosen = 80; await m.set(simulated: false)
        #expect(t.changes == [["shortcuts", "run", "PerfLimiter Charge 80"]] && m.lastAsked == nil, "not after a failure"); if case .failed = m.step {} else { Issue.record("\(m.step)") }
        t.answer = nil; await m.set(simulated: false); #expect(m.step == .asked(80) && m.lastAsked?.percent == 80 && t.changes.count == 2)
        let again = PretendTools(), next = ChargeLimitModel(runner: again, defaults: d, version: os(27, 3)); #expect(next.lastAsked?.percent == 80 && again.asked.isEmpty, "remembered, and not sent again")
    }
    /// The real runner, with harmless tools of macOS.
    @Test func theRunnerPassesWordsAsTheyAreAndEndsWhatHangs() async {
        #expect(await RealChargeRunner.start("/bin/echo", ["$(whoami); `id`", "a b"], within: 5) == ChargeAnswer(end: .exit(0), out: "$(whoami); `id` a b\n"))
        #expect(await RealChargeRunner.start("/usr/bin/false", [], within: 5).end == .exit(1)); #expect(await RealChargeRunner.start("/nowhere/batt", [], within: 5).end == .notStarted)
        let from = Date(); #expect(await RealChargeRunner.start("/bin/sleep", ["30"], within: 0.3).end == .tooLong); #expect(Date().timeIntervalSince(from) < 15, "its own waits add up to 6.3 s; the tool would take 30")
        #expect(await RealChargeRunner.start("/usr/bin/seq", ["1", "60000"], within: 10).out.count > 300_000, "more than a pipe holds")
    }
    @Test func wordsForAChoice() {
        #expect(ChargeLimitPlan.meaning(100, charge: 60).contains("takes the limit off") && ChargeLimitPlan.meaning(20, charge: 80).contains("down to 20 %") && ChargeLimitPlan.meaning(20, charge: 10).contains("little time") && ChargeLimitPlan.keeps.contains("after PerfLimiter quits"))
        #expect(ChargeLimitPlan.said("a\u{1b}[31m\n\n").contains("\u{1b}") == false && ChargeLimitPlan.said(String(repeating: "x", count: 900)).count == 181)
    }
    @Test func whatThePageSays() async {
        let t = PretendTools(); t.tools = [brew]; t.limit = 60; t.charge = 72; let (m, _) = model(t); await m.look()
        let s = spoken(Form { MaximumChargeSection(limit: m, charge: 72, status: "Not charging, on the power adapter", openBatterySettings: {}) }.formStyle(.grouped), width: 600, height: 500).map { "\($0.label) \($0.value) \($0.said)" }.joined(separator: "\n")
        for w in ["Charge now", "72 %", "Limit in force", "60 %", "Set Limit", "Return to 100 %", "Not charging", "Stop charging now", "holds it already", "Charge full once", "Open Battery Settings"] { #expect(s.contains(w), "\(w) in \(s)") }
        guard folder != nil else { return }
        m.chosen = 45; picture(Form { MaximumChargeSection(limit: m, charge: 72, status: "Not charging, on the power adapter", openBatterySettings: {}) }.formStyle(.grouped).appAccessibility(.standard), "charge-batt", width: 620, dark: true, pointer: .away)
        t.limit = 90; await m.look(); await m.stop(simulated: false); picture(Form { MaximumChargeSection(limit: m, charge: 72, status: "Not charging, on the power adapter", openBatterySettings: {}) }.formStyle(.grouped).appAccessibility(.standard), "charge-stopped", width: 620, dark: true, pointer: .away)
        let u = PretendTools(); u.names = "PerfLimiter Charge 80"; let (n, _) = model(u); await n.look(); n.chosen = 90
        picture(Form { MaximumChargeSection(limit: n, charge: 72, status: "Not charging, on the power adapter", openBatterySettings: {}) }.formStyle(.grouped), "charge-apple", width: 620, dark: false, pointer: .away)
    }
    /// Every percentage batt takes goes the whole way from the assistant's text to the tool, and is read back; the page shows the same state.
    @Test func everyPercentageFromTheAssistant() async {
        let t = PretendTools(); t.tools = [brew]; t.limit = 100; let (m, _) = model(t); await m.look()
        #expect(m.choices == Array(20...100), "\(m.choices)")
        for p in 20...100 {
            #expect(AssistantReader.read("{\"kind\":\"proposal\",\"action\":\"setChargeLimit\",\"percent\":\(p)}").actions == [.chargeLimit(p)])
            #expect(AssistantIntent.holding(.chargeLimit(p == 20 ? 21 : 20), to: "Limit charging to \(p) %.").action == .chargeLimit(p))
        }
        for p in [0, 1, 19, 101, 1000] { #expect(AssistantReader.read("{\"kind\":\"proposal\",\"action\":\"setChargeLimit\",\"percent\":\(p)}").actions.isEmpty, "\(p)") }
    }
}
