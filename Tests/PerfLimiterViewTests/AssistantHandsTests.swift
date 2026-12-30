// The assistant's hands over a pretend helper with the real rules, a pretend batt and made-up apps: preview, approval, read-back, undo.
// No model is asked and nothing of this Mac is read or changed. Like the other WholeApp tests this needs a home folder of its own.
import Testing
import Foundation
import PerfLimiterShared
@testable import PerfLimiterCore
@testable import PerfLimiter

private let isolated = HelperClient.pictures && HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil

/// Keeps what it is told and reports it back, like the helper and its adapters.
final class AssistantHelper: HelperClient {
    var sent: [LimitConfig] = [], config = LimitConfig(), takes = true, session: UInt64 = 5
    var book = AppRuleBook(firstSession: 1), owner = RuleOwner(connection: 1, uid: 501), ruleState = AppRuleState.waiting
    private var now: Double { Double(ProcessTable.now()) / 1e9 }
    private func field(_ name: String, _ v: Double) -> FieldStatus {
        FieldStatus(key: FieldKey(name), title: name, unit: "", capability: .experimental, method: "pretend", original: .number(0), requested: .number(v), applied: takes ? .number(v) : nil, state: takes ? .applied : .managedByMacOS, note: "")
    }
    var status: HelperStatus {
        var s = HelperStatus(); s.config = config; s.applied = config.enabled && takes; s.fansAlone = true; s.perFanSpeeds = true; s.appBudgets = 1; s.overclockAvailable = true
        s.gpuMemoryRange = GPUMemoryRange(totalMB: 49_152, defaultMB: 36_864); s.gpuMemoryLimitMB = takes ? config.gpuMemoryMB ?? 0 : 0
        s.gpuCapW = config.enabled && config.effectiveGPU < 100 && takes ? 20 : nil
        var f: [FieldStatus] = []
        if config.enabled, config.effectiveGPU < 100 { f.append(field("gpu.cap", 20)) }
        if let m = config.gpuMemoryMB { f.append(field("gpu.memory", Double(m))) }
        if let r = config.fanRPM { f.append(field("fan.speed", Double(r))) }
        if let r = config.fanRPMs { for v in r { f.append(field("fan.speed", Double(v))) } }
        s.fields = f; return s
    }
    private func rules() -> AppRulesStatus {
        var s = AppRulesStatus(); s.session = book.session; s.revision = book.revision
        s.rules = book.live.map { l in var r = AppRuleStatus(id: l.rule.id, target: l.rule.target, state: ruleState); r.secondsLeft = l.endsAt.map { $0 - now }; return r } + book.ended
        return s
    }
    private func answer(_ work: @escaping () -> Void) { DispatchQueue.main.async(execute: work) }
    override func status(_ done: @escaping (HelperStatus?) -> Void) { let s = status; answer { done(s) } }
    override func heartbeat(_ done: @escaping (Bool) -> Void) { done(true) }
    override func beginSession(minutes: Int, _ done: @escaping (UInt64) -> Void) { let s = session; answer { done(s) } }
    override func releaseAll(_ done: @escaping (HelperStatus?) -> Void) { config = LimitConfig(); sent.append(config); let s = status; answer { done(s) } }
    override func apply(_ c: LimitConfig, _ done: @escaping (HelperStatus?) -> Void) { sent.append(c); config = c; let s = status; answer { done(s) } }
    override func applyAndWait(_ c: LimitConfig) { sent.append(c); config = c }
    override func beginAppRules(automatic: Bool, _ done: @escaping (UInt64, String) -> Void) {
        guard case .success(let s) = book.begin(owner, consoleUID: 501, now: now) else { answer { done(0, "no") }; return }
        answer { done(s, "") }
    }
    override func setAppRules(_ r: AppRulesRequest, _ done: @escaping (AppRulesStatus?) -> Void) {
        if case .failure(let f) = book.submit(r, from: owner, consoleUID: 501, logicalCPUs: 64, now: now) { Issue.record("the helper refused: \(f)") }
        let s = rules(); answer { done(s) }
    }
    override func appRules(_ done: @escaping (AppRulesStatus?) -> Void) { _ = book.tick(consoleUID: 501, now: now); book.heartbeat(owner, now: now); let s = rules(); answer { done(s) } }
}

/// A pretend batt or Apple's shortcuts.
final class AssistantBatt: ChargeRunner, @unchecked Sendable {
    private let lock = NSLock(); private var said: [[String]] = []
    var changes: [[String]] { lock.withLock { said }.filter { ["limit", "run", "charge"].contains($0[0]) } }
    var there = true, limit = 80, charge = 60, once = false, offered = Array(10...100), takes = true, shortcuts = ""
    func has(_ tool: String) -> Bool { there && tool == "/opt/homebrew/bin/batt" }
    func run(_ tool: String, _ words: [String], within seconds: Double) async -> ChargeAnswer {
        lock.withLock { said.append(words) }
        switch words.first {
        case "status": return ChargeAnswer(end: .exit(0), out: """
            {"charging":{"chargeLimitPending":false},"battery":{"currentChargePercent":\(charge),"state":"notCharging"},"configuration":{"enabled":\(limit < 100),"upperLimitPercent":\(limit),"chargeOnceTargetPercent":\(once ? "100" : "null")},
             "calibration":{"phase":"Idle"},"compatibility":{"chargingControl":true,"supportedLimits":\(offered)}}
            """)
        case "list": return ChargeAnswer(end: .exit(0), out: shortcuts)
        default:
            if words[0] == "limit", takes, let v = Int(words[1]) { limit = v; once = false }
            if words[0] == "charge", takes { once = words[1] == "full" }
            return ChargeAnswer(end: .exit(0))
        }
    }
}

/// Settings that live in memory only: nothing is written into this person's Library, and tests side by side do not meet.
final class HeldDefaults: UserDefaults, @unchecked Sendable {
    private(set) var held: [String: Any] = [:]
    init() { super.init(suiteName: nil)! }
    override func object(forKey k: String) -> Any? { held[k] }
    override func set(_ v: Any?, forKey k: String) { held[k] = v }
    override func set(_ v: Bool, forKey k: String) { held[k] = v }
    override func set(_ v: Int, forKey k: String) { held[k] = v }
    override func set(_ v: Double, forKey k: String) { held[k] = v }
    override func removeObject(forKey k: String) { held[k] = nil }
    override func bool(forKey k: String) -> Bool { held[k] as? Bool ?? false }
    override func integer(forKey k: String) -> Int { held[k] as? Int ?? 0 }
    override func double(forKey k: String) -> Double { held[k] as? Double ?? 0 }
    override func string(forKey k: String) -> String? { held[k] as? String }
    override func data(forKey k: String) -> Data? { held[k] as? Data }
    override func array(forKey k: String) -> [Any]? { held[k] as? [Any] }
    override func stringArray(forKey k: String) -> [String]? { held[k] as? [String] }
    override func dictionary(forKey k: String) -> [String: Any]? { held[k] as? [String: Any] }
}

@MainActor final class AssistantDummy {
    let helper = AssistantHelper(), batt = AssistantBatt(), m: AppModel, hands: AssistantHands
    let loom = AssistantDummy.item(9001, "Loom"), kiln = AssistantDummy.item(9003, "Kiln Studio"), locked: AppListItem
    static func item(_ pid: Int32, _ name: String) -> AppListItem {
        var i = AppListItem(id: ProcessIdentity(pid: pid, startSec: 1, startUsec: 0), name: name, bundleID: "test." + name.lowercased().replacingOccurrences(of: " ", with: "-"), path: "/Example/\(name).app")
        i.cores = 1.2; i.footprint = 900_000_000; i.members = 1; i.measured = 1; return i
    }
    var gone: Set<ProcessIdentity> = []
    /// The first answer of the helper, which comes after the start, is there.
    static func ready(allowed: [ExperimentalControl] = ExperimentalControl.allCases) async -> AssistantDummy { let d = AssistantDummy(allowed: allowed); await d.wait(0.2); return d }
    init(allowed: [ExperimentalControl] = ExperimentalControl.allCases) {
        SliderMemory().defaults.removeObject(forKey: SliderMemory.key); UserDefaults.standard.removeObject(forKey: "apps.saved")
        m = AppModel(helper: helper).onPretendMac(); m.stopMonitoring()
        m.helperInstalled = true; m.helperReachable = true; m.helperOutdated = false; m.helperRead = true; m.helperStatus = helper.status; m.config = LimitConfig()
        m.consent = ExperimentalConsent(saved: allowed.map(\.rawValue))
        m.fans = (0..<2).map { FanInfo(index: $0, minRPM: 1350, maxRPM: 5777, actualRPM: 2000, targetRPM: 2000, mode: 0) }
        m.battery.facts.hasBattery = true; m.battery.takenAt = Date()
        let d = HeldDefaults()
        m.chargeLimit = ChargeLimitModel(runner: batt, defaults: d, version: OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
        var l = Self.item(9004, "Vault"); l.lock = "It belongs to macOS."; locked = l
        m.apps.pretend([loom, kiln, l]); m.apps.requirementOf = { _ in "signed" }
        hands = AssistantHands(app: m); hands.patience = (30, 0.05); hands.thermal = { .nominal }; hands.ownsTheScreen = { true }; hands.stayAwake = { [unowned m] in m.keepAwakeEnds = Date().addingTimeInterval(Double($0) * 60) }
        m.apps.quick.runs = { [weak self] in self?.gone.contains($0) != true }
    }
    func wait(_ s: Double = 0.1) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    /// Preview, approve, do. Returns what the card says and what each step came to.
    func go(_ a: AssistantAction...) async -> (AssistantProposal, [AssistantOutcome], [AssistantRecord]) {
        let p = await hands.propose(a); var out: [AssistantOutcome] = [], kept: [AssistantRecord] = []
        for s in p.steps { let (o, after) = await hands.perform(s); out.append(o); if let after { kept.append(AssistantRecord(at: Date(), title: s.title, words: "", before: s.before, after: after)) } }
        return (p, out, kept)
    }
    func back(_ r: [AssistantRecord]) async -> (AssistantProposal, [AssistantOutcome]) {
        let p = await hands.undoing(r.reversed()); var out: [AssistantOutcome] = []
        for s in p.steps { out.append(await hands.undo(s)) }
        return (p, out)
    }
}
private extension AssistantProposal {
    /// The only step. An empty one, which can do nothing, where there is none: the test fails then instead of ending the run.
    var one: AssistantStep { steps.first ?? AssistantStep(actions: [.goalEnd], title: "", changes: [GoalChange("", "", "")], before: .goal("none"), after: nil, effect: "", tradeoff: "", lasts: "", recovery: "") }
    var why: String { refused.joined(separator: " ") }
}
private func good(_ o: [AssistantOutcome], _ n: Int = 1) -> Bool { o.count == n && o.allSatisfy { if case .confirmed = $0 { return true }; return false } }

extension WholeApp { @MainActor @Suite(.serialized, .enabled(if: isolated)) struct WholeAppAssistant {
    @Test func aPreviewChangesNothing() async {
        let d = await AssistantDummy.ready()
        for e: AssistantAction in [.cpuLevel(60), .gpuLevel(50), .gpuMemory(gigabytes: 30), .fans(rpm: 2500), .chargeLimit(67), .appCPU(app: "Loom", cores: 1, minutes: 15), .appMemory(app: "Loom", gigabytes: 4), .brightness(50), .keepAwake(minutes: 30), .chargeReminder(75), .goal(.quiet, minutes: 120)] {
            let p = await d.hands.propose([e]); #expect(p.steps.count == 1 && !p.one.changes.isEmpty, "\(e) \(p.refused)")
        }
        await d.wait()
        #expect(d.helper.sent.isEmpty && d.batt.changes.isEmpty && d.helper.book.live.isEmpty && d.m.keepAwakeEnds == nil && d.m.goals.run == nil && d.m.consentAsked.isEmpty && !d.m.config.enabled)
    }
    @Test func levelsTogetherAndBack() async {
        let d = await AssistantDummy.ready(), (p, o, r) = await d.go(.cpuLevel(60), .gpuLevel(70))
        #expect(p.steps.count == 1 && good(o), "\(p.refused) \(o)")
        #expect(d.helper.config.enabled && d.helper.config.cpuLevel == 60 && d.helper.config.effectiveGPU == 70 && Levels(d.m.config) == Levels(on: true, cpu: 60, gpu: 70, linked: false))
        let (_, b) = await d.back(r); #expect(good(b) && !d.helper.config.enabled && !d.m.config.enabled, "\(b)")
    }
    @Test func theSameLevelAndNoHelper() async {
        let d = await AssistantDummy.ready(); var p = await d.hands.propose([.cpuLevel(100)]); #expect(p.steps.isEmpty && p.why.contains("already"))
        d.m.helperReachable = false; p = await d.hands.propose([.cpuLevel(60), .fans(rpm: 2500), .appCPU(app: "Loom", cores: 1, minutes: nil), .gpuMemory(gigabytes: 30)]); #expect(p.steps.isEmpty && p.refused.count >= 2, "\(p.refused)")
    }
    @Test func aHelperThatDoesNotConfirmIsNoSuccess() async {
        let d = await AssistantDummy.ready(); d.helper.takes = false
        for a: AssistantAction in [.cpuLevel(60), .gpuMemory(gigabytes: 30), .fans(rpm: 2500)] { let (_, o, _) = await d.go(a); #expect(o.count == 1 && o[0].isFailure, "\(a) \(o)") }
    }
    @Test func changedSinceThePreview() async {
        let d = await AssistantDummy.ready(), p = await d.hands.propose([.cpuLevel(60)])
        d.m.setCPU(40); d.m.setEnabled(true); await d.wait(0.4); await d.m.hasSent(); let n = d.helper.sent.count
        let (o, after) = await d.hands.perform(p.one); #expect(o.isFailure && after == nil && d.helper.sent.count == n && d.helper.config.cpuLevel == 40, "\(o)")
    }
    @Test func aNewerChoiceIsNotWrittenOver() async {
        let d = await AssistantDummy.ready(), (_, o, r) = await d.go(.fans(rpm: 2500)); #expect(good(o) && d.helper.config.fanRPM == 2500, "\(o)")
        d.m.setFanRPM(3000); await d.wait(0.4); await d.m.hasSent()
        let (p, b) = await d.back(r); #expect(p.steps.isEmpty && b.isEmpty && p.why.contains("changed since") && d.helper.config.fanRPM == 3000)
    }
    @Test func fansAndMemoryInTheirRange() async {
        let d = await AssistantDummy.ready(); var p = await d.hands.propose([.fans(rpm: 600), .gpuMemory(gigabytes: 200)]); #expect(p.steps.isEmpty && p.refused.count == 2 && p.why.contains("1,350") && p.refused.last?.contains("GB") == true, "\(p.refused)")
        p = await d.hands.propose([.fans(rpm: 2510)]); #expect(p.one.after == .fans(one: 2500, each: nil) && p.one.warning?.contains("2,510") == true, "never another value without a word")
        let (_, o, r) = await d.go(.gpuMemory(gigabytes: 30)); #expect(good(o) && d.helper.config.gpuMemoryMB == 30_720, "\(o)"); let (_, b) = await d.back(r); #expect(good(b) && d.helper.config.gpuMemoryMB == nil)
    }
    @Test func theModelThatAnswersIsWarnedAbout() async {
        let d = await AssistantDummy.ready(); d.hands.modelBytes = { 20e9 }
        var p = await d.hands.propose([.gpuMemory(gigabytes: 18)]); #expect(p.steps.first?.warning?.contains("smaller model") == true, "\(p)")
        p = await d.hands.propose([.gpuMemory(gigabytes: 40)]); #expect(p.steps.first?.warning?.contains("smaller model") != true)
    }
    @Test func tooHot() async {
        let d = await AssistantDummy.ready(); d.hands.thermal = { .serious }; d.m.sample.fanRPM = [3000, 3000]
        for a: AssistantAction in [.fans(rpm: 2000), .gpuMemory(gigabytes: 30), .sustained(true), .keepAwake(minutes: 30)] { let p = await d.hands.propose([a]); #expect(p.steps.isEmpty && p.refused.first?.contains("too hot") == true, "\(a) \(p.refused)") }
        let p = await d.hands.propose([.fans(rpm: 4000), .cpuLevel(60)]); #expect(p.steps.count == 2, "cooler is always allowed: \(p.refused)")
    }
    @Test func theQuestionAboutExperimentalControlsStays() async {
        let d = await AssistantDummy.ready(allowed: []), p = await d.hands.propose([.gpuMemory(gigabytes: 30)]); #expect(p.steps.first?.asks == .gpuMemory)
        let (o, _) = await d.hands.perform(p.one); #expect(o.isFailure && d.helper.sent.isEmpty && !d.m.consentAsked.isEmpty, "\(o)")
    }
    @Test func anAppForAQuarterOfAnHour() async {
        let d = await AssistantDummy.ready(), (p, o, r) = await d.go(.appCPU(app: "loom", cores: 1, minutes: 15))
        #expect(good(o) && p.one.title.contains("Loom") && p.one.changes[0].to == "1 core for 15 min", "\(o) \(p)")
        let live = d.helper.book.live; #expect(live.count == 1 && live[0].rule.target.main == d.loom.id && live[0].endsAt != nil)
        let (_, b) = await d.back(r); #expect(good(b) && d.helper.book.live.isEmpty, "\(b)")
    }
    @Test func whichAppIsMeant() async {
        let d = await AssistantDummy.ready()
        #expect(await d.hands.propose([.appCPU(app: "Kiln", cores: 2, minutes: nil)]).steps.first?.title.contains("Kiln Studio") == true, "one word of the name, one app")
        for (n, w) in [("Chrome", "No running app"), ("Vault", "belongs to macOS"), ("oom", "No running app")] { #expect(await d.hands.propose([.appCPU(app: n, cores: 1, minutes: nil)]).refused.first?.contains(w) == true, "\(n)") }
        d.m.apps.pretend([d.loom, AssistantDummy.item(9002, "Loom"), d.kiln]); #expect(await d.hands.propose([.appCPU(app: "Loom", cores: 1, minutes: nil)]).refused.first?.contains("Several") == true)
        #expect(await d.hands.propose([.appCPU(app: "Kiln Studio", cores: 64, minutes: nil)]).steps.isEmpty == (d.m.apps.logicalCPUs < 64))
    }
    @Test func anAppThatQuitSincThePreview() async {
        let d = await AssistantDummy.ready(), p = await d.hands.propose([.appCPU(app: "Loom", cores: 1, minutes: 5)])
        d.m.apps.pretend([d.kiln]); let (o, a) = await d.hands.perform(p.one); #expect(o.isFailure && a == nil && d.helper.book.live.isEmpty)
        // Another process with the same name is another app.
        d.m.apps.pretend([AssistantDummy.item(9050, "Loom")]); let (q, _) = await d.hands.perform(p.one); #expect(q.isFailure && d.helper.book.live.isEmpty, "\(q)")
    }
    @Test func anAlertLeavesTheBudgetAlone() async {
        let d = await AssistantDummy.ready(); _ = await d.go(.appCPU(app: "Loom", cores: 2, minutes: nil)); let rule = d.m.apps.managed[d.loom.id]?.rule?.id
        let (_, o, r) = await d.go(.appMemory(app: "Loom", gigabytes: 4)); #expect(good(o) && d.m.apps.managed[d.loom.id]?.alert != nil && d.m.apps.managed[d.loom.id]?.rule?.id == rule, "\(o)")
        let (_, b) = await d.back(r); #expect(good(b) && d.m.apps.managed[d.loom.id]?.alert == nil && d.m.apps.managed[d.loom.id]?.rule?.id == rule)
    }
    @Test func theExactPercent() async {
        let d = await AssistantDummy.ready(), (p, o, r) = await d.go(.chargeLimit(67))
        #expect(good(o) && d.batt.changes == [["limit", "67"]] && p.one.changes[0].from == "80 %" && p.one.changes[0].to == "67 %", "\(p) \(o)")
        let (_, b) = await d.back(r); #expect(good(b) && d.batt.limit == 80 && d.batt.changes.count == 2, "\(b)")
    }
    @Test func aPercentThatIsNotThereIsNeverReplaced() async {
        let d = await AssistantDummy.ready(); d.batt.offered = [80, 85, 90, 95, 100]; d.batt.limit = 90
        var p = await d.hands.propose([.chargeLimit(67)]); #expect(p.steps.isEmpty && p.why.contains("67 %") && p.why.contains("80 %, 85 %") && d.batt.changes.isEmpty, "\(p.refused)")
        let e = await AssistantDummy.ready(); e.batt.there = false; e.batt.shortcuts = "PerfLimiter Charge 80"
        p = await e.hands.propose([.chargeLimit(67)]); #expect(p.steps.isEmpty && p.why.contains("batt")); p = await e.hands.propose([.chargeLimit(85)]); #expect(p.steps.isEmpty && p.why.contains("PerfLimiter Charge 85"))
        let (_, o, _) = await e.go(.chargeLimit(80)); if case .requested(let w) = o.first { #expect(w.contains("Battery Settings")) } else { Issue.record("\(o)") }
    }
    @Test func stopChargingAndGoOnAndFullOnce() async {
        let d = await AssistantDummy.ready(); d.batt.limit = 90; d.batt.charge = 62
        let (_, o, r) = await d.go(.chargeStop); #expect(good(o) && d.batt.limit == 62, "\(o)"); let (_, b) = await d.back(r); #expect(good(b) && d.batt.limit == 90, "\(b)")
        let (_, f, q) = await d.go(.chargeFullOnce(true)); #expect(good(f) && d.batt.once, "\(f)"); let (_, c) = await d.back(q); #expect(good(c) && !d.batt.once && d.batt.limit == 90, "\(c)")
        // A new limit during the full charge, and back to how it was.
        _ = await d.go(.chargeFullOnce(true)); let (_, n, m) = await d.go(.chargeLimit(70)); #expect(good(n) && d.batt.limit == 70 && !d.batt.once, "\(n)")
        let (_, e) = await d.back(m); #expect(good(e) && d.batt.limit == 90 && d.batt.once, "\(e)"); _ = await d.go(.chargeFullOnce(false))
        d.batt.takes = false; let (_, x, _) = await d.go(.chargeLimit(50)); #expect(x.first?.isFailure == true && d.batt.limit == 90)
    }
    @Test func quietForTwoHours() async {
        let d = await AssistantDummy.ready(), (p, o, r) = await d.go(.goal(.quiet, minutes: 120))
        #expect(p.steps.count == 1 && p.one.changes.count > 0 && good(o), "\(p) \(o)"); let run = d.m.goals.run; #expect(run != nil && d.helper.config.enabled)
        if let e = run?.endsAt { #expect(abs(e.timeIntervalSinceNow - 7200) < 30) } else { Issue.record("no end") }
        #expect(!d.m.goals.goals.contains { $0.id.hasPrefix("assistant.") }, "it is not saved")
        let q = await d.hands.propose([.cpuLevel(50)]); #expect(q.steps.isEmpty && q.why.contains("goal"), "\(q.refused)")
        let (_, b) = await d.back(r); #expect(good(b) && d.m.goals.run == nil && !d.helper.config.enabled, "\(b)")
    }
    @Test func whatTakesTheLevelsOver() async {
        let d = await AssistantDummy.ready(), p = await d.hands.propose([.goal(.quiet, minutes: 60), .cpuLevel(50)]); #expect(p.steps.count == 1 && p.refused.contains { $0.contains("sets the levels itself") }, "\(p)")
    }
    @Test func smallThingsAndBack() async {
        let d = await AssistantDummy.ready(); d.m.chargeReminderOn = false; d.m.brightnessCeilingOn = false
        let (_, o, r) = await d.go(.brightness(40), .chargeReminder(75), .keepAwake(minutes: 45))
        #expect(good(o, 3) && d.m.brightnessCeilingOn && d.m.brightnessCeiling == 40 && d.m.chargeReminderOn && d.m.chargeReminderTarget == 75 && d.m.keepAwakeEnds != nil, "\(o)")
        let (_, b) = await d.back(r); #expect(good(b, 3) && !d.m.brightnessCeilingOn && !d.m.chargeReminderOn && d.m.keepAwakeEnds == nil, "\(b)")
    }
    @Test func somebodyElseAtTheScreen() async {
        let d = await AssistantDummy.ready(), p = await d.hands.propose([.cpuLevel(60)]); d.hands.ownsTheScreen = { false }
        let (o, _) = await d.hands.perform(p.one); #expect(o.isFailure && d.helper.sent.isEmpty)
    }
} }
