// AssistantViews.swift: the chat of the assistant with its cards. A card shows exactly what would change, in the words of the other pages;
// Apply Changes on it is the only way from an answer to a control.
import SwiftUI
import AppKit
import PerfLimiterCore

private struct Small: View {
    let text: String, color: Color
    init(_ text: String, _ color: Color = Ink.muted) { self.text = text; self.color = color }
    var body: some View { Text(text).scaledFont(.caption).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }
}
/// A warning that says so without its colour, too.
private struct Careful: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Label { Text(text).foregroundStyle(Ink.warning) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(Ink.warning) }.scaledFont(.caption).fixedSize(horizontal: false, vertical: true)
    }
}

struct AssistantPage: View {
    @ObservedObject var desk: AssistantDesk
    var body: some View {
        VStack(spacing: 0) {
            if desk.on {
                Picker("Part of the assistant", selection: $desk.tab) { ForEach(AssistantDesk.Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16).padding(.vertical, 8)
                Divider()
                switch desk.tab {
                case .chat: AssistantChat(desk: desk)
                case .models: AssistantModelsPage(desk: desk)
                case .permissions: AssistantPermissionsPage(desk: desk)
                case .usage: AssistantUsagePage(desk: desk)
                case .preferences: AssistantPreferencesPage(desk: desk)
                }
            } else { AssistantIntro(desk: desk) }
        }
        .onAppear { desk.watch(true) }.onDisappear { desk.watch(false) }
        .onChange(of: desk.tab) { desk.watchUsage() }
        .onChange(of: desk.isReady) { desk.watchUsage() }
    }
}

private struct AssistantIntro: View {
    let desk: AssistantDesk
    var body: some View {
        Form {
            Section {
                Text("Ask in your own words what is going on in this Mac, and what would help.").scaledFont(.headline)
                Small("“Why is my Mac warm?”  “Make it quieter for two hours.”  “Hold Chrome to one core.” An AI model on this Mac answers from PerfLimiter’s own readings. When you want something changed you get a card with every value, now and proposed, and nothing happens before you press Apply Changes.")
                Button("Turn On the Assistant") { desk.set(on: true) }.controlSize(.large)
            }
            Section("Good to know") {
                Label("It runs on this Mac. Readings, questions and answers go to no server, and no account is needed.", systemImage: "lock")
                Label("The models come from DENBOX AI, a free app you install separately. PerfLimiter brings none itself.", systemImage: "shippingbox")
                Label("Off, as now, it does nothing at all: no model, no connection, nothing in the background.", systemImage: "powersleep")
                Label("Everything in PerfLimiter works without it.", systemImage: "checkmark")
            }
            .scaledFont(.callout)
        }
        .formStyle(.grouped)
    }
}

/// Where the connection to DENBOX AI stands, and the one button that helps.
struct AssistantEngineNote: View {
    @ObservedObject var desk: AssistantDesk
    var body: some View {
        switch desk.engine {
        case .ready: EmptyView()
        case .unknown, .looking: HStack(spacing: 8) { ProgressView().controlSize(.small); Small("Looking for DENBOX AI…") }
        case .missing: row("DENBOX AI is not in your Applications folder. It downloads and runs the models. PerfLimiter does not install it for you.") { website; choose; again }
        case .outdated(let v): row("DENBOX AI \(v) is here, but it does not know this assistant yet. Update it from its website, then come back.") { website; choose; again }
        case .refused(let why): row(why) { website; choose; again }
        case .setup: row("DENBOX AI was not opened yet. Open it once, so that it can set itself up.") { again }
        case .off: row("The connection was switched off in DENBOX AI. To allow it again: DENBOX AI, Preferences, Performance.") { again }
        case .failed(let why): row(why) { again }
        case .notConnected(let v):
            row("DENBOX AI \(v) is here. Connect, and PerfLimiter may ask its models. DENBOX AI gets the text of your questions with the readings, and never a control of this Mac. Its own chats and its chosen model stay as they are. You can end this in both apps.") {
                Button("Connect") { desk.pair() }
            }
        }
    }
    private func row<B: View>(_ text: String, @ViewBuilder buttons: () -> B) -> some View {
        VStack(alignment: .leading, spacing: 6) { Text(text).scaledFont(.callout).fixedSize(horizontal: false, vertical: true); HStack { buttons() }.controlSize(.small) }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var website: some View { Button("Open Its Website") { NSWorkspace.shared.open(AssistantEngine.website) }.help("Opens the page of DENBOX AI in your browser.") }
    private var again: some View { Button("Look Again") { desk.connect() } }
    private var choose: some View {
        Button("It Is Somewhere Else…") {
            let p = NSOpenPanel(); p.allowedContentTypes = [.application]; p.canChooseDirectories = false; p.message = "Choose DENBOX AI"
            if p.runModal() == .OK, let u = p.url { desk.choose(app: u) }
        }
    }
}

// MARK: chat

struct AssistantChat: View {
    @ObservedObject var desk: AssistantDesk
    var body: some View {
        VStack(spacing: 0) {
            AssistantBar(desk: desk).padding(.horizontal, 16).padding(.vertical, 7)
            Divider()
            AssistantTalk(desk: desk)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if !desk.active.isEmpty { AssistantActive(desk: desk) }
                if let p = desk.problem { Careful(p) }
                if !desk.isReady { AssistantEngineNote(desk: desk) }
                else if let why = desk.cannotAsk {
                    HStack { Small(why); Spacer(minLength: 8)
                        if let m = desk.model, m.usable, !m.isTested { Button(desk.testing == m.key ? "Testing…" : "Test Model") { desk.test(m.key) }.disabled(desk.testing != nil) } else { Button("Choose a Model…") { desk.tab = .models } } }.controlSize(.small)
                } else if desk.model?.canPropose == false { Small("This model explains but proposes no changes: it did not give its answers as data in the test. Another one can be chosen under Models.") }
                AssistantComposer(desk: desk, draft: desk.draft)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
}

/// Which model answers, whether it is in memory, and the live figures.
private struct AssistantBar: View {
    @ObservedObject var desk: AssistantDesk
    var body: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(desk.models.filter(\.usable)) { m in Button { desk.use(m.key) } label: { if m.key == desk.model?.key { Label(m.name, systemImage: "checkmark") } else { Text(m.name) } } }
                Divider()
                Button("Manage Models…") { desk.tab = .models }
            } label: { Text(desk.model?.name ?? "No model").lineLimit(1) }
                .fixedSize().accessibilityLabel("Model that answers").accessibilityValue(desk.model?.name ?? "none")
            let loaded = desk.status?.loaded != nil
            Label(desk.isReady ? (loaded ? "On this Mac" + (desk.status?.memory.map { ", " + ByteWords.short(UInt64(max(0, $0))) + " in memory" } ?? "") : "On this Mac, not loaded") : "Not connected", systemImage: desk.isReady ? (loaded ? "circle.fill" : "circle") : "circle.slash")
                .scaledFont(.caption).foregroundStyle(loaded ? Ink.free : Ink.muted).lineLimit(1)
                .help("Everything happens on this Mac. A model is loaded for a question and leaves memory again by itself.")
            Spacer(minLength: 4)
            AssistantFigures()
            Button { desk.clear() } label: { Label("Clear", systemImage: "eraser").labelStyle(.iconOnly) }
                .disabled(desk.items.isEmpty && !desk.isAnswering).help("Clears the conversation (⇧⌘K). It is kept in memory only.").keyboardShortcut("k", modifiers: [.command, .shift])
        }
        .controlSize(.small)
    }
}
/// The live readings, each a small hexagon in its colour. They change every second and draw nothing but themselves.
private struct AssistantFigures: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.textScale) private var scale
    var body: some View {
        let cells = Array(HoneyCell.all(model).prefix(6))
        ViewThatFits(in: .horizontal) { ForEach([6, 4, 2], id: \.self) { n in row(Array(cells.prefix(n))) } }
    }
    private func row(_ cells: [HoneyCell]) -> some View {
        HStack(spacing: 9) {
            ForEach(cells) { c in
                HStack(spacing: 4) {
                    HexShape(corner: 2).fill(c.color.opacity(0.22)).overlay { HexShape(corner: 2).strokeBorder(c.color.opacity(0.7), lineWidth: 1) }
                        .overlay { Image(systemName: c.symbol).font(.system(size: 7.5 * scale, weight: .semibold)).foregroundStyle(c.ink) }.frame(width: 18 * scale / HexShape.ratio, height: 18 * scale)
                    Text(c.value).scaledFont(.system(size: 11, weight: .semibold).monospacedDigit()).lineLimit(1)
                }
                .fixedSize().help(c.name ?? c.title).accessibilityElement(children: .ignore).accessibilityLabel(c.name ?? c.title).accessibilityValue(c.spoken)
            }
        }
    }
}

private struct AssistantTalk: View {
    @ObservedObject var desk: AssistantDesk
    var body: some View {
        ScrollViewReader { place in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if desk.items.isEmpty, !desk.isAnswering { AssistantHints(desk: desk) }
                    ForEach(desk.items) { AssistantBubble(desk: desk, item: $0).id($0.id) }
                    if desk.isAnswering { AssistantWriting(live: desk.live, name: desk.model?.name) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(desk.items.isEmpty && !desk.isAnswering ? .top : .bottom)
            .onChange(of: desk.items.count) { place.scrollTo("end", anchor: .bottom) }
            .onChange(of: desk.isAnswering) { place.scrollTo("end", anchor: .bottom) }
        }
        .frame(maxHeight: .infinity)
    }
}
private struct AssistantHints: View {
    @ObservedObject var desk: AssistantDesk
    private var hints: [String] {
        let b = desk.app.battery.facts.hasBattery, busy = desk.app.apps.items.filter { !$0.background && ($0.cores ?? 0) > 0.5 && $0.lock == nil }.max { ($0.cores ?? 0) < ($1.cores ?? 0) }?.name
        return ["What is my Mac busy with right now?", busy.map { "Limit \($0) to one CPU core for 15 minutes." } ?? "Which app uses the most memory?", "Make my Mac quieter for two hours.", b ? "What happens if I limit charging to 80 %?" : "What does the CPU level do?"]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What would you like to know, or have changed?").scaledFont(.headline)
            Small("Answers can be wrong. The values on a card come from PerfLimiter itself, and only your press applies them.")
            ForEach(hints, id: \.self) { h in Button { desk.send(h) } label: { Text(h).multilineTextAlignment(.leading) }.buttonStyle(.bordered).disabled(desk.cannotAsk != nil) }
        }
        .controlSize(.regular)
    }
}

private struct AssistantBubble: View {
    @ObservedObject var desk: AssistantDesk
    let item: AssistantItem
    var body: some View {
        let mine = item.role == .user
        HStack(spacing: 0) {
            if mine { Spacer(minLength: 60) }
            VStack(alignment: .leading, spacing: 8) {
                if !item.text.isEmpty { AssistantWords(text: item.text) }
                switch item.end {
                case .fine: EmptyView()
                case .stopped: Small("Stopped.")
                case .cut: Small("The answer reached its longest length. Ask it to go on, or allow longer answers under Preferences.")
                case .failed(let f):
                    Careful(f.text)
                    HStack {
                        Button("Ask Again") { desk.again() }.disabled(desk.isAnswering)
                        if ["memory", "load", "crash", "slow", "model", "incompatible", "gone", "untested"].contains(f.code) { Button("Choose Another Model…") { desk.tab = .models } }
                    }
                    .controlSize(.small)
                }
                if let r = item.refused { Small("The model also wrote a proposal that PerfLimiter did not accept, so nothing of it is used: \(r)") }
                if let p = item.proposal.flatMap(desk.ledger.proposal) {
                    if item.folded, p.state == .open, !p.steps.isEmpty { Button("Prepare This Change…") { desk.unfold(item.id) }.controlSize(.small).help("You only asked. This opens the card with the values; nothing is changed yet.") }
                    else { AssistantCard(desk: desk, proposal: p) }
                }
                if !mine, !item.readings.isEmpty { AssistantSources(item: item) }
            }
            .padding(.horizontal, mine ? 12 : 0).padding(.vertical, mine ? 8 : 0)
            .background { if mine { RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.14)) } }
            .frame(maxWidth: 620, alignment: mine ? .trailing : .leading)
            if !mine { Spacer(minLength: 0) }
        }
        .contextMenu { Button("Copy") { Clipboard.write(item.text) } }
        .accessibilityElement(children: .contain).accessibilityLabel(mine ? "You" : "Assistant")
    }
}
/// The model's words, with **bold**, `code` and lists as plain text. Links are not made: an address a model wrote is only text.
struct AssistantWords: View {
    let text: String
    static func styled(_ line: String) -> AttributedString {
        guard var a = try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)) else { return AttributedString(line) }
        for r in a.runs where r.link != nil || r.imageURL != nil { a[r.range].link = nil; a[r.range].imageURL = nil }
        return a
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, l in
                let t = l.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("- ") || t.hasPrefix("* ") { HStack(alignment: .firstTextBaseline, spacing: 6) { Text("•"); Text(Self.styled(String(t.dropFirst(2)))) } }
                else if t.hasPrefix("#") { Text(Self.styled(t.trimmingCharacters(in: CharacterSet(charactersIn: "# ")))).fontWeight(.semibold) }
                else if !t.isEmpty { Text(Self.styled(t)) }
            }
        }
        .scaledFont(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}
private struct AssistantWriting: View {
    @ObservedObject var live: AssistantLive
    let name: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !live.text.isEmpty { AssistantWords(text: live.text) }
            if live.phase != .writing || live.text.isEmpty { HStack(spacing: 8) { ProgressView().controlSize(.small); Small(words) } }
        }
        .frame(maxWidth: 620, alignment: .leading)
        .accessibilityElement(children: .combine).accessibilityLabel(live.text.isEmpty ? words : live.text)
    }
    private var words: String {
        switch live.phase {
        case .idle, .starting: return "Reading this Mac…"
        case .waiting: return "DENBOX AI is using its model. Your question is next…"
        case .loading: return "Loading \(name ?? "the model") into memory…"
        case .reading: return "Reading your question…"
        case .writing: return "Preparing a card…"
        }
    }
}
/// What the answer was made from, for those who want to check it.
private struct AssistantSources: View {
    let item: AssistantItem
    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(item.readings.enumerated()), id: \.offset) { _, r in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(r.name); Spacer(minLength: 10); Text(r.value).fontWeight(.medium)
                        Text(r.kind == .setting ? "setting" : (r.kind == .estimate ? "estimate" : "measured") + (r.at.map { " " + $0.formatted(date: .omitted, time: .standard) } ?? "")).foregroundStyle(Ink.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let f = item.first { Small("First words after \(String.localizedStringWithFormat("%.1f", f)) s" + (item.speed.map { ", then \(Int($0)) tokens a second" } ?? "") + (item.model.map { ", with \($0)." } ?? ".")).padding(.top, 3) }
            }
            .scaledFont(.caption).padding(.top, 4)
        } label: { Text("What it was told about this Mac").scaledFont(.caption).foregroundStyle(Ink.muted) }
        .frame(maxWidth: 460, alignment: .leading)
    }
}

private struct AssistantComposer: View {
    @ObservedObject var desk: AssistantDesk
    @ObservedObject var draft: AssistantDraft
    @FocusState private var typing: Bool
    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask about this Mac, or say what should change", text: $draft.text, axis: .vertical)
                .lineLimit(1...5).textFieldStyle(.roundedBorder).scaledFont(.body).focused($typing).onSubmit { desk.send() }.accessibilityLabel("Your question")
            if desk.isAnswering { Button { desk.stopAnswer() } label: { Label("Stop", systemImage: "stop.fill") }.keyboardShortcut(".", modifiers: .command).help("Stops the answer (⌘.).") }
            else { Button { desk.send() } label: { Label("Send", systemImage: "arrow.up") }.disabled(!canSend).help("Sends your question (Return).") }
        }
        .onAppear { typing = !HelperClient.pictures }
    }
    private var canSend: Bool { let t = draft.text.trimmingCharacters(in: .whitespacesAndNewlines); return !t.isEmpty && (desk.cannotAsk == nil || AssistantCommand.read(t) != nil) && !desk.ledger.isApplying }
}

/// What is in force because of the assistant, with the ways back.
private struct AssistantActive: View {
    @ObservedObject var desk: AssistantDesk
    var body: some View {
        let all = desk.active
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(all.count == 1 ? "1 change of the assistant is in force" : "\(all.count) changes of the assistant are in force", systemImage: "wand.and.rays").scaledFont(.caption.weight(.semibold))
                Spacer(minLength: 8)
                Button("Undo Last") { desk.undoLast() }.help("Takes back what the last card changed. What you changed since stays.")
                if all.count > 1 { Button("Undo All") { desk.undoAll() }.help("Takes back everything the assistant changed. What you changed since stays.") }
            }
            .controlSize(.small).disabled(desk.ledger.isApplying)
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(all) { r in
                        HStack(alignment: .firstTextBaseline) {
                            Small(r.words + (r.state == .undoFailed ? ". Taking it back did not work the last time." : "")); Spacer(minLength: 8)
                            Button("Undo") { desk.undo([r]) }.buttonStyle(.link).scaledFont(.caption).accessibilityLabel("Undo \(r.title)")
                        }
                    }
                    Button("Restore Everything…") { desk.app.restoreEverything() }.controlSize(.small).help("Hands the whole Mac back to macOS, also what you set yourself (⇧⌘R).")
                }
            } label: { Small("Show them") }
        }
        .padding(9).background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.05)))
    }
}

// MARK: the card

@MainActor private final class CardEdit: ObservableObject { @Published var actions: [AssistantAction]? }

struct AssistantCard: View {
    @ObservedObject var desk: AssistantDesk
    let proposal: AssistantProposal
    @StateObject private var edit = CardEdit()
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let p = proposal, open = p.state == .open, undoing = !p.undoes.isEmpty
        VStack(alignment: .leading, spacing: 10) {
            if !p.steps.isEmpty { Label(title, systemImage: symbol).scaledFont(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader) }
            ForEach(Array(p.steps.enumerated()), id: \.offset) { n, s in
                VStack(alignment: .leading, spacing: 5) {
                    if n > 0 { Divider() }
                    ForEach(Array(s.changes.enumerated()), id: \.offset) { _, c in if c.from.isEmpty { Small(c.to) } else { ChangeRow(change: c) } }
                    if let actions = edit.actions, open { ForEach(s.actions, id: \.control) { a in knobs(actions.first { $0.control == a.control } ?? a) } }
                    if open, !undoing {
                        Small(s.effect); if !s.tradeoff.isEmpty { Small("Tradeoff: \(s.tradeoff)") }
                        if let w = s.warning { Careful(w) }
                        DisclosureGroup { VStack(alignment: .leading, spacing: 3) { Small("How long: \(s.lasts)"); Small("How to take it back: \(s.recovery)") }.frame(maxWidth: .infinity, alignment: .leading) } label: { Small("How long, and how back") }
                    }
                    if p.outcomes.indices.contains(n) { outcome(p.outcomes[n]) } else if p.state == .applying { HStack(spacing: 6) { if desk.step == n { ProgressView().controlSize(.mini) }; Small(desk.step == n ? "Applying and reading back…" : "Waiting") } }
                }
            }
            ForEach(p.refused, id: \.self) { r in Label { Text(r).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "info.circle") }.scaledFont(.caption).foregroundStyle(Ink.muted) }
            if open { ForEach(p.steps.compactMap(\.asks), id: \.self) { ConsentRows(only: $0) } }
            if !p.steps.isEmpty { buttons }
            if let was = desk.before(p.id), let now = desk.later[p.id] { AssistantCompared(before: was, now: now) }
        }
        .padding(12).frame(maxWidth: 560, alignment: .leading)
        .background(CardPlate(depth: false))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(open && !p.steps.isEmpty ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: 1) }
        .accessibilityElement(children: .contain)
    }
    private var title: String {
        let undoing = !proposal.undoes.isEmpty
        switch proposal.state {
        case .open: return undoing ? "Take back" : "Proposed change. Nothing is changed yet"
        case .applying: return undoing ? "Taking back…" : "Applying…"
        case .cancelled: return "Not applied"
        case .expired: return "Not applied. This card is too old, because the Mac may have changed since"
        case .ended:
            let bad = proposal.outcomes.filter(\.isFailure).count
            return bad == 0 ? (undoing ? "Taken back" : "Applied") : bad == proposal.outcomes.count ? "It did not work" : "Only a part of it worked"
        }
    }
    private var symbol: String {
        switch proposal.state {
        case .open: return "slider.horizontal.below.square.filled.and.square"
        case .applying: return "hourglass"
        case .cancelled, .expired: return "minus.circle"
        case .ended: return proposal.outcomes.contains(where: \.isFailure) ? "exclamationmark.triangle" : "checkmark.circle"
        }
    }
    @ViewBuilder private func outcome(_ o: AssistantOutcome) -> some View {
        switch o {
        case .confirmed(let w): Label { Text(w).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "checkmark.circle").foregroundStyle(Ink.free) }.scaledFont(.caption)
        case .requested(let w): Label { Text("Asked for, not confirmed. " + w).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "questionmark.circle").foregroundStyle(Ink.warning) }.scaledFont(.caption)
        case .failed(let w): Careful(w)
        }
    }
    @ViewBuilder private func knobs(_ a: AssistantAction) -> some View {
        ForEach(desk.hands.knobs(a)) { k in
            let turn = Binding(get: { k.value }, set: { v in edit.actions = edit.actions?.map { $0.control == a.control ? $0.turning(k.id, to: v) : $0 } })
            if let only = k.only { Picker(k.title, selection: turn) { ForEach(only, id: \.self) { Text("\(Int($0)) \(k.unit)").tag($0) } }.pickerStyle(.segmented) }
            else {
                HStack {
                    Text(k.title); Slider(value: turn, in: k.range, step: k.step).labelsHidden().accessibilityLabel(k.title)
                    Stepper("\(k.value.formatted(.number.precision(.fractionLength(0...1)))) \(k.unit)", value: turn, in: k.range, step: k.step).monospacedDigit().fixedSize()
                }
                .scaledFont(.callout)
            }
        }
    }
    private var editable: Bool { proposal.undoes.isEmpty && proposal.steps.contains { $0.actions.contains { !desk.hands.knobs($0).isEmpty } } }
    @ViewBuilder private var buttons: some View {
        let id = proposal.id, all = proposal.steps.flatMap(\.actions)
        HStack {
            switch proposal.state {
            case .open:
                if let a = edit.actions {
                    Button("Show the New Values") { edit.actions = nil; desk.revise(id, a) }
                    Button("Back") { edit.actions = nil }
                } else {
                    Button(proposal.undoes.isEmpty ? "Apply Changes" : "Undo") { desk.approve(id) }.buttonStyle(.borderedProminent).disabled(desk.ledger.isApplying || model.checking)
                    if editable { Button("Edit") { edit.actions = all } }
                    Button("Cancel") { desk.cancel(id) }
                }
            case .expired: if !all.isEmpty { Button("Look Again") { desk.revise(id, all) } }
            case .ended:
                let mine = desk.records(of: id)
                if !mine.isEmpty { Button("Undo") { desk.undo(mine) }.disabled(desk.ledger.isApplying) }
                if proposal.undoes.isEmpty, proposal.outcomes.contains(where: { !$0.isFailure }), desk.before(id)?.rows.isEmpty == false { Button("Compare with Before") { desk.compare(id) }.help("Sets the readings of now beside those from before the change.") }
            case .applying, .cancelled: EmptyView()
            }
        }
        .controlSize(.small)
    }
}
private struct AssistantCompared: View {
    let before: AssistantBaseline, now: AssistantBaseline
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            ForEach(before.rows, id: \.name) { r in
                if let n = now.rows.first(where: { $0.name == r.name }) { ChangeRow(change: GoalChange(r.name, words(r.value, r.unit), words(n.value, n.unit))) }
            }
            Small("Measured at \(before.at.formatted(date: .omitted, time: .standard)) and \(now.at.formatted(date: .omitted, time: .standard)), one reading each. What your apps did meanwhile is in it as well, so this shows no cause. The model’s own work can be in the later one.")
        }
    }
    private func words(_ v: Double, _ u: String) -> String { String.localizedStringWithFormat(u == "W" ? "%.1f %@" : "%.0f %@", v, u) }
}

// MARK: the row in the panel

struct AssistantRow: View {
    @ObservedObject var desk: AssistantDesk
    var body: some View { if desk.on { AssistantAskRow(desk: desk, draft: desk.draft) } }
}
private struct AssistantAskRow: View {
    @ObservedObject var desk: AssistantDesk
    @ObservedObject var draft: AssistantDraft
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.and.text.bubble.right").scaledFont(.system(size: 11)).foregroundStyle(Ink.muted).accessibilityHidden(true)
                TextField("Ask PerfLimiter AI", text: $draft.text).textFieldStyle(.roundedBorder).scaledFont(.system(size: 11.5)).onSubmit(go)
                Button("Ask", action: go).controlSize(.small).help("Opens the chat in Settings.")
            }
            if !desk.ledger.open.isEmpty { Small("A proposed change waits for your decision.") }
            else if !desk.active.isEmpty { HStack { Small(desk.active.count == 1 ? "1 change of the assistant is in force." : "\(desk.active.count) changes of the assistant are in force."); Button("Undo Last") { desk.undoLast() }.buttonStyle(.link).scaledFont(.caption) } }
        }
    }
    private func go() { let t = draft.text; draft.text = ""; desk.ask(t) }
}
