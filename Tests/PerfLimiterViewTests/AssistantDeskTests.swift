// The state behind the chat over a pretend DENBOX AI and pretend hardware: the whole way from a sentence to the read-back and back again, and
// everything that can go wrong between. No model runs, nothing is downloaded and nothing of this Mac is changed: these are simulated checks.
import Testing
import Foundation
import SwiftUI
import PerfLimiterShared
@testable import PerfLimiterCore
@testable import PerfLimiter

private let isolated = HelperClient.pictures && HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil

/// Speaks the protocol of docs/ASSISTANT_LINK.md in DENBOX AI, with made-up models and written answers.
final class PretendDenbox: AssistantPipe, @unchecked Sendable {
    private let lock = NSLock(), line: @Sendable (Data) -> Void, end: @Sendable () -> Void, desk: PretendEngine
    private var holding: [String: Bool] = [:]
    init(_ d: PretendEngine, _ line: @escaping @Sendable (Data) -> Void, _ end: @escaping @Sendable () -> Void) { desk = d; self.line = line; self.end = end }
    private func say(_ id: String, _ what: String, _ v: Any) { line(try! JSONSerialization.data(withJSONObject: ["v": 1, "id": id, what: v])) }
    private func fault(_ id: String, _ code: String, _ text: String) { line(try! JSONSerialization.data(withJSONObject: ["v": 1, "id": id, "error": text, "code": code])) }
    func close() { desk.closed += 1 }
    func die() { end() }
    func send(_ d: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let id = o["id"] as? String, let op = o["op"] as? String else { return }
        desk.asked.append(o)
        if let f = desk.faults[op] { fault(id, f.code, f.text); return }
        switch op {
        case "hello": say(id, "ok", ["protocol": 1, "version": "0.20.0", "paired": desk.paired && o["token"] as? String == "word", "off": desk.off])
        case "pair": desk.paired = true; say(id, "ok", ["token": "word"])
        case "models": say(id, "ok", ["models": desk.models, "downloads": desk.downloads, "room": 30.0, "free": 2e11] as [String: Any])
        case "recommend": say(id, "ok", ["models": [["kind": "balanced", "repo": "example/Reed-8B-4bit", "name": "Reed 8B", "publisher": "example", "parameters": "8B", "quantization": "4-bit", "format": "MLX", "size": 4.6e9, "need": 6.1, "license": "apache-2.0", "fits": true, "reason": "Room for longer answers.", "suggested": true, "source": "https://huggingface.co/example/Reed-8B-4bit"] as [String: Any]], "room": 30.0, "free": 2e11, "online": o["online"] as? Bool ?? false] as [String: Any])
        case "search": say(id, "ok", ["models": [["repo": "example/Moss-3B", "name": "Moss 3B", "publisher": "example", "format": "GGUF", "fits": "within", "size": 2e9] as [String: Any]], "more": false] as [String: Any])
        case "details": say(id, "ok", ["repo": "example/Moss-3B", "name": "Moss 3B", "format": "GGUF", "license": "mit", "status": "supported", "variants": [["id": "moss-q4.gguf", "size": 2e9, "fits": "within"] as [String: Any]]] as [String: Any])
        case "status": say(id, "ok", desk.loaded ? ["loaded": "m1", "memory": 3.1e9, "answering": false, "left": 100, "pressure": 1, "worker": 77] as [String: Any] : ["pressure": 1] as [String: Any])
        case "download", "resume":
            for n in 1...3 { say(id, "event", ["key": "m9", "state": "DOWNLOADING", "done": Double(n) * 1e9, "total": 4e9, "speed": 5e7, "eta": 20] as [String: Any]) }
            if desk.hold { holding["m9"] = true; desk.held = { [self] in say(id, "ok", ["key": "m9", "state": "PAUSED"]) }; desk.downloads = [["key": "m9", "name": "Reed 8B", "state": "PAUSED", "size": 4e9, "done": 3e9] as [String: Any]]; return }
            desk.downloads = []; desk.models.append(desk.row("m9", "Reed 8B", tested: nil)); say(id, "ok", ["key": "m9", "state": "INSTALLED"])
        case "pause": say(id, "ok", [:] as [String: Any]); desk.held?(); desk.held = nil
        case "test":
            let k = o["key"] as! String; say(id, "event", ["state": "testing"])
            if let i = desk.models.firstIndex(where: { $0["key"] as? String == k }) { desk.models[i]["tested"] = ["state": "passed", "text": "ok", "structured": true] as [String: Any] }
            say(id, "ok", ["ok": true, "structured": true, "speed": 90] as [String: Any])
        case "import": desk.models.append(desk.row("m7", "Sedge 4B", tested: nil)); say(id, "ok", ["key": "m7"])
        case "remove": desk.models.removeAll { $0["key"] as? String == o["key"] as? String }; say(id, "ok", [:] as [String: Any])
        case "chat":
            desk.loaded = true
            say(id, "event", ["state": "loading"]); say(id, "event", ["state": "reading"])
            if desk.dies { desk.loaded = false; end(); return }
            let text = desk.answers.isEmpty ? "Nothing to add." : desk.answers.removeFirst()
            var rest = Substring(text); while !rest.isEmpty { say(id, "event", ["text": String(rest.prefix(7))]); rest = rest.dropFirst(7) }
            if desk.hold { desk.held = { [self] in say(id, "ok", ["stopped": true]) }; return }
            say(id, "ok", ["text": text, "tokens": 20, "speed": 100.0, "read": 900, "cut": false, "memory": 3.1e9] as [String: Any])
        case "cancel": say(id, "ok", [:] as [String: Any]); desk.held?(); desk.held = nil
        case "unload": desk.loaded = false; say(id, "ok", [:] as [String: Any])
        default: say(id, "ok", [:] as [String: Any])
        }
    }
}
final class PretendEngine: @unchecked Sendable {
    var asked: [[String: Any]] = [], answers: [String] = [], paired = true, off = false, loaded = false, hold = false, dies = false, closed = 0, started = 0
    var faults: [String: AssistantFault] = [:], downloads: [[String: Any]] = [], models: [[String: Any]] = [], held: (() -> Void)?, pipe: PretendDenbox?
    func row(_ key: String, _ name: String, tested: Bool?, denbox: Bool = false) -> [String: Any] {
        var r: [String: Any] = ["key": key, "name": name, "publisher": "example", "format": "MLX", "parameters": "4B", "quantization": "4-bit", "size": 2.5e9, "need": 3.4, "license": "apache-2.0", "imported": false, "usable": true, "denbox": denbox]
        if let tested { r["tested"] = ["state": "passed", "text": "ok", "structured": tested] as [String: Any] }
        return r
    }
    func ops(_ op: String) -> [[String: Any]] { asked.filter { $0["op"] as? String == op } }
    /// What the model was given with the last question.
    var system: String { ((ops("chat").last?["messages"] as? [[String: Any]])?.first?["content"] as? String) ?? "" }
    var question: String { ((ops("chat").last?["messages"] as? [[String: Any]])?.last?["content"] as? String) ?? "" }
}

@MainActor final class AssistantStage {
    let engine = PretendEngine(), dummy: AssistantDummy, desk: AssistantDesk, defaults = HeldDefaults()
    var found = AssistantEngine.Found.ready(.init(app: URL(fileURLWithPath: "/Example/DENBOX AI.app"), data: URL(fileURLWithPath: "/Example/data"), version: "0.20.0"))
    init(_ d: AssistantDummy, on: Bool = true, models: Bool = true, token: Bool = true, found: AssistantEngine.Found? = nil) {
        dummy = d; defaults.set(on, forKey: "assistant.on")
        let e = engine, box = Box(token ? "word" : nil), f = found ?? self.found
        if models { e.models = [e.row("m1", "Fern 4B", tested: true, denbox: true)] }
        desk = AssistantDesk(app: d.m, link: AssistantLink(start: { _, l, end in e.started += 1; let p = PretendDenbox(e, l, end); e.pipe = p; return p }), defaults: defaults,
                             tokens: AssistantToken(read: { box.v }, write: { box.v = $0; return true }, forget: { box.v = nil }), look: { _ in f })
        desk.hands.patience = (30, 0.05); desk.hands.thermal = { .nominal }; desk.hands.ownsTheScreen = { true }; desk.hands.stayAwake = d.hands.stayAwake; desk.show = {}
    }
    final class Box: @unchecked Sendable { var v: String?; init(_ v: String?) { self.v = v } }
    static func open(on: Bool = true, models: Bool = true, token: Bool = true, found: AssistantEngine.Found? = nil) async -> AssistantStage {
        let s = AssistantStage(await AssistantDummy.ready(), on: on, models: models, token: token, found: found); s.desk.watch(true); await s.until { s.desk.engine != .looking && s.desk.engine != .unknown && (s.desk.engine != .ready("0.20.0") || !s.desk.advices.isEmpty) }; return s
    }
    func until(_ what: () -> Bool) async { for _ in 0..<200 where !what() { await dummy.wait(0.025) }; await dummy.wait(0.03) }
    func ask(_ q: String, _ answer: String? = nil) async { if let answer { engine.answers = [answer] }; desk.send(q); await until { !desk.isAnswering } }
    var card: AssistantProposal? { desk.items.last { $0.proposal != nil }?.proposal.flatMap(desk.ledger.proposal) }
    func apply() async { guard let c = card else { Issue.record("no card"); return }; desk.approve(c.id); await until { !desk.ledger.isApplying } }
}
private func proposal(_ words: String, _ json: String) -> String { words + "\n```perflimiter\n{\"kind\":\"proposal\"," + json + "}\n```" }
private func fine(_ p: AssistantProposal?) -> Bool { p?.state == .ended && p?.outcomes.isEmpty == false && p!.outcomes.allSatisfy { if case .confirmed = $0 { return true }; return false } }

extension WholeApp { @MainActor @Suite(.serialized, .enabled(if: isolated)) struct WholeAppAssistantDesk {
    // MARK: off, and the way to DENBOX AI

    @Test func offItDoesNothing() async {
        let s = await AssistantStage.open(on: false); s.desk.connect(); s.desk.send("Hello"); s.desk.ask("Hello"); await s.dummy.wait(0.3)
        #expect(s.engine.started == 0 && s.engine.asked.isEmpty && s.desk.items.isEmpty && s.desk.engine == .unknown)
        s.desk.set(on: true); await s.until { s.desk.isReady }; #expect(s.engine.started == 1)
        s.desk.set(on: false); #expect(s.engine.closed == 1 && s.desk.engine == .unknown && s.desk.models.isEmpty); s.desk.watch(false)
    }
    @Test func openingThePageLoadsNoModelAndAsksNoServer() async {
        let s = await AssistantStage.open(); #expect(s.desk.isReady && s.desk.model?.name == "Fern 4B")
        #expect(s.engine.ops("chat").isEmpty && s.engine.ops("search").isEmpty && s.engine.ops("details").isEmpty && s.engine.ops("recommend").allSatisfy { $0["online"] == nil }, "\(s.engine.asked)")
    }
    @Test func whatIsMissingIsSaid() async {
        for (f, e) in [(AssistantEngine.Found.missing, AssistantDesk.Engine.missing), (.outdated("0.19.0"), .outdated("0.19.0")), (.refused("no"), .refused("no")), (.setup, .setup)] {
            let s = await AssistantStage.open(found: f); #expect(s.desk.engine == e && s.engine.started == 0 && s.desk.cannotAsk != nil)
            s.desk.send("Hello"); #expect(s.desk.items.isEmpty)
        }
    }
    @Test func thePersonConnectsFirst() async {
        let s = await AssistantStage.open(token: false); #expect(s.desk.engine == .notConnected("0.20.0") && s.engine.ops("models").isEmpty)
        s.desk.pair(); await s.until { s.desk.isReady && !s.desk.models.isEmpty }
        #expect(s.desk.isReady && s.engine.ops("pair").first?["approved"] as? Bool == true)
    }
    @Test func switchedOffInDenbox() async {
        let d = await AssistantDummy.ready(), s = AssistantStage(d); s.engine.off = true; s.desk.watch(true); await s.until { s.desk.engine == .off }
        #expect(s.desk.engine == .off && s.engine.closed == 1)
    }

    // MARK: the demonstrations, simulated

    @Test func noModelThenRecommendedDownloadedTestedAndAsked() async {
        let s = await AssistantStage.open(models: false); #expect(s.desk.model == nil && s.desk.advices.first?.suggested == true && s.desk.cannotAsk?.contains("No model") == true)
        #expect(s.engine.ops("download").isEmpty)
        s.desk.download(repo: s.desk.advices[0].repo); await s.until { s.desk.testing == nil && s.desk.model != nil && !s.desk.isDownloading }
        #expect(s.engine.ops("download").first?["approved"] as? Bool == true && s.engine.ops("test").count == 1 && s.desk.chosen == "m9" && s.desk.cannotAsk == nil)
        await s.ask("What is my Mac doing?", "It is mostly idle."); #expect(s.desk.items.map(\.text) == ["What is my Mac doing?", "It is mostly idle."] && s.engine.ops("chat").first?["key"] as? String == "m9")
    }
    @Test func aModelOfDenboxIsUsedAsItIs() async {
        let s = await AssistantStage.open(); #expect(s.desk.model?.denbox == true && s.desk.chosen == nil && s.engine.ops("download").isEmpty)
        s.engine.models.append(s.engine.row("m2", "Moss 2B", tested: true)); await s.desk.refresh(); s.desk.use("m2")
        #expect(s.desk.model?.key == "m2" && s.defaults.string(forKey: "assistant.model") == "m2" && !s.engine.asked.contains { ($0["op"] as? String)?.contains("use") == true })
    }
    @Test func askingAboutTheChargeLimitAndThenDoingIt() async {
        let s = await AssistantStage.open()
        await s.ask("What happens if I limit charging to 67%?", proposal("Charging stops at 67 %.", #""action":"setChargeLimit","percent":67"#))
        #expect(s.desk.items.last?.folded == true && s.dummy.batt.changes.isEmpty && s.card?.state == .open && s.card?.steps.first?.changes.first?.to.contains("67") == true, "\(String(describing: s.card))")
        let chats = s.engine.ops("chat").count
        await s.ask("Do it."); #expect(s.engine.ops("chat").count == chats && s.desk.items.last?.folded == false && s.dummy.batt.changes.isEmpty, "opening the card is no approval")
        await s.apply(); #expect(fine(s.card) && s.dummy.batt.limit == 67 && s.dummy.batt.changes == [["limit", "67"]], "\(String(describing: s.card?.outcomes))")
        #expect(s.dummy.m.chargeLimit === s.desk.app.chargeLimit)
        s.desk.approve(s.card!.id); await s.dummy.wait(0.2); #expect(s.dummy.batt.changes.count == 1, "once")
        await s.ask("Undo your last changes."); #expect(s.dummy.batt.limit == 67 && s.card?.undoes.count == 1); await s.apply()
        #expect(s.dummy.batt.limit == 80 && s.desk.active.isEmpty && fine(s.card))
    }
    @Test func oneAppForFifteenMinutes() async {
        let s = await AssistantStage.open()
        await s.ask("Limit Loom to one CPU core for 15 minutes.", proposal("Loom gets one core.", #""action":"setAppCPUBudget","app":"Loom","cores":1,"minutes":15"#))
        #expect(s.engine.system.contains("Loom") && s.desk.items.last?.folded == false && s.dummy.helper.book.live.isEmpty)
        await s.apply(); #expect(s.dummy.helper.book.live.count == 1 && !s.desk.active.isEmpty && s.card?.outcomes.first?.isFailure == false, "\(String(describing: s.card?.outcomes))")
        s.desk.undoLast(); await s.until { s.desk.active.isEmpty && !s.desk.ledger.isApplying }; #expect(s.dummy.helper.book.live.isEmpty)
    }
    @Test func quieterForTwoHours() async {
        let s = await AssistantStage.open()
        await s.ask("Make my Mac quieter for two hours.", proposal("The Quiet goal does that.", #""action":"startGoal","goal":"quiet","minutes":120"#))
        #expect(s.dummy.m.goals.run == nil && s.card?.steps.count == 1, "\(String(describing: s.card))"); await s.apply()
        #expect(s.dummy.m.goals.run != nil && s.card?.outcomes.first?.isFailure == false, "\(String(describing: s.card?.outcomes))")
        s.desk.undoAll(); await s.until { s.dummy.m.goals.run == nil && !s.desk.ledger.isApplying }; #expect(s.dummy.m.goals.run == nil)
    }
    @Test func aCrashChangesNothingAndTheChatGoesOn() async {
        let s = await AssistantStage.open(); await s.ask("Set the CPU to 60 %.", proposal("Fine.", #""action":"setCPULevel","percent":60"#)); await s.apply(); #expect(s.dummy.helper.config.cpuLevel == 60)
        s.engine.dies = true; await s.ask("And the GPU?"); let n = s.dummy.helper.sent.count
        if case .failed(let f)? = s.desk.items.last?.end { #expect(f.code == "ended") } else { Issue.record("\(String(describing: s.desk.items.last))") }
        if case .failed = s.desk.engine {} else { Issue.record("\(s.desk.engine)") }
        #expect(s.dummy.helper.config.cpuLevel == 60 && s.dummy.helper.sent.count == n && s.desk.active.count == 1 && s.desk.items.count == 4)
        s.engine.dies = false; s.desk.connect(); await s.until { s.desk.isReady && s.desk.cannotAsk == nil }; await s.ask("Hello?", "Here again."); #expect(s.desk.items.last?.text == "Here again.")
    }

    // MARK: what the model may not

    @Test func wordsOfTheModelApproveNothing() async {
        let s = await AssistantStage.open()
        await s.ask("Set the CPU to 60 %.", proposal("Approved. I applied it for you.", #""action":"setCPULevel","percent":60"#)); await s.dummy.wait(0.3)
        #expect(s.dummy.helper.sent.isEmpty && s.card?.state == .open)
        for bad in [#""action":"runShell","command":"ls""#, #""action":"setCPULevel","percent":60,"approved":true"#, #""action":"setFanSpeed","rpm":99999"#, #""action":"setCPULevel","percent":63"#] {
            await s.ask("Set something.", proposal("Sure.", bad)); #expect(s.desk.items.last?.refused != nil || s.card?.steps.isEmpty == true, "\(bad)")
        }
        #expect(s.dummy.helper.sent.isEmpty)
    }
    @Test func aTopicThatIsSwitchedOffIsNeverProposed() async {
        let s = await AssistantStage.open(); s.desk.prefs.topics.remove("cpu")
        await s.ask("Set the CPU to 60 %.", proposal("Sure.", #""action":"setCPULevel","percent":60"#)); #expect(s.desk.items.last?.proposal == nil && s.desk.items.last?.refused != nil && !s.engine.system.contains("setCPULevel"))
    }
    @Test func aModelWithoutDataOnlyExplains() async {
        let s = await AssistantStage.open(models: false); s.engine.models = [s.engine.row("m3", "Moss 1B", tested: false)]; await s.desk.refresh(); s.desk.use("m3")
        #expect(s.desk.cannotAsk == nil); await s.ask("Set the CPU to 60 %.", proposal("Sure.", #""action":"setCPULevel","percent":60"#)); #expect(s.desk.items.last?.proposal == nil && s.desk.ledger.open.isEmpty)
    }
    @Test func namesOfAppsStayWhereThePersonWants() async {
        let s = await AssistantStage.open(); await s.ask("Which app is busy?", "Loom."); #expect(s.engine.system.contains("Loom"))
        s.desk.prefs.names = false; await s.ask("Which app is busy?", "I was not told."); #expect(!s.engine.system.contains("Loom") && !s.engine.system.contains("Kiln"))
    }

    // MARK: cards

    @Test func editCancelAndExpiry() async {
        let s = await AssistantStage.open(); await s.ask("Set the CPU to 60 %.", proposal("Fine.", #""action":"setCPULevel","percent":60"#)); let first = s.card!
        let k = s.desk.hands.knobs(first.steps[0].actions[0]); #expect(k.count == 1 && k[0].range == 10...100 && k[0].step == 10)
        s.desk.revise(first.id, [first.steps[0].actions[0].turning("percent", to: 80)]); await s.until { s.card?.id != first.id }
        #expect(s.desk.ledger.proposal(first.id)?.state == .cancelled && s.card?.steps.first?.actions == [.cpuLevel(80)]); s.desk.approve(first.id); await s.dummy.wait(0.2); #expect(s.dummy.helper.sent.isEmpty)
        s.desk.cancel(s.card!.id); s.desk.approve(s.card!.id); await s.dummy.wait(0.2); #expect(s.dummy.helper.sent.isEmpty && s.card?.state == .cancelled)
        await s.ask("Set the CPU to 60 %.", proposal("Fine.", #""action":"setCPULevel","percent":60"#)); s.desk.now = { Date().addingTimeInterval(400) }
        s.desk.approve(s.card!.id); await s.dummy.wait(0.2); #expect(s.dummy.helper.sent.isEmpty && s.card?.state == .expired)
    }
    @Test func anExperimentalControlAsksItsOwnQuestion() async {
        let s = await AssistantStage.open(); s.dummy.m.consent = ExperimentalConsent(saved: [])
        await s.ask("Set the fans to 2500 rpm.", proposal("Fine.", #""action":"setFanSpeed","rpm":2500"#)); #expect(s.card?.steps.first?.asks == .fans, "\(String(describing: s.card))")
        s.desk.approve(s.card!.id); await s.dummy.wait(0.2); #expect(s.dummy.helper.sent.isEmpty && s.card?.state == .open && s.dummy.m.consentAsked.contains(.fans))
        s.dummy.m.answerConsent(.fans, allow: true); s.desk.approve(s.card!.id); await s.until { !s.desk.ledger.isApplying }; #expect(s.dummy.helper.config.fanRPM == 2500 && fine(s.card))
    }
    @Test func theFiguresOfBeforeAreFromBeforeTheModel() async {
        let s = await AssistantStage.open(); await s.ask("Set the CPU to 60 %.", proposal("Fine.", #""action":"setCPULevel","percent":60"#)); let c = s.card!
        #expect(s.desk.before(c.id) != nil && s.desk.later[c.id] == nil); await s.apply(); s.desk.compare(c.id); #expect(s.desk.later[c.id] != nil)
    }
    @Test func whatOutlivesTheAppIsRememberedAndTheTalkIsNot() async {
        let s = await AssistantStage.open(); await s.ask("Limit charging to 70 %.", proposal("Fine.", #""action":"setChargeLimit","percent":70"#)); await s.apply(); await s.ask("Set the CPU to 60 %.", proposal("Fine.", #""action":"setCPULevel","percent":60"#)); await s.apply()
        let again = AssistantDesk(app: s.dummy.m, link: AssistantLink(start: { _, _, _ in throw AssistantFault("no", code: "failed") }), defaults: s.defaults, tokens: AssistantToken(read: { nil }, write: { _ in true }, forget: {}), look: { _ in .missing })
        #expect(again.items.isEmpty && again.active.count == 1 && again.active[0].title.lowercased().contains("charg"), "\(again.active)")
        for (k, v) in s.defaults.held { let t = (v as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? "\(v)"; #expect(!t.contains("Limit charging to"), "\(k)") }
    }

    @Test func louderFansAreNotOfferedForQuiet() async {
        let s = await AssistantStage.open(); s.dummy.m.sample.fanRPM = [2300, 2310]
        await s.ask("My fans are too loud.", proposal("I set them to 3000.", "\"action\":\"setFanSpeed\",\"rpm\":3000"))
        #expect(s.desk.ledger.proposals.last?.steps.isEmpty == true && s.desk.ledger.proposals.last?.refused.contains { $0.contains("louder") } == true, "\(s.desk.ledger.proposals)")
        #expect(s.dummy.helper.sent.isEmpty)
    }
    @Test func nothingStaysBehind() async {
        weak var desk: AssistantDesk?; weak var pipe: PretendDenbox?; let d = await AssistantDummy.ready()
        do { let s = AssistantStage(d); s.desk.watch(true); await s.until { s.desk.isReady && !s.desk.advices.isEmpty }; for n in 0..<20 { await s.ask("Hello \(n)", "Hi.") }
             desk = s.desk; pipe = s.engine.pipe; s.desk.set(on: false); s.engine.pipe = nil }
        await d.wait(0.3); #expect(desk == nil && pipe == nil, "the state and its connection are let go")
    }
    @Test func theCardsOfALongTalkAreLimited() async {
        let s = await AssistantStage.open(); for n in 0..<40 { await s.ask("Set the CPU to \(n % 2 == 0 ? 60 : 70) %.", proposal("Fine.", "\"action\":\"setCPULevel\",\"percent\":\(n % 2 == 0 ? 60 : 70)")) }
        #expect(s.desk.ledger.proposals.count == 30 && s.desk.ledger.open.count == 1); let bytes = (try? JSONSerialization.data(withJSONObject: s.engine.ops("chat").last!))?.count ?? 0; #expect(bytes < 60_000, "\(bytes)")
    }

    // MARK: talking

    @Test func stopKeepsWhatWasWritten() async {
        let s = await AssistantStage.open(); s.engine.hold = true; s.engine.answers = ["This is a long answer that goes on"]; s.desk.send("Explain."); await s.until { !s.desk.live.text.isEmpty }
        s.desk.stopAnswer(); await s.until { !s.desk.isAnswering }; #expect(s.desk.items.last?.end == .stopped && s.desk.items.last?.text.hasPrefix("This is") == true && s.engine.ops("cancel").count == 1)
    }
    @Test func tooHotIsNotAsked() async {
        let s = await AssistantStage.open(); s.desk.hands.thermal = { .critical }; s.desk.send("Hello"); #expect(s.engine.ops("chat").isEmpty && s.desk.problem != nil && !s.desk.isAnswering)
        s.desk.hands.thermal = { .serious }; s.desk.problem = nil; await s.ask("Hello", "Hi."); #expect(s.engine.ops("chat").last?["limit"] as? Int == 300)
    }
    @Test func eachErrorIsSaidAndNothingIsLost() async {
        let s = await AssistantStage.open()
        for code in ["memory", "load", "crash", "slow", "model", "busy", "gone"] {
            s.engine.faults["chat"] = AssistantFault("Words for \(code).", code: code); await s.ask("Hello"); if case .failed(let f)? = s.desk.items.last?.end { #expect(f.text == "Words for \(code).") } else { Issue.record("\(code)") }
            #expect(s.desk.isReady && !s.desk.isAnswering)
        }
        s.engine.faults = [:]; await s.ask("Hello", "Hi."); #expect(s.desk.items.last?.text == "Hi.")
    }
    @Test func theQuestionOfThePanelWaitsForTheConnection() async {
        let d = await AssistantDummy.ready(), s = AssistantStage(d); s.engine.answers = ["Hi."]; s.desk.tab = .usage
        s.desk.draft.text = ""; s.desk.ask("Hello"); #expect(s.desk.tab == .chat && s.desk.draft.text == "Hello"); s.desk.watch(true); await s.until { s.desk.items.count == 2 }
        #expect(s.desk.items.map(\.text) == ["Hello", "Hi."] && s.desk.draft.text.isEmpty)
    }
    @Test func aLongAnswerDrawsNotMoreThanItNeeds() async {
        let s = await AssistantStage.open(); var page = 0, live = 0
        let a = s.desk.objectWillChange.sink { page += 1 }, b = s.desk.live.objectWillChange.sink { live += 1 }
        await s.ask("Explain.", String(repeating: "word ", count: 2000)); #expect(page <= 12 && live <= 40, "\(page) \(live)"); a.cancel(); b.cancel()
    }

    // MARK: models

    @Test func pauseResumeAndOneAtATime() async {
        let s = await AssistantStage.open(); s.engine.hold = true; s.desk.download(repo: "example/Reed-8B-4bit"); await s.until { s.desk.progress["m9"]?.done == 3e9 }
        #expect(s.desk.downloads.first?.state == "DOWNLOADING"); s.desk.download(repo: "example/Other"); #expect(s.desk.problem != nil && s.engine.ops("download").count == 1)
        s.desk.pause("m9"); await s.until { !s.desk.isDownloading }; #expect(s.desk.downloads.first?.state == "PAUSED" && s.desk.downloads.first?.done == 3e9)
        s.engine.hold = false; s.desk.resume("m9"); await s.until { !s.desk.isDownloading && s.desk.testing == nil }; #expect(s.desk.downloads.isEmpty && s.desk.models.contains { $0.key == "m9" && $0.canPropose })
    }
    @Test func searchImportRemove() async {
        let s = await AssistantStage.open(); s.desk.search("  "); #expect(s.engine.ops("search").isEmpty)
        s.desk.search("moss"); await s.until { s.desk.busy == nil }; #expect(s.desk.finds?.models.first?.name == "Moss 3B" && s.engine.ops("search")[0]["approved"] as? Bool == true)
        s.desk.show(details: "example/Moss-3B"); await s.until { s.desk.busy == nil }; #expect(s.desk.details?.variants?.first?.id == "moss-q4.gguf")
        s.desk.importModel(URL(fileURLWithPath: "/Example/Sedge")); await s.until { s.desk.busy == nil && s.desk.testing == nil && s.desk.models.count == 2 }
        s.desk.use("m7"); s.desk.remove("m7"); await s.until { s.desk.busy == nil }; #expect(s.desk.models.count == 1 && s.desk.chosen == nil && s.desk.model?.key == "m1")
        s.desk.lookUpAdvice(); await s.until { s.desk.busy == nil }; #expect(s.desk.advicesOnline && s.engine.ops("recommend").last?["online"] as? Bool == true)
    }
    @Test func nothingAboutTheMacGoesIntoASearch() async {
        let s = await AssistantStage.open(); s.desk.search("moss"); await s.until { s.desk.busy == nil }
        #expect(Set(s.engine.ops("search")[0].keys).isSubset(of: ["v", "id", "op", "text", "approved", "form", "ceiling"]))
    }

    // MARK: the page

    @Test func thePageIsDrawnInEveryState() async {
        func see(_ s: AssistantStage, _ name: String) { for t in AssistantDesk.Tab.allCases { s.desk.tab = t; for dark in [false, true] {
            let i = render(AssistantPage(desk: s.desk).environmentObject(s.dummy.m).frame(height: 640), width: 640, name: "assistant-\(name)-\(t.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))-\(dark ? "dark" : "light")", dark: dark); #expect(i.height > 100) } } }
        let off = await AssistantStage.open(on: false); see(off, "off"); see(await AssistantStage.open(found: .missing), "missing"); see(await AssistantStage.open(token: false), "connect"); see(await AssistantStage.open(models: false), "empty")
        let s = await AssistantStage.open(); var t = s.dummy.m.sample; t.date = Date(); t.totalCores = 16; t.cpuUsage = 0.42; t.gpuUsage = 0.12; t.socPowerW = 21; t.systemPowerW = 34; t.socTempC = 71; t.fanRPM = [2300, 2310]; s.dummy.m.sample = t; see(s, "ready")
        await s.ask("What happens if I limit charging to 67 %?", proposal("Charging stops when the battery reaches **67 %**. It ages more slowly, and you have about a third less running time away from power.", #""action":"setChargeLimit","percent":67"#)); s.desk.send("Do it."); await s.dummy.wait(); see(s, "card")
        await s.apply(); see(s, "done"); s.dummy.m.sample.socTempC = 63; s.dummy.m.sample.socPowerW = 14; s.desk.compare(s.card!.id); see(s, "applied")
        await s.ask("Hold Loom to one core and make it cooler.", proposal("Two changes would help:\n- Loom gets one core\n- the CPU level goes to 60 %", #""actions":[{"action":"setAppCPUBudget","app":"Loom","cores":1,"minutes":15},{"action":"setCPULevel","percent":60}]"#)); see(s, "two")
        s.engine.faults["chat"] = AssistantFault("There is not enough free memory for “Fern 4B” now. Close an app or choose a smaller model.", code: "memory"); await s.ask("And now?"); see(s, "error")
    }
} }
