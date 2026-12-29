// The small card beside a running app, over a pretend helper with the real rules (AppRuleBook) and a clock that the test moves.
// The apps are made up: no process of this Mac is looked at or slowed down. Like the other WholeApp tests this runs only in the
// read-only mode with a home folder of its own.
import Testing
import Foundation
import SwiftUI
import Combine
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private let folder = ProcessInfo.processInfo.environment["PERFLIMITER_PICTURES"]
private let isolated = HelperClient.pictures && HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil

@MainActor final class HandClock {
    private(set) var t = 100.0
    private var waiting: [(at: Double, n: Int, work: @MainActor () -> Void)] = [], n = 0
    var clock: CardClock {
        CardClock(now: { self.t }, after: { s, w in
            self.n += 1; let mine = self.n
            self.waiting.append((self.t + s, mine, w))
            return AnyCancellable { MainActor.assumeIsolated { self.waiting.removeAll { $0.n == mine } } }
        })
    }
    var pending: Int { waiting.count }
    func go(_ s: Double) {
        let end = t + s
        while let next = waiting.filter({ $0.at <= end + 1e-9 }).min(by: { ($0.at, $0.n) < ($1.at, $1.n) }) {
            t = max(t, next.at); waiting.removeAll { $0.n == next.n }; next.work()
        }
        t = end
    }
}
@MainActor final class NoStage: CardStage {
    var shown: [CardTarget] = [], closed = 0
    func show(_ card: QuickCard, _ target: CardTarget, beside anchor: NSView?) -> Bool { shown.append(target); return true }
    func close() { closed += 1 }
}

private final class RuleHelper: HelperClient {
    var book = AppRuleBook(firstSession: 1), owner = RuleOwner(connection: 1, uid: 501), sent: [AppRulesRequest] = [], states: [UUID: AppRuleState] = [:]
    var configs: [LimitConfig] = [], refuse: String?, deaf = false
    /// Answers wait here until the test lets them go.
    var holdBack = false, late: [() -> Void] = []
    var now: Double { Double(ProcessTable.now()) / 1e9 }
    var status: HelperStatus { var s = HelperStatus(); s.config = configs.last ?? LimitConfig(); s.appBudgets = 1; return s }
    private func answer(_ work: @escaping () -> Void) { if holdBack { late.append(work) } else { DispatchQueue.main.async(execute: work) } }
    private func rules() -> AppRulesStatus {
        var s = AppRulesStatus(); s.session = book.session; s.revision = book.revision
        s.rules = book.live.map { l in var r = AppRuleStatus(id: l.rule.id, target: l.rule.target, state: states[l.rule.id] ?? .waiting); r.secondsLeft = l.endsAt.map { $0 - now }; return r } + book.ended
        return s
    }
    override func status(_ done: @escaping (HelperStatus?) -> Void) { let s = status; answer { done(s) } }
    override func heartbeat(_ done: @escaping (Bool) -> Void) { done(true) }
    override func beginSession(minutes: Int, _ done: @escaping (UInt64) -> Void) { answer { done(7) } }
    override func releaseAll(_ done: @escaping (HelperStatus?) -> Void) { configs.append(LimitConfig()); let s = status; answer { done(s) } }
    override func apply(_ c: LimitConfig, _ done: @escaping (HelperStatus?) -> Void) { configs.append(c); let s = status; answer { done(s) } }
    override func applyAndWait(_ c: LimitConfig) { configs.append(c) }
    override func beginAppRules(automatic: Bool, _ done: @escaping (UInt64, String) -> Void) {
        guard case .success(let s) = book.begin(owner, consoleUID: 501, now: now) else { answer { done(0, "no") }; return }
        answer { done(s, "") }
    }
    override func setAppRules(_ r: AppRulesRequest, _ done: @escaping (AppRulesStatus?) -> Void) {
        sent.append(r)
        if deaf { answer { done(nil) }; return }
        if let refuse { var s = rules(); s.problem = refuse; answer { done(s) }; return }
        if case .failure(let f) = book.submit(r, from: owner, consoleUID: 501, logicalCPUs: 64, now: now) { Issue.record("the helper refused: \(f)") }
        let s = rules(); answer { done(s) }
    }
    override func appRules(_ done: @escaping (AppRulesStatus?) -> Void) { _ = book.tick(consoleUID: 501, now: now); book.heartbeat(owner, now: now); let s = rules(); answer { done(s) } }
}

@MainActor private final class Desk {
    let helper = RuleHelper(), model: AppModel, apps: AppsModel, card: QuickCard, time = HandClock(), stage = NoStage()
    var gone: Set<ProcessIdentity> = []
    let one, copy, other: AppListItem
    var n: Int { apps.logicalCPUs }
    static func item(_ pid: Int32, _ name: String, _ bundle: String, start: UInt64 = 1) -> AppListItem {
        var i = AppListItem(id: ProcessIdentity(pid: pid, startSec: start, startUsec: 0), name: name, bundleID: bundle, path: "/Example/\(name).app")
        i.cores = 1.2; i.footprint = 900_000_000; i.members = 1; i.measured = 1; return i
    }
    init(allowGPU: Bool = false) {
        SliderMemory().defaults.removeObject(forKey: SliderMemory.key); UserDefaults.standard.removeObject(forKey: "apps.saved")
        model = AppModel(helper: helper).onPretendMac(); model.stopMonitoring()
        model.helperInstalled = true; model.helperReachable = true; model.helperStatus = helper.status; model.config = LimitConfig()
        model.consent = ExperimentalConsent(saved: allowGPU ? [ExperimentalControl.gpuPower.rawValue] : [])
        apps = model.apps; card = apps.quick
        one = Self.item(9001, "Loom", "test.loom"); copy = Self.item(9002, "Loom (copy 2)", "test.loom"); other = Self.item(9003, "Kiln", "test.kiln")
        apps.pretend([one, copy, other]); apps.requirementOf = { _ in "signed" }
        card.clock = time.clock; card.stage = stage; card.runs = { [weak self] in self?.gone.contains($0) != true }
    }
    func menu(_ i: AppListItem) -> CardTarget { CardTarget(id: i.id, place: .menu) }
    /// Half a second and more is meant to outlast the pause before a change is sent. A busy Mac sends it later, so this goes on until it has gone out.
    func wait(_ s: Double = 0.05) async {
        try? await Task.sleep(nanoseconds: UInt64(s * 1e9))
        if s >= 0.5 { for _ in 0..<500 where model.applyWork != nil || model.applying { try? await Task.sleep(nanoseconds: 10_000_000) } }
    }
    func cores(_ i: AppListItem) -> Double? { apps.managed[i.id]?.rule?.budget.cores(logicalCPUs: n) }
    func inspector(_ i: AppListItem, _ cores: Double, alert: MemoryAlertRule? = nil, seconds: Double? = nil) async {
        guard case .success(let b) = CPUBudget.make(cores, .cores, logicalCPUs: n) else { return }
        apps.set(i, budget: b, alert: alert ?? apps.managed[i.id]?.alert, seconds: seconds); await wait()
    }
    /// What the helper holds for an app, in cores.
    func held(_ i: AppListItem) -> Double? { helper.book.live.first { $0.rule.target.main == i.id }?.rule.budget.cores(logicalCPUs: n) }
    var configsNow: Int { helper.configs.count }
}

extension WholeApp { @MainActor @Suite(.serialized, .enabled(if: isolated)) struct WholeAppQuickCard {
    // MARK: the assistant sets the same budget

    @Test func aBudgetOfTheAssistantIsTheBudgetOfTheCard() async {
        let d = Desk(), h = AssistantHands(app: d.model); h.patience = (30, 0.05); await d.wait(0.2)
        let p = await h.propose([.appCPU(app: "Kiln", cores: 1, minutes: nil)]); #expect(p.steps.count == 1 && d.held(d.other) == nil, "\(p.refused)")
        guard let step = p.steps.first else { return }; let (o, after) = await h.perform(step)
        #expect(!o.isFailure && after != nil && d.cores(d.other) == 1 && d.held(d.other) == 1 && d.held(d.one) == nil, "\(o)")
        // The person moves it by hand afterwards: that stays, whatever is undone.
        await d.inspector(d.other, 2); await d.wait(0.2); let back = await h.undoing([AssistantRecord(at: Date(), title: "", words: "", before: step.before, after: after ?? step.before)])
        #expect(back.steps.isEmpty && d.held(d.other) == 2, "\(back)")
    }

    // MARK: opening and closing

    @Test func itOpensAfterTwoSecondsAndNotBefore() {
        let d = Desk(), c = d.card
        c.enter(d.menu(d.one)); d.time.go(1.9); #expect(!c.isOpen && d.stage.shown.isEmpty)
        c.exit(d.menu(d.one)); d.time.go(5); #expect(!c.isOpen && d.time.pending == 0, "left after 1.9 s")
        c.enter(d.menu(d.one)); d.time.go(1.999); #expect(!c.isOpen)
        d.time.go(0.001); #expect(c.open == d.menu(d.one) && d.stage.shown.count == 1 && d.apps.hovering)
        #expect(d.helper.sent.isEmpty && d.helper.configs.isEmpty && d.apps.selected == nil && d.model.consentAsked.isEmpty, "pointing changes nothing")
        d.time.go(30); #expect(c.isOpen && d.stage.shown.count == 1)
    }
    @Test func aFastPassOpensNeither() {
        let d = Desk(), c = d.card
        for _ in 0..<4 { c.enter(d.menu(d.one)); d.time.go(0.7); c.exit(d.menu(d.one)); c.enter(d.menu(d.other)); d.time.go(0.7); c.exit(d.menu(d.other)) }
        // The next row may be entered before the last one is left.
        c.enter(d.menu(d.one)); d.time.go(1.5); c.enter(d.menu(d.other)); c.exit(d.menu(d.one)); d.time.go(1.5); c.exit(d.menu(d.other))
        d.time.go(5); #expect(d.stage.shown.isEmpty)
    }
    @Test func thereIsTimeToCrossIntoIt() {
        let d = Desk(), c = d.card, t = d.menu(d.one)
        func up() { c.enter(t); d.time.go(2) }
        up(); c.exit(t); d.time.go(0.29); #expect(c.isOpen); c.card(inside: true); d.time.go(9); #expect(c.isOpen)
        c.card(inside: false); d.time.go(0.29); c.enter(t); d.time.go(9); #expect(c.isOpen, "and back")
        c.exit(t); d.time.go(0.3); #expect(!c.isOpen && d.stage.closed == 1)
        // A drag may end anywhere.
        up(); c.exit(t); c.card(inside: true); c.hold(true); c.choose(1.5, for: d.one.id); c.card(inside: false); d.time.go(20); #expect(c.isOpen)
        c.choose(0.8, for: d.one.id); c.hold(false); d.time.go(0.29); #expect(c.isOpen); d.time.go(0.01); #expect(!c.isOpen && d.cores(d.one) == 0.8)
        // With the keyboard it stays until it is closed.
        up(); c.card(inside: true); c.typed(); c.card(inside: false); c.exit(t); d.time.go(60); #expect(c.isOpen); c.close(); #expect(!c.isOpen)
        c.openNow(t); d.time.go(60); #expect(c.isOpen, "asked for by VoiceOver or a key"); c.close()
    }
    @Test func whatEndsTheWaitAndTheCard() {
        let ends: [(String, @MainActor (Desk) -> Void)] = [
            ("another app came to the front", { $0.card.switchedAway() }), ("the panel closed", { $0.card.gone(.menu) }), ("the row was scrolled away", { $0.card.gone($0.menu($0.one)) }),
            ("the app quit", { $0.gone.insert($0.one.id); $0.card.ended(pid: $0.one.id.pid) }), ("a click opened the editor", { $0.apps.select($0.one.id) }),
        ]
        for (why, end) in ends {
            let d = Desk(), c = d.card
            c.enter(d.menu(d.one)); d.time.go(1.5); end(d); d.time.go(5); #expect(d.stage.shown.isEmpty, "\(why)")
            let e = Desk(); e.card.enter(e.menu(e.one)); e.time.go(2); #expect(e.card.isOpen); end(e); #expect(!e.card.isOpen && e.time.pending == 0, "\(why)")
        }
    }

    // MARK: the CPU budget

    /// The check of the brief: 2.0, then 1.5 and 0.8, close, open again, one Reset.
    @Test func changesGoOutAtOnceAndOneResetTakesThemBack() async {
        let d = Desk(), c = d.card, t = d.menu(d.one)
        await d.inspector(d.one, 2); let first = d.helper.sent.count
        c.openNow(t); #expect(c.budget(d.one.id) == 2 && !c.canReset(d.one.id) && c.state(d.one.id) == .accepted)
        c.hold(true); c.choose(1.5, for: d.one.id); #expect(c.state(d.one.id) == .pending); await d.wait(); d.time.go(0.2)
        #expect(d.held(d.one) == 1.5)
        c.choose(0.8, for: d.one.id); c.hold(false); await d.wait()
        #expect(d.held(d.one) == 0.8 && c.state(d.one.id) == .accepted && d.helper.sent.count == first + 2)
        c.close(); d.time.go(5); #expect(d.held(d.one) == 0.8)
        c.openNow(t); #expect(c.budget(d.one.id) == 0.8 && c.canReset(d.one.id))
        c.reset(d.one.id); await d.wait()
        #expect(d.held(d.one) == 2 && c.budget(d.one.id) == 2 && !c.canReset(d.one.id))
        #expect(d.helper.configs.isEmpty, "the limits of the whole Mac are not touched")
    }
    @Test func aDragSendsAtMostTenASecondAndTheLastOne() async {
        let d = Desk(), c = d.card
        await d.inspector(d.other, 3); await d.wait(); let first = d.helper.sent.count
        c.openNow(d.menu(d.one)); c.hold(true)
        for k in 0..<100 { c.choose(1 + Double(k % 40) / 10, for: d.one.id); d.time.go(0.01) }        // one second
        let during = d.helper.sent.count - first; #expect(during <= 11 && during >= 8, "\(during)")
        c.choose(1.7, for: d.one.id); c.hold(false); #expect(d.cores(d.one) == 1.7 && d.time.pending == 0); await d.wait()
        #expect(d.held(d.one) == 1.7 && d.held(d.other) == 3)
    }
    @Test func withoutABudgetBeforeResetReleases() async {
        let d = Desk(), c = d.card
        c.openNow(d.menu(d.one)); #expect(c.budget(d.one.id) == nil && c.state(d.one.id) == .none)
        c.choose(1, for: d.one.id); await d.wait(); #expect(d.held(d.one) == 1 && d.apps.managed[d.one.id]?.rule?.seconds == nil)
        c.reset(d.one.id); await d.wait(); #expect(d.held(d.one) == nil && !c.canReset(d.one.id))
        // No limit goes the usual way, and Reset takes that back as well.
        await d.inspector(d.one, 2); c.noLimit(d.one.id); await d.wait(); #expect(d.held(d.one) == nil && c.canReset(d.one.id))
        c.reset(d.one.id); await d.wait(); #expect(d.held(d.one) == 2)
    }
    /// A deadline that was running goes on: no change starts it again. An alert keeps everything it has.
    @Test func timeAndAlertsStayAsTheyWere() async throws {
        let d = Desk(), c = d.card, alert = MemoryAlertRule(threshold: .bytes(5_000_000_000))
        await d.inspector(d.one, 2, alert: alert, seconds: 900)
        let ends = try #require(d.apps.managed[d.one.id]?.alertEnds), over = try #require(d.helper.book.live.first?.endsAt)
        c.openNow(d.menu(d.one))
        for v in [1.5, 1.2, 0.8] { await d.wait(0.3); c.choose(v, for: d.one.id); d.time.go(0.2); await d.wait() }
        let still = try #require(d.helper.book.live.first?.endsAt); #expect(abs(still - over) < 0.1, "the same end")
        #expect(d.apps.managed[d.one.id]?.alert == alert && d.apps.managed[d.one.id]?.alertEnds == ends)
        c.reset(d.one.id); await d.wait()
        let back = try #require(d.helper.book.live.first?.endsAt)
        #expect(d.held(d.one) == 2 && abs(back - over) < 0.1 && d.apps.managed[d.one.id]?.alertEnds == ends)
        // The editor still knows how long was chosen, and applying the same there starts nothing again.
        d.apps.select(d.one.id); #expect(d.apps.draft.seconds == 900 && !d.apps.isDirty)
        let sent = d.helper.sent.count; d.apps.set(d.one, budget: d.apps.managed[d.one.id]?.rule?.budget, alert: alert, seconds: 900); #expect(d.helper.sent.count == sent)
    }
    @Test func aBudgetThatRanOutIsNotBroughtBack() async {
        let d = Desk(), c = d.card
        await d.inspector(d.one, 2, seconds: 1.2); c.openNow(d.menu(d.one))
        c.noLimit(d.one.id); await d.wait(); c.choose(1, for: d.one.id); await d.wait(1.4)
        #expect(c.canReset(d.one.id)); c.reset(d.one.id); await d.wait(); #expect(d.held(d.one) == nil)
    }
    @Test func aLaterChangeElsewhereWins() async {
        let d = Desk(), c = d.card
        await d.inspector(d.one, 2); c.openNow(d.menu(d.one)); c.choose(1, for: d.one.id); await d.wait()
        await d.inspector(d.one, 3); #expect(!c.canReset(d.one.id)); c.reset(d.one.id); await d.wait(); #expect(d.held(d.one) == 3)
        // Released elsewhere while something waits: it does not come after that.
        c.choose(1.4, for: d.one.id); c.choose(1.1, for: d.one.id); d.apps.release(d.one.id); d.time.go(1); await d.wait()
        #expect(d.held(d.one) == nil && !c.canReset(d.one.id)); c.reset(d.one.id); await d.wait(); #expect(d.held(d.one) == nil)
        d.time.go(1); c.choose(1.4, for: d.one.id); c.choose(1.1, for: d.one.id); d.apps.releaseAllBudgets(); d.time.go(1); await d.wait(); #expect(d.held(d.one) == nil)
    }
    @Test func whatIsTypedInTheEditorStays() async {
        let d = Desk(), c = d.card
        await d.inspector(d.one, 2); d.apps.select(d.one.id); d.apps.draft.cpuText = "3.3"; #expect(d.apps.isDirty)
        c.openNow(CardTarget(id: d.one.id, place: .window)); c.choose(1, for: d.one.id); await d.wait()
        #expect(d.apps.draft.cpuText == "3.3" && d.apps.isDirty); c.noLimit(d.one.id); await d.wait(); #expect(d.apps.draft.cpuText == "3.3")
        c.reset(d.one.id); await d.wait(); d.time.go(1); c.choose(1, for: d.one.id); await d.wait()
        d.apps.cancelEdit(); #expect(d.apps.draft.cpuText == "1", "Cancel goes back to what is in force")
    }
    @Test func aRefusalASilentHelperAndALateAnswer() async {
        let d = Desk(), c = d.card
        await d.inspector(d.one, 2); c.openNow(d.menu(d.one))
        d.helper.refuse = "Not now."; c.choose(1, for: d.one.id); await d.wait()
        #expect(c.state(d.one.id) == .failed("Not now.") && d.cores(d.one) == 2 && d.held(d.one) == 2)
        d.helper.refuse = nil; d.time.go(1); c.choose(1.5, for: d.one.id); await d.wait(); #expect(c.state(d.one.id) == .accepted && d.held(d.one) == 1.5)
        c.reset(d.one.id); await d.wait(); #expect(d.held(d.one) == 2)
        // Two answers that come late, the older one last: the newest choice counts.
        d.time.go(1); d.helper.holdBack = true
        c.choose(1.2, for: d.one.id); d.time.go(0.2); c.choose(0.9, for: d.one.id); let late = d.helper.late; #expect(late.count == 2 && c.state(d.one.id) == .pending)
        late[1](); late[0](); d.helper.holdBack = false; #expect(c.state(d.one.id) == .accepted && c.budget(d.one.id) == 0.9)
        // The Mac's own limit is tighter.
        let id = d.apps.managed[d.one.id]!.rule!.id; d.helper.states[id] = .limitedByMac; d.apps.tick(); d.apps.tick(); d.apps.tick(); await d.wait()
        #expect(c.state(d.one.id) == .limitedByMac(nil))
        d.helper.deaf = true; d.time.go(1); c.choose(0.5, for: d.one.id); await d.wait()
        if case .failed = c.state(d.one.id) {} else { Issue.record("\(c.state(d.one.id))") }
        #expect(!c.canReset(d.one.id), "the budget is over, so there is nothing to go back to")
    }
    /// The number of an app that quit belongs to a new one: nothing waiting for the old one reaches it.
    @Test func aCopyAndAReusedNumberStayUntouched() async {
        let d = Desk(), c = d.card
        // Three cores: a build machine may have no more, and a budget above that is refused.
        await d.inspector(d.copy, 3); c.openNow(d.menu(d.one)); c.choose(1, for: d.one.id); await d.wait(); #expect(d.held(d.copy) == 3)
        c.choose(0.7, for: d.one.id); #expect(d.time.pending > 0); let sent = d.helper.sent.count
        d.gone.insert(d.one.id)
        let again = Desk.item(d.one.id.pid, "Kettle", "test.kettle", start: 99); d.apps.pretend([again, d.copy, d.other])
        d.time.go(1); await d.wait()
        #expect(d.helper.sent.count == sent && d.held(again) == nil && d.held(d.copy) == 3)
        c.choose(0.5, for: d.one.id); c.reset(d.one.id); c.noLimit(d.one.id); d.time.go(1); await d.wait(); #expect(d.helper.sent.count == sent)
        #expect(c.budget(again.id) == nil && !c.canReset(again.id))
    }
    @Test func protectedAppsAndAMissingHelperTakeNothing() async {
        let d = Desk(), c = d.card
        var locked = d.other; locked.lock = "A part of macOS."; d.apps.pretend([d.one, locked])
        c.openNow(d.menu(locked)); #expect(c.isOpen && c.cpuBlock(locked) == "A part of macOS."); c.choose(1, for: locked.id); d.time.go(1)
        d.model.helperReachable = false; #expect(c.cpuBlock(d.one) != nil); c.choose(1, for: d.one.id); d.time.go(1); await d.wait()
        #expect(d.helper.sent.isEmpty && d.cores(d.one) == nil)
    }
    @Test func afterQuittingNothingGoesOut() async {
        let d = Desk(), c = d.card
        c.openNow(d.menu(d.one)); c.choose(1, for: d.one.id); c.choose(0.6, for: d.one.id); await d.wait(); let sent = d.helper.sent.count
        c.quitting(); d.time.go(5); c.choose(0.4, for: d.one.id); c.reset(d.one.id); c.enter(d.menu(d.one)); d.time.go(5); await d.wait()
        #expect(d.helper.sent.count == sent && !c.isOpen)
    }

    // MARK: saving

    @Test func savingKeepsTheRest() async throws {
        let d = Desk(), c = d.card, alert = MemoryAlertRule(threshold: .bytes(5_000_000_000))
        // A saved alert with a time and "Use at launch" from before.
        d.apps.select(d.one.id); d.apps.draft = AppDraft(budget: nil, alert: alert, seconds: 3600); d.apps.save(d.one); d.apps.setAutomatic("test.loom", true); d.apps.select(nil)
        await d.inspector(d.one, 2); c.openNow(d.menu(d.one)); c.choose(1, for: d.one.id); #expect(!c.canSave(d.one), "not before the helper took it")
        await d.wait(); #expect(c.canSave(d.one)); c.save(d.one)
        let s = try #require(d.apps.saved["test.loom"])
        #expect(s.budget?.cores(logicalCPUs: d.n) == 1 && s.alert == alert && s.seconds == 3600 && s.automatic && s.requirement == "signed")
        #expect(!c.canReset(d.one.id) && !c.canSave(d.one)); c.reset(d.one.id); await d.wait(); #expect(d.held(d.one) == 1, "the saved value is what it goes back to")
        c.choose(0.6, for: d.one.id); await d.wait(); c.reset(d.one.id); await d.wait(); #expect(d.held(d.one) == 1)
        let kept = String(decoding: try #require(UserDefaults.standard.data(forKey: "apps.saved")), as: UTF8.self); #expect(!kept.contains("9001") && !kept.lowercased().contains("pid") && !kept.lowercased().contains("gpu"))
        #expect(d.apps.managed[d.one.id]?.alert == nil, "no alert is switched on")
    }
    @Test func savingDoesNotSwitchUseAtLaunchOn() async throws {
        let d = Desk(), c = d.card
        c.openNow(d.menu(d.one)); c.choose(1, for: d.one.id); await d.wait(); c.save(d.one); #expect(d.apps.saved["test.loom"]?.automatic == false)
        d.apps.setAutomatic("test.loom", true); #expect(d.apps.saved["test.loom"]?.automatic == true)
        // An app that cannot be recognised for sure keeps the value and never gets it by itself.
        d.apps.requirementOf = { _ in nil }; c.openNow(d.menu(d.other)); d.time.go(1); c.choose(1, for: d.other.id); await d.wait(); c.save(d.other)
        d.apps.setAutomatic("test.kiln", true); #expect(d.apps.saved["test.kiln"]?.budget != nil && d.apps.saved["test.kiln"]?.automatic == false)
    }

    @Test func itSaysWhatIsTemporaryAndWhatIsSaved() async {
        let d = Desk(), c = d.card
        c.openNow(d.menu(d.one)); #expect(c.kept(d.one) == nil, "no budget, no tag")
        c.choose(1, for: d.one.id); await d.wait(); #expect(c.kept(d.one) == .temporary)
        c.save(d.one); #expect(c.kept(d.one) == .saved && c.kept(d.other) == nil)
        d.time.go(1); c.choose(0.6, for: d.one.id); await d.wait(); #expect(c.kept(d.one) == .temporary, "moved away from the saved one")
        c.reset(d.one.id); await d.wait(); #expect(c.kept(d.one) == .saved)
    }

    // MARK: a profile for the app

    @Test func aProfileIsOnlyWrittenDown() async throws {
        let d = Desk(allowGPU: true), c = d.card, p = d.model.profiles
        await limiting(d); d.model.setGPU(60); await d.wait(0.5); let sent = d.configsNow, before = p.settings.profiles.count
        #expect(c.profile(for: d.one) == nil && c.canMakeProfile(d.one)); c.makeProfile(d.one); c.makeProfile(d.one); await d.wait(0.5)
        let made = try #require(c.profile(for: d.one))
        #expect(p.settings.profiles.count == before + 1 && made.name == "Loom" && made.frontApp == "test.loom" && made.cpu == 70 && made.gpu == 60)
        #expect(d.configsNow == sent && p.current == nil && !p.settings.automatic && p.settings.automaticGPU != true, "nothing is put on or switched on")
        #expect(!c.canMakeProfile(d.copy) && c.canMakeProfile(d.other), "one for each app, not for each copy")
        d.model.setEnabled(false); await d.wait(0.5); c.makeProfile(d.other); #expect(c.profile(for: d.other)?.cpu == 100 && c.profile(for: d.other)?.gpu == 100, "nothing is limited, so nothing is written down as a limit")
        #expect(!c.canMakeProfile(Desk.item(9009, "Nameless", "")))
    }

    // MARK: the GPU limit of the whole Mac

    private func limiting(_ d: Desk) async { await d.wait(0.2); d.model.setCPU(70); d.model.setEnabled(true); await d.wait(0.5); d.model.refreshStatus(); await d.wait(); #expect(d.card.gpuBlock(for: nil) == nil, "\(String(describing: d.card.gpuBlock(for: nil)))") }

    @Test func theGPUMovesOnlyWhenAskedFor() async {
        let d = Desk(allowGPU: true), c = d.card, m = d.model
        await limiting(d); let first = d.configsNow
        c.enter(d.menu(d.one)); d.time.go(2); c.choose(1, for: d.one.id); await d.wait(0.5); c.setGPU(50, for: d.one.id); await d.wait(0.5)
        #expect(d.configsNow == first && m.config.gpuLevel == 100, "pointing, a CPU budget and a level without the switch")
        c.wantGPU(true, for: d.one.id); await d.wait(0.5); #expect(d.configsNow == first && c.gpuShown(d.one.id))
        c.setGPU(50, for: d.one.id); await d.wait(0.5)
        #expect(d.helper.configs.last?.gpuLevel == 50 && d.helper.configs.last?.cpuLevel == 70 && m.config.cpuLevel == 70 && c.gpuHold?.before == 100)
        c.setGPU(30, for: d.one.id); c.close(); await d.wait(0.5); #expect(m.config.gpuLevel == 30, "it stays when the card closes")
        #expect(c.gpuBlock(for: d.other.id)?.why.contains("Loom") == true, "one app at a time")
        c.openNow(d.menu(d.one)); c.reset(d.one.id); await d.wait(0.5); #expect(m.config.gpuLevel == 100 && m.config.cpuLevel == 70 && c.gpuHold == nil && d.helper.configs.last?.gpuLevel == 100)
        #expect(d.apps.saved.isEmpty)
    }
    @Test func theQuestionComesFirst() async {
        let d = Desk(), c = d.card, m = d.model
        await limiting(d); let first = d.configsNow
        c.openNow(d.menu(d.one)); c.wantGPU(true, for: d.one.id); #expect(m.consentAsked == [.gpuPower] && !c.gpuShown(d.one.id)); c.setGPU(50, for: d.one.id)
        m.answerConsent(.gpuPower, allow: false); c.setGPU(50, for: d.one.id); await d.wait(0.5); #expect(!c.gpuShown(d.one.id) && d.configsNow == first)
        c.wantGPU(true, for: d.one.id); m.answerConsent(.gpuPower, allow: true); await d.wait(0.5); #expect(c.gpuShown(d.one.id) && d.configsNow == first)
        c.setGPU(50, for: d.one.id); await d.wait(0.5); #expect(m.config.gpuLevel == 50)
    }
    /// Somebody else moves the limit, then the app quits, and the other way round.
    @Test func itGivesBackOnlyWhatIsStillItsOwn() async {
        func start() async -> Desk { let d = Desk(allowGPU: true); await limiting(d); d.card.openNow(d.menu(d.one)); d.card.wantGPU(true, for: d.one.id); d.card.setGPU(50, for: d.one.id); await d.wait(0.5); return d }
        func quit(_ d: Desk) async { d.gone.insert(d.one.id); d.card.ended(pid: d.one.id.pid); await d.wait(0.5) }
        var d = await start(); d.model.setGPU(40); await d.wait(0.5); #expect(d.card.gpuHold == nil); await quit(d); #expect(d.model.config.gpuLevel == 40)
        d = await start(); await quit(d); #expect(d.model.config.gpuLevel == 100 && d.helper.configs.last?.gpuLevel == 100); d.model.setGPU(40); await d.wait(0.5); d.card.tick(); #expect(d.model.config.gpuLevel == 40)
        d = await start(); d.model.setEnabled(false); await d.wait(0.5); #expect(d.card.gpuHold == nil); let n = d.configsNow; await quit(d); #expect(d.configsNow == n, "off stays off")
        d = await start(); d.model.restoreEverything(); await d.wait(0.6); #expect(d.card.gpuHold == nil); let k = d.configsNow; d.card.reset(d.one.id); await quit(d); #expect(d.configsNow == k && !d.model.config.enabled)
        d = await start(); d.model.setGPU(40); d.model.setGPU(50); await d.wait(0.5); await quit(d); #expect(d.model.config.gpuLevel == 50, "moved away and back by hand it is the person’s")
        d = await start(); d.gone.insert(d.one.id); d.card.tick(); await d.wait(0.5); #expect(d.model.config.gpuLevel == 100, "found out by looking")
    }
    @Test func itSaysWhyItCannot() async {
        let d = Desk(allowGPU: true), c = d.card, m = d.model
        func why() -> QuickCard.GPUBlock? { c.gpuBlock(for: d.one.id) }
        func nothing(_ words: String, _ page: String?) async {
            let n = d.configsNow, level = m.config.gpuLevel, cpu = m.config.cpuLevel
            #expect(why()?.why.contains(words) == true && why()?.page == page, "\(words): \(String(describing: why()))")
            c.wantGPU(true, for: d.one.id); c.setGPU(50, for: d.one.id); await d.wait(0.45); #expect(d.configsNow == n && m.config.gpuLevel == level && m.config.cpuLevel == cpu)
        }
        c.openNow(d.menu(d.one)); await nothing("switched off", "limits")
        await limiting(d)
        m.config.linked = true; await nothing("linked", "limits"); m.config.linked = false
        m.optimizeOn = true; await nothing("Optimize", "optimize"); m.optimizeOn = false
        m.chip.hasGPUPowerCap = false; await nothing("no power limit", nil); m.chip.hasGPUPowerCap = true
        m.helperReachable = false; await nothing("not answering", "helper")
    }

    // MARK: the view

    @Test func whatTheCardSays() async {
        let d = Desk(allowGPU: true); await d.inspector(d.one, 0.4)
        func said() -> String { spoken(QuickCardView(apps: d.apps, card: d.card, id: d.one.id).environmentObject(d.model)).map { "\($0.label) \($0.value) \($0.said)" }.joined(separator: "\n") }
        let s = said()
        for w in ["Loom", "CPU now", "CPU budget", "0.4 cores", "GPU activity", "—", "GPU power · Entire Mac", "Affects all apps while Loom runs", "Reset", "Save CPU", "No limit", "Tight budgets", "Temporary", "Make a profile…"] { #expect(s.contains(w), "\(w) in \(s)") }
        #expect(!s.contains("GPU limit "), "no slider before it is asked for")
    }
    @Test(.enabled(if: folder != nil)) func pictures() async {
        let d = Desk(allowGPU: true); await limiting(d); await d.inspector(d.one, 1.5); d.card.openNow(d.menu(d.one)); d.card.wantGPU(true, for: d.one.id); d.card.setGPU(60, for: d.one.id); d.card.choose(0.8, for: d.one.id); await d.wait(0.5); d.card.save(d.one)
        for dark in [true, false] { picture(QuickCardView(apps: d.apps, card: d.card, id: d.one.id).environmentObject(d.model), "card-\(dark ? "dark" : "light")", width: 330, dark: dark, pointer: .away) }
        let e = Desk(); picture(QuickCardView(apps: e.apps, card: e.card, id: e.other.id).environmentObject(e.model), "card-plain", width: 330, dark: true, pointer: .away)
        picture(AppsSection(apps: d.apps).appAccessibility(.standard).padding(12), "apps-rows", width: 360, dark: true, pointer: .away)
    }
    @Test func itFitsEveryScreenAndTextSize() async {
        let d = Desk(allowGPU: true); await limiting(d); await d.inspector(d.one, 0.4)
        for size in TextSize.allCases {
            d.model.textSize = size
            let room = CGSize(width: 1280 - 48, height: 560)
            let host = NSHostingView(rootView: QuickCardView(apps: d.apps, card: d.card, id: d.one.id, room: room).environmentObject(d.model))
            #expect(host.fittingSize.width <= room.width && host.fittingSize.height <= room.height && host.fittingSize.width >= 300, "\(size): \(host.fittingSize)")
        }
        d.model.textSize = .standard
    }
} }

@MainActor @Suite struct QuickCardMapping {
    /// Tenths of a core, all the way, and the same place for the same budget.
    @Test(arguments: [4, 10, 16, 32]) func tenthsOfACore(n: Int) {
        for k in 1...(n * 10) { let c = Double(k) / 10; #expect(abs(QuickCard.cores(QuickCard.place(c, n), n) - c) < 1e-9) }
        #expect(QuickCard.cores(0, n) == 0.1 && QuickCard.cores(1, n) == Double(n) && QuickCard.snapped(-3, n) == 0.1 && QuickCard.snapped(500, n) == Double(n))
    }
    @Test func theSignsRestAtThirtyPercent() {
        #expect(RunningAppSign.resting == 0.3 && RunningAppSign.entry == 0.16 && RunningAppSign.grown == 1.05 && QuickCard.wait == 2 && QuickCard.crossing == 0.3)
        #expect(RunningAppSign.strength(lit: false, strong: false) == 0.3 && RunningAppSign.strength(lit: true, strong: false) == 1 && RunningAppSign.strength(lit: false, strong: true) == 1 && RunningAppSign.strength(lit: false, strong: false, lively: false) == 1)
    }
}
