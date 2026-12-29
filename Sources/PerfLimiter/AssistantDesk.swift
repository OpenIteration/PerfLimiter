// AssistantDesk.swift: the one state of the assistant that the page in Settings, the row in the panel and ⌘K share. Off, it does nothing at
// all: no program, no model, no connection, no timer. On, it starts the model program of DENBOX AI when somebody opens the page or asks,
// and ends it again when nobody does. What the model writes can only become a card; the person's press is what changes something.
import AppKit
import Combine
import PerfLimiterCore

struct AssistantItem: Identifiable, Equatable {
    enum End: Equatable { case fine, stopped, cut, failed(AssistantFault) }
    let id = UUID()
    var role: AssistantTurn.Role, text: String, end = End.fine
    /// The card that belongs to this answer, and whether it is still folded because only a question was asked.
    var proposal: UUID?, folded = false
    /// Why something that looked like a proposal was not used.
    var refused: String?
    /// What the model was told about this Mac for this answer.
    var readings: [AssistantReading] = [], topics: Set<AssistantTopic> = []
    /// Measured by DENBOX AI: pieces of text per second, and how long the first one took here.
    var speed: Double?, first: Double?, model: String?
    init(role: AssistantTurn.Role, text: String, proposal: UUID? = nil, readings: [AssistantReading] = [], topics: Set<AssistantTopic> = [], model: String? = nil) {
        self.role = role; self.text = text; self.proposal = proposal; self.readings = readings; self.topics = topics; self.model = model
    }
}

/// The answer that is being written. Apart from the rest, so that a new word draws one bubble and not the page.
@MainActor final class AssistantLive: ObservableObject {
    enum Phase: Equatable { case idle, starting, waiting, loading, reading, writing }
    @Published fileprivate(set) var phase = Phase.idle
    @Published fileprivate(set) var text = ""
}
@MainActor final class AssistantDraft: ObservableObject { @Published var text = "" }

/// The figures of one moment, to be set beside later ones.
struct AssistantBaseline: Equatable { var at: Date, rows: [(name: String, value: Double, unit: String)]
    static func == (a: Self, b: Self) -> Bool { a.at == b.at }
}

struct AssistantPrefs: Codable, Equatable {
    /// Seconds a model stays in memory without a question.
    var keep = 120
    /// The most an answer may be long, in pieces of text.
    var length = 600
    /// Topics the assistant may propose changes for. It can always explain.
    var topics = Set(AssistantTopic.allCases.map(\.rawValue))
    /// Whether the names of running apps may be told to the model on this Mac.
    var names = true
    static let keeps = [0, 120, 600, 3600], lengths = [300, 600, 1200]
    var tidied: Self { var p = self; if !Self.keeps.contains(keep) { p.keep = 120 }; if !Self.lengths.contains(length) { p.length = 600 }; return p }
    var allowed: Set<AssistantTopic> { Set(topics.compactMap(AssistantTopic.init)) }
}

@MainActor final class AssistantDesk: ObservableObject {
    enum Engine: Equatable {
        case unknown, looking, missing, outdated(String), refused(String), setup
        /// DENBOX AI is there, and the person has not connected the two yet.
        case notConnected(String)
        /// Switched off in DENBOX AI, which only DENBOX AI can take back.
        case off
        case ready(String), failed(String)
    }
    enum Tab: String, CaseIterable { case chat = "Chat", models = "Models", permissions = "Permissions", usage = "Resource usage", preferences = "Preferences" }

    unowned let app: AppModel
    let hands: AssistantHands, live = AssistantLive(), draft = AssistantDraft()
    @Published var tab = Tab.chat
    @Published private(set) var on: Bool
    @Published private(set) var engine = Engine.unknown
    @Published private(set) var items: [AssistantItem] = []
    @Published private(set) var ledger: AssistantLedger
    @Published private(set) var models: [AssistantModel] = []
    @Published private(set) var downloads: [AssistantDownload] = []
    @Published private(set) var advices: [AssistantAdvice] = []
    @Published private(set) var advicesOnline = false
    @Published private(set) var finds: AssistantFinds?
    @Published private(set) var details: AssistantDetails?
    /// Room for a model in GB as DENBOX AI works it out, and free bytes on the disk.
    @Published private(set) var room: Double?
    @Published private(set) var free: Double?
    /// The progress of what runs: key of the model → last event.
    @Published private(set) var progress: [String: AssistantEvent] = [:]
    @Published private(set) var testing: String?
    /// A list, search or removal is under way; and what went wrong last, for the page it happened on.
    @Published private(set) var busy: String?
    @Published var problem: String?
    @Published private(set) var status: AssistantStatus?
    /// Set from the card that is being carried out: the step at work.
    @Published private(set) var step: Int?
    @Published var prefs: AssistantPrefs { didSet { if prefs != oldValue { save(prefs, "assistant.prefs") } } }
    @Published private(set) var chosen: String? { didSet { defaults.set(chosen, forKey: "assistant.model") } }
    @Published private(set) var later: [UUID: AssistantBaseline] = [:]
    private var baselines: [UUID: AssistantBaseline] = [:], ofProposal: [UUID: [UUID]] = [:]

    private let link: AssistantLink, defaults: UserDefaults, look: @Sendable (URL?) -> AssistantEngine.Found, tokens: AssistantToken
    private var place: AssistantEngine.Place?, looked: Task<Void, Never>?, answering: (id: String, task: Task<Void, Never>)?, watchers = 0, rest: Timer?, poll: Timer?, expiry: Timer?
    var now: () -> Date = Date.init
    /// Brings the page to the front.
    lazy var show: () -> Void = { [unowned app] in app.openSettings(tab: SettingsPage.assistant.rawValue) }

    init(app: AppModel, link: AssistantLink? = nil, defaults: UserDefaults = .standard, tokens: AssistantToken = .file, look: @escaping @Sendable (URL?) -> AssistantEngine.Found = { AssistantEngine.look(chosen: $0) }) {
        let link = link ?? AssistantLink()
        self.app = app; self.link = link; self.defaults = defaults; self.look = look; self.tokens = tokens
        hands = AssistantHands(app: app)
        on = defaults.bool(forKey: "assistant.on"); chosen = defaults.string(forKey: "assistant.model")
        func load<T: Decodable>(_ k: String, _ t: T.Type) -> T? { defaults.data(forKey: k).flatMap { try? JSONDecoder().decode(t, from: $0) } }
        prefs = (load("assistant.prefs", AssistantPrefs.self) ?? AssistantPrefs()).tidied
        ledger = AssistantLedger(records: load("assistant.kept", [AssistantRecord].self) ?? [])
        hands.modelBytes = { [weak self] in guard let self else { return nil }; return self.status?.memory ?? self.model?.need.map { $0 * 1_073_741_824 } }
        link.ended = { [weak self] f in self?.programEnded(f) }
    }
    private func save<T: Encodable>(_ v: T, _ key: String) { defaults.set(try? JSONEncoder().encode(v), forKey: key) }

    // MARK: on and off

    func set(on: Bool) {
        guard on != self.on else { return }
        self.on = on; defaults.set(on, forKey: "assistant.on")
        if on { if watchers > 0 { connectIfNeeded() } } else { quit(); items = []; ledger.cancelAll(); engine = .unknown; models = []; downloads = []; advices = []; finds = nil; details = nil; problem = nil }
        app.activityChanged()
    }
    /// The page is on screen, or went away.
    func watch(_ here: Bool) {
        watchers = max(0, watchers + (here ? 1 : -1))
        guard on else { return }
        if here { rest?.invalidate(); rest = nil; connectIfNeeded() } else { restSoon() }
        watchUsage()
    }
    /// Nobody looks and nothing runs: the model program ends after the time the person chose for the model.
    private func restSoon() {
        rest?.invalidate(); rest = nil
        guard watchers == 0, link.isOpen else { return }
        rest = Timer.scheduledTimer(withTimeInterval: Double(max(20, prefs.keep)), repeats: false) { [weak self] _ in MainActor.assumeIsolated {
            guard let self, self.watchers == 0 else { return }
            if self.link.isWorking { self.restSoon() } else { self.quit() }
        } }
    }
    /// Ends the program of DENBOX AI: the model leaves memory, and a download is paused with everything it has.
    func quit() {
        stopAnswer(); looked?.cancel(); looked = nil; rest?.invalidate(); rest = nil; poll?.invalidate(); poll = nil; expiry?.invalidate(); expiry = nil
        link.close(); status = nil; testing = nil; busy = nil; progress = [:]
        if case .ready = engine { engine = .unknown }
    }
    private func programEnded(_ f: AssistantFault) {
        status = nil; testing = nil; busy = nil; progress = [:]
        engine = f.code == "setup" ? .setup : .failed(f.text)
    }

    // MARK: DENBOX AI

    func connectIfNeeded() { switch engine { case .unknown, .failed, .missing, .setup, .outdated: connect(); default: break } }
    /// Looks for DENBOX AI, starts its model program and says hello. Nothing is installed, loaded or asked for by this.
    func connect() {
        guard on, looked == nil else { return }
        engine = .looking; problem = nil
        looked = Task { [weak self] in await self?.reach(); self?.looked = nil }
    }
    private func reach() async {
        let look = self.look, own = defaults.string(forKey: "assistant.app").map { URL(fileURLWithPath: $0) }
        let found = await Task.detached(priority: .userInitiated) { look(own) }.value
        guard on, !Task.isCancelled else { return }
        switch found {
        case .missing: engine = .missing
        case .outdated(let v): engine = .outdated(v)
        case .refused(let why): engine = .refused(why)
        case .setup: engine = .setup
        case .ready(let p):
            place = p
            do {
                try link.open(p)
                var hello: [String: Any] = ["app": "PerfLimiter", "version": Self.version, "protocols": [AssistantWire.version]]
                if let t = tokens.read() { hello["token"] = t }
                let h = try await link.ask(.hello, hello, as: AssistantHello.self)
                if h.off { engine = .off; link.close() } else if h.paired { engine = .ready(h.version); await refresh() } else { engine = .notConnected(h.version) }
            } catch { failed(error) }
        }
    }
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    private func failed(_ e: Error) {
        let f = e as? AssistantFault ?? AssistantFault("The model program of DENBOX AI could not be started.", code: "failed")
        guard f.code != "stopped" else { return }
        switch f.code { case "off": engine = .off; case "pair": engine = .notConnected(place?.version ?? ""); case "setup": engine = .setup; default: engine = .failed(f.text) }
    }
    /// The person pressed Connect: PerfLimiter may ask the models of DENBOX AI from now on.
    func pair() {
        guard case .notConnected(let v) = engine else { return }
        engine = .looking
        Task {
            do {
                let e = try await link.ask(.pair, ["approved": true], as: AssistantEnd.self)
                guard let t = e.token, tokens.write(t) else { throw AssistantFault("The permission could not be saved.", code: "failed") }
                engine = .ready(v); await refresh()
            } catch { failed(error) }
        }
    }
    func unpair() { Task { _ = try? await link.ask(.unpair); tokens.forget(); quit(); engine = .unknown } }
    func choose(app url: URL) { defaults.set(url.path, forKey: "assistant.app"); engine = .unknown; connect() }

    var isReady: Bool { if case .ready = engine { return true }; return false }
    /// The model of PerfLimiter: the chosen one, else one that is here and passed its test. The choice in DENBOX AI is only read.
    var model: AssistantModel? {
        if let c = chosen, let m = models.first(where: { $0.key == c }) { return m }
        let good = models.filter { $0.usable && $0.canPropose }
        return good.first { $0.denbox == true } ?? good.min { ($0.need ?? 1e9) < ($1.need ?? 1e9) }
    }
    /// The memory the GPU may use, where the person set a limit: a model has to fit under it.
    private var ceiling: [String: Any] { app.config.gpuMemoryMB.map { ["ceiling": $0] } ?? [:] }

    func refresh() async {
        guard isReady else { return }
        do {
            let m = try await link.ask(.models, ceiling, as: AssistantModels.self)
            models = m.models; downloads = m.downloads; room = m.room; free = m.free
            if advices.isEmpty { let a = try await link.ask(.recommend, ceiling, as: AssistantAdvices.self); advices = a.models; advicesOnline = false }
            if waits { waits = false; if cannotAsk == nil { send() } }
            await readStatus()
        } catch { told(error) }
    }
    private func told(_ e: Error) {
        guard let f = e as? AssistantFault, f.code != "stopped" else { return }
        if ["off", "pair"].contains(f.code) { failed(f) } else { problem = f.text }
    }
    /// One request that shows itself as busy and leaves its problem on the page.
    private func run(_ what: String, _ work: @escaping () async throws -> Void) {
        guard busy == nil else { return }
        busy = what; problem = nil
        Task { do { try await work() } catch { told(error) }; busy = nil }
    }

    // MARK: models

    func use(_ key: String) { chosen = key; problem = nil }
    /// Asks Hugging Face, after a press that says so.
    func lookUpAdvice() { run("advice") { [self] in let a = try await link.ask(.recommend, ceiling.merging(["online": true]) { a, _ in a }, as: AssistantAdvices.self); advices = a.models; advicesOnline = true; room = a.room; free = a.free } }
    func search(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return }
        run("search") { [self] in finds = try await link.ask(.search, ceiling.merging(["text": String(t.prefix(80)), "approved": true, "form": "both"]) { a, _ in a }, as: AssistantFinds.self) }
    }
    func closeSearch() { finds = nil; details = nil }
    func show(details repo: String) { run("details") { [self] in details = try await link.ask(.details, ceiling.merging(["repo": repo, "approved": true]) { a, _ in a }, as: AssistantDetails.self) } }

    /// Only from the Download button of a card that names the size, the licence and the place.
    func download(repo: String, variant: String? = nil) {
        var x = ceiling; x["repo"] = repo; x["approved"] = true; if let variant { x["variant"] = variant }
        fetch(.download, x, known: repo)
    }
    func resume(_ key: String) { fetch(.resume, ceiling.merging(["key": key, "approved": true]) { a, _ in a }, known: key) }
    var isDownloading: Bool { fetching }
    @Published private(set) var fetching = false
    private func fetch(_ op: AssistantOp, _ x: [String: Any], known: String) {
        guard !fetching else { problem = "One download at a time. Wait for the current one or pause it."; return }
        fetching = true; problem = nil; progress[known] = AssistantEvent(state: "DOWNLOADING"); details = nil
        Task {
            var key = known
            do {
                let e = try await link.ask(op, x, as: AssistantEnd.self) { [self] e in
                    if let k = e.key { if k != key { self.progress[key] = nil; key = k }; self.progress[k] = e; self.row(k, e) }
                }
                if let k = e.key, e.state == "INSTALLED" || e.state == "HERE" { progress[key] = nil; fetching = false; await refresh(); test(k); return }
            } catch { told(error) }
            progress[key] = nil; fetching = false; await refresh()
        }
    }
    private func row(_ k: String, _ e: AssistantEvent) {
        if let i = downloads.firstIndex(where: { $0.key == k }) { downloads[i].state = e.state ?? downloads[i].state; if let d = e.done { downloads[i].done = d }; if let t = e.total { downloads[i].size = t } }
        else { downloads.append(AssistantDownload(key: k, name: k, state: e.state ?? "DOWNLOADING", size: e.total, done: e.done)) }
    }
    func pause(_ key: String) { Task { do { _ = try await link.ask(.pause, ["key": key]) } catch { told(error) } } }
    func discard(_ key: String) { Task { do { _ = try await link.ask(.discard, ["key": key]) } catch { told(error) }; await refresh() } }
    /// The model has to answer on this Mac before it may be asked anything. The first one that passes becomes the one in use.
    func test(_ key: String) {
        guard testing == nil else { return }
        testing = key; problem = nil
        Task {
            do {
                let e = try await link.ask(.test, ["key": key], as: AssistantEnd.self) { [self] e in progress[key] = e }
                if e.ok != true { problem = "The test failed: \(e.why ?? "no usable answer")." } else if chosen == nil || !models.contains(where: { $0.key == chosen }) { chosen = key }
            } catch { told(error) }
            testing = nil; progress[key] = nil; await refresh()
        }
    }
    func importModel(_ url: URL) { run("import") { [self] in let e = try await link.ask(.import, ceiling.merging(["path": url.path]) { a, _ in a }, as: AssistantEnd.self); await refresh(); if let k = e.key { test(k) } } }
    func remove(_ key: String) { run("remove") { [self] in _ = try await link.ask(.remove, ["key": key, "approved": true]); if chosen == key { chosen = nil }; await refresh() } }
    func unload() { stopAnswer(); Task { _ = try? await link.ask(.unload); await readStatus() } }

    // MARK: what it costs

    func readStatus() async { guard isReady, link.isOpen else { return }; if let s = try? await link.ask(.status, as: AssistantStatus.self), s != status { status = s } }
    /// Only while the page with the figures is on screen.
    func watchUsage() {
        poll?.invalidate(); poll = nil
        guard on, watchers > 0, tab == .usage || tab == .chat, isReady else { return }
        poll = Timer.scheduledTimer(withTimeInterval: tab == .usage ? 2 : 10, repeats: true) { [weak self] _ in MainActor.assumeIsolated { guard let self else { return }; Task { await self.readStatus() } } }
    }

    // MARK: talking

    var isAnswering: Bool { answering != nil }
    /// Why a question cannot be asked now, with what helps.
    var cannotAsk: String? {
        if !on { return "The assistant is off." }
        switch engine {
        case .ready: break
        case .unknown, .looking: return "Looking for DENBOX AI…"
        default: return "The assistant is not connected to DENBOX AI."
        }
        guard let m = model else { return models.isEmpty ? "No model is on this Mac yet." : "Choose a model first." }
        if !m.usable { return m.why ?? "This model cannot be used now." }
        if !m.isTested { return "“\(m.name)” has not been tested on this Mac yet." }
        return nil
    }
    func clear() { stopAnswer(); items = []; ledger.cancelAll(); baselines = [:]; later = [:] }

    func send(_ typed: String? = nil) {
        let q = (typed ?? draft.text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard on, !q.isEmpty, answering == nil, !ledger.isApplying else { return }
        // Taking back needs no model: PerfLimiter knows what was changed.
        if let c = AssistantCommand.read(q) {
            draft.text = ""; items.append(AssistantItem(role: .user, text: q)); offerUndo(all: c == .undoAll); return
        }
        ledger.expire(now: now())
        if AssistantIntent.goesAhead(q), let p = ledger.open.last, let i = items.lastIndex(where: { $0.proposal == p.id }) {
            // The card moves down to the answer, so that one press is left.
            items[i].proposal = nil; draft.text = ""; items.append(AssistantItem(role: .user, text: q))
            items.append(AssistantItem(role: .assistant, text: "Here it is, with the values of this Mac. Press Apply Changes to do it.", proposal: p.id)); return
        }
        guard cannotAsk == nil, let m = model else { return }
        if hands.thermal() == .critical { problem = "macOS reports that the Mac is much too hot. A model would heat it further, so it is not asked now."; return }
        draft.text = ""; problem = nil
        let id = link.next(), before = items.filter { $0.end == .fine || $0.end == .cut || $0.end == .stopped }.map { AssistantTurn($0.role, $0.role == .user ? $0.text : said($0)) }
        items.append(AssistantItem(role: .user, text: q))
        live.text = ""; live.phase = .starting
        let task = Task { [weak self] in await self?.answer(q, before: before, model: m, id: id); return () }
        answering = (id, task); objectWillChange.send()
    }
    /// What the model reads of its own earlier answer: its words, and what became of the card, so that "do it" and "why not" make sense.
    private func said(_ i: AssistantItem) -> String {
        guard let p = i.proposal.flatMap(ledger.proposal) else { return i.text }
        let what = p.steps.flatMap(\.changes).map(\.words).joined(separator: "; ")
        switch p.state {
        case .open: return i.text + "\n(Proposed, not decided by the user yet: \(what))"
        case .applying: return i.text + "\n(Being applied: \(what))"
        case .cancelled, .expired: return i.text + "\n(The user did not apply it.)"
        case .ended: return i.text + "\n(Result, read back by PerfLimiter: " + p.outcomes.map(\.words).joined(separator: " ") + ")"
        }
    }
    private func answer(_ q: String, before: [AssistantTurn], model m: AssistantModel, id: String) async {
        let began = Date(), asked = [before.last { $0.role == .user }?.text, q].compactMap { $0 }
        let names = prefs.names ? app.apps.items.filter { !$0.background }.map(\.name) : []
        let topics = AssistantPrompt.topics(asked, apps: names)
        // The readings of now, before the model itself uses the Mac.
        if topics.contains(.battery) { await app.chargeLimit.look() }
        if topics.contains(.apps) { await app.apps.lookTwice() }
        let base = baseline()
        var f = hands.facts(topics: topics, allowed: prefs.allowed, namesApps: prefs.names, model: "\(AssistantPrompt.quoted(m.name)), about \(String(format: "%.1f", m.need ?? 0)) GB", now: now())
        f.active = ledger.active.map { "\($0.title): \($0.words)" }
        let system = AssistantPrompt.system(f, topics: topics, mayPropose: m.canPropose)
        let messages = AssistantPrompt.messages(system: system, before: before, question: q).map { ["role": $0.role, "content": $0.content] }
        let hot = hands.thermal() == .serious
        var x: [String: Any] = [:]; x["key"] = m.key; x["messages"] = messages; x["keep"] = prefs.keep; x["limit"] = hot ? min(300, prefs.length) : prefs.length
        var raw = "", first: Double?, shown = Date.distantPast
        var item = AssistantItem(role: .assistant, text: "", readings: f.readings, topics: topics, model: m.name)
        do {
            guard !Task.isCancelled else { throw AssistantFault("", code: "stopped") }
            let e = try await link.ask(.chat, x, as: AssistantEnd.self, id: id) { [weak self] e in
                guard let self, self.answering?.id == id else { return }
                if let t = e.text {
                    if first == nil { first = Date().timeIntervalSince(began) }
                    raw += t
                    // Twelve times a second is as smooth as it needs to be, however fast the model is.
                    if Date().timeIntervalSince(shown) > 0.08 { shown = Date(); self.live.text = AssistantReader.visible(raw); if self.live.phase != .writing { self.live.phase = .writing } }
                } else if let s = e.state { self.live.phase = ["waiting": .waiting, "loading": .loading, "reading": .reading][s] ?? self.live.phase }
            }
            let whole = e.text.flatMap { $0.isEmpty ? nil : $0 } ?? raw
            item.speed = e.speed; item.first = first
            if e.stopped == true { item.text = AssistantReader.visible(raw); item.end = .stopped }
            else {
                let r = AssistantReader.read(whole)
                item.text = r.text; item.refused = r.refused; if e.cut == true { item.end = .cut }
                if !r.actions.isEmpty { await take(r.actions, for: &item, question: q, base: base) }
                if item.text.isEmpty, item.proposal == nil, item.refused == nil { item.end = .failed(AssistantFault("The model gave no answer. Ask again, or try another model.", code: "model")) }
            }
        } catch {
            let f = error as? AssistantFault ?? AssistantFault("The answer could not be read.", code: "failed")
            item.text = AssistantReader.visible(raw); item.end = f.code == "stopped" ? .stopped : .failed(f)
            if ["off", "pair"].contains(f.code) { failed(f) }
        }
        guard answering?.id == id else { return }
        if on, !(item.text.isEmpty && item.end == .stopped) { items.append(item); if case .fine = item.end { say(item.text) } }
        answering = nil; live.phase = .idle; live.text = ""
        await readStatus()
    }
    /// A checked wish of the model becomes a card. Topics that are switched off never do.
    private func take(_ actions: [AssistantAction], for item: inout AssistantItem, question q: String, base: AssistantBaseline) async {
        let may = actions.filter { prefs.allowed.contains($0.entry.topic) }
        guard model?.canPropose == true, !may.isEmpty else { item.refused = "You switched proposals for this off (Permissions)."; return }
        // The number the person wrote counts, and not one the model put in its place. Two levels of one sentence are told apart by the model.
        var notes: [String] = [], held: [AssistantAction] = []
        let fans = app.sample.fanRPM.max(), names = app.apps.items.filter { !$0.background }.map(\.name)
        for a in may {
            let h = may.count == 1 ? AssistantIntent.holding(a, to: q) : (a, nil); if let n = h.1 { notes.append(n) }
            guard let b = h.0 else { continue }; let s = AssistantIntent.sensible(b, for: q, fansNow: fans); if let n = s.note { notes.append(n) }
            if let c = s.action { held.append(c); if let n = AssistantIntent.wholeMac(c, for: q, apps: names) { notes.append(n) } }
        }
        var p = held.isEmpty ? AssistantProposal(steps: [], madeAt: now()) : await hands.propose(held, now: now())
        p.refused += notes
        if may.count < actions.count { p.refused.append("Something else was proposed that you switched off under Permissions.") }
        put(p, base: base); item.proposal = p.id; item.folded = AssistantIntent.onlyAsks(q)
    }
    private func put(_ p: AssistantProposal, base: AssistantBaseline? = nil) {
        ledger.add(p); if let base { baselines[p.id] = base }
        expiry?.invalidate()
        expiry = Timer.scheduledTimer(withTimeInterval: AssistantProposal.goodFor + 1, repeats: false) { [weak self] _ in MainActor.assumeIsolated { guard let self else { return }; self.ledger.expire(now: self.now()) } }
    }
    func stopAnswer() {
        guard let a = answering else { return }
        if live.phase == .starting || live.phase == .idle { a.task.cancel() }
        Task { _ = try? await link.ask(.cancel, ["what": a.id]) }
    }
    func again() { if let last = items.last(where: { $0.role == .user })?.text { send(last) } }

    // MARK: cards

    func unfold(_ item: UUID) { if let i = items.firstIndex(where: { $0.id == item }) { items[i].folded = false } }
    func cancel(_ id: UUID) { ledger.cancel(id) }
    /// Other values, chosen by hand on the card: a new card, looked at like the first one.
    func revise(_ id: UUID, _ actions: [AssistantAction]) {
        guard let old = ledger.proposal(id), old.state == .open || old.state == .expired else { return }
        Task { let p = await hands.propose(actions, now: now()); put(p, base: baselines[id]); if let i = items.firstIndex(where: { $0.proposal == id }) { items[i].proposal = p.id; items[i].folded = false } }
    }
    /// Apply Changes was pressed. A card is carried out once, step by step, and each step is looked at again right before.
    func approve(_ id: UUID) {
        // An undocumented control asks its own question first. The card stays open meanwhile.
        if let c = ledger.proposal(id)?.steps.compactMap(\.asks).first(where: { !app.consent.allows($0) }) { _ = app.mayUse(c); return }
        guard on, !app.checking, let p = ledger.take(id, now: now()) else { return }
        baselines[id] = baselines[id] ?? baseline()
        Task {
            var out: [AssistantOutcome] = [], made: [UUID] = []
            for (n, s) in p.steps.enumerated() {
                step = n
                if let r = p.undoes.indices.contains(n) ? p.undoes[n] : nil {
                    let o = await hands.undo(s); out.append(o); ledger.mark(r, o.isFailure ? .undoFailed : .undone)
                } else {
                    let (o, after) = await hands.perform(s); out.append(o)
                    if let after, !same(after, s.before) { let r = AssistantRecord(at: now(), title: s.title, words: s.changes.map(\.words).joined(separator: "; "), before: s.before, after: after); ledger.note(r); made.append(r.id) }
                }
            }
            step = nil; ofProposal[id] = made; ledger.finish(id, out); save(ledger.kept, "assistant.kept")
            app.logEvent(.mode, (p.undoes.isEmpty ? "The assistant’s proposal was applied: " : "Changes of the assistant were taken back: ") + p.steps.map(\.title).joined(separator: ", ") + (out.contains(where: \.isFailure) ? ". Not everything worked." : "."))
            say(out.map(\.words).joined(separator: " "))
        }
    }
    private func same(_ a: AssistantSetting, _ b: AssistantSetting) -> Bool { AssistantUndo.same(a, b) }

    /// The changes that are still there, the newest first.
    var active: [AssistantRecord] { ledger.active }
    func records(of p: UUID) -> [AssistantRecord] { let ids = ofProposal[p] ?? []; return ledger.active.filter { ids.contains($0.id) } }
    /// The changes made with the last card.
    private var last: [AssistantRecord] {
        guard let r = ledger.active.first else { return [] }
        return ofProposal.values.first { $0.contains(r.id) }.map { ids in ledger.active.filter { ids.contains($0.id) } } ?? [r]
    }
    /// From the Undo buttons: the press is the approval.
    func undo(_ r: [AssistantRecord]) { guard !ledger.isApplying else { return }; Task { let p = await undoCard(r); if !p.steps.isEmpty { approve(p.id) } } }
    func undoLast() { undo(last) }
    func undoAll() { undo(ledger.active) }
    /// From a written wish: a card, so that it is seen what goes back.
    private func offerUndo(all: Bool) { let r = all ? ledger.active : last; Task { _ = await undoCard(r) } }
    private func undoCard(_ r: [AssistantRecord]) async -> AssistantProposal {
        let p = await hands.undoing(r, now: now())
        // What somebody replaced since is no longer the assistant's.
        for x in r where !p.undoes.contains(x.id) { ledger.mark(x.id, .replaced) }
        save(ledger.kept, "assistant.kept")
        if !p.steps.isEmpty { put(p) } else { ledger.add(p) }
        let words = r.isEmpty ? "Nothing that was changed through the assistant is in force, so there is nothing to undo." : p.steps.isEmpty ? "There is nothing left to undo." : "This goes back to how it was:"
        items.append(AssistantItem(role: .assistant, text: words, proposal: r.isEmpty ? nil : p.id))
        return p
    }
    /// Restore everything gives the whole Mac back, the assistant's changes with it.
    func everythingRestored() { ledger.cancelAll() }

    // MARK: before and after

    private func baseline() -> AssistantBaseline {
        let s = app.sample; var r: [(String, Double, String)] = []
        guard s.totalCores > 0 else { return AssistantBaseline(at: now(), rows: []) }
        r.append(("CPU use", s.cpuUsage * 100, "%")); r.append(("GPU use", s.gpuUsage * 100, "%"))
        if s.socPowerW > 0 { r.append(("Chip power", s.socPowerW, "W")) }
        if s.systemPowerW > 0 { r.append(("Whole Mac", s.systemPowerW, "W")) }
        if s.socTempC > 0 { r.append(("Temperature", s.socTempC, "°C")) }
        if let f = s.fanRPM.max(), f > 0 { r.append(("Fastest fan", f, "rpm")) }
        return AssistantBaseline(at: s.date, rows: r.map { (name: $0.0, value: $0.1, unit: $0.2) })
    }
    func before(_ p: UUID) -> AssistantBaseline? { baselines[p] }
    /// The figures of now beside those from before the change. Only when it is asked for.
    func compare(_ p: UUID) { later[p] = baseline() }

    /// Opens the chat, with a question from the panel or ⌘K if there is one.
    func ask(_ text: String) { guard on else { return }; tab = .chat; show(); draft.text = text; if cannotAsk == nil { send() } else { waits = true } }
    /// A question from the panel that waits for DENBOX AI to be there. It is dropped as soon as it was edited or the wait ended otherwise.
    private var waits = false
}

/// The word DENBOX AI gave PerfLimiter with the permission. It lies in a file only this person can read.
struct AssistantToken {
    var read: () -> String?, write: (String) -> Bool, forget: () -> Void
    static let file: AssistantToken = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PerfLimiter/assistant-link")
        return AssistantToken(read: { (try? String(contentsOf: url, encoding: .utf8)).flatMap { $0.count <= 200 && !$0.isEmpty ? $0 : nil } },
                              write: { t in
                                  try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                                  try? FileManager.default.removeItem(at: url)
                                  return FileManager.default.createFile(atPath: url.path, contents: Data(t.utf8), attributes: [.posixPermissions: 0o600])
                              }, forget: { try? FileManager.default.removeItem(at: url) })
    }()
}
