// AssistantPages.swift: the other parts of the assistant's page: the models of DENBOX AI, what the assistant may do, what it costs, and how it
// behaves. Hugging Face is asked only by the buttons that name it.
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PerfLimiterCore

private struct Small: View {
    let text: String, color: Color
    init(_ text: String, _ color: Color = Ink.muted) { self.text = text; self.color = color }
    var body: some View { Text(text).scaledFont(.caption).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }
}
private func size(_ b: Double?) -> String? { b.map { ByteWords.short(UInt64(max(0, $0))) } }
private func line(_ parts: [String?]) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }

/// What is asked before something is downloaded or removed.
@MainActor private final class ModelAsk: ObservableObject {
    enum What: Equatable { case get(repo: String, name: String, size: Double?, license: String?, variant: String?), remove(AssistantModel), discard(AssistantDownload) }
    @Published var what: What?
    @Published var search = ""
}

struct AssistantModelsPage: View {
    @ObservedObject var desk: AssistantDesk
    @StateObject private var ask = ModelAsk()
    var body: some View {
        Form {
            if let p = desk.problem { Section { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(Ink.warning).scaledFont(.callout) } }
            if !desk.isReady { Section("DENBOX AI") { AssistantEngineNote(desk: desk) } }
            else {
                question
                Section {
                    if desk.models.isEmpty { Small("None yet. Choose one below, or use a model folder you have already.") }
                    ForEach(desk.models) { m in ModelRow(desk: desk, ask: ask, model: m) }
                    ForEach(desk.downloads) { d in DownloadRow(desk: desk, ask: ask, download: d) }
                } header: { Text("Manage Models") } footer: {
                    Small(line([desk.room.map { String.localizedStringWithFormat("A model may use about %.0f GB of memory here now", $0) }, desk.free.map { "\(size($0)!) free on the disk" }, "The files are shared with DENBOX AI and kept once"]))
                }
                Section {
                    ForEach(desk.advices) { a in AdviceRow(desk: desk, ask: ask, advice: a) }
                    HStack {
                        Button(desk.busy == "advice" ? "Asking…" : "Check on Hugging Face Now") { desk.lookUpAdvice() }.disabled(desk.busy != nil)
                        Small(desk.advicesOnline ? "Size, licence and files are from Hugging Face, just now." : "From what DENBOX AI brings with it. The button asks huggingface.co for these model names and nothing about your Mac.")
                    }
                } header: { Text("Model Recommendations") }
                add
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var question: some View {
        if let w = ask.what {
            Section {
                switch w {
                case .get(let repo, let name, let bytes, let license, let variant):
                    Text("Download \(name)" + (bytes.map { " (\(size($0)!))" } ?? "") + "?").scaledFont(.headline)
                    Small(line([repo, variant, license.map { "Licence: \($0)" } ?? "Its licence is not known: look at its page first"]))
                    Small("DENBOX AI loads it from huggingface.co into its own folder and checks each file against its published sum. No program from there is run. Afterwards the model is tested on this Mac.")
                    HStack { Button("Download") { desk.download(repo: repo, variant: variant); ask.what = nil }.buttonStyle(.borderedProminent); Button("Cancel") { ask.what = nil }; if let u = URL(string: "https://huggingface.co/" + repo) { Button("View on Hugging Face") { NSWorkspace.shared.open(u) } } }
                case .remove(let m):
                    Text("Remove \(m.name)?").scaledFont(.headline)
                    Small(m.imported ? "It is taken off the list. The folder you imported stays where it is." : "Its files (\(size(m.size) ?? "size not known")) are deleted, for DENBOX AI as well. You can download it again.")
                    HStack { Button("Remove", role: .destructive) { desk.remove(m.key); ask.what = nil }; Button("Cancel") { ask.what = nil } }
                case .discard(let d):
                    Text("Delete the unfinished download?").scaledFont(.headline)
                    Small("What was loaded so far (\(size(d.done) ?? "a part")) is deleted.")
                    HStack { Button("Delete", role: .destructive) { desk.discard(d.key); ask.what = nil }; Button("Keep It") { ask.what = nil } }
                }
            }
        }
    }

    private var add: some View {
        Section {
            HStack {
                TextField("Name of a model", text: $ask.search, prompt: Text("Search Hugging Face")).labelsHidden().onSubmit { desk.search(ask.search) }
                Button(desk.busy == "search" ? "Searching…" : "Search") { desk.search(ask.search) }.disabled(desk.busy != nil || ask.search.trimmingCharacters(in: .whitespaces).isEmpty)
                if desk.finds != nil { Button("Close") { desk.closeSearch() } }
            }
            if let f = desk.finds {
                if let w = f.warning { Small(w) }
                if f.models.isEmpty { Small("Nothing was found.") }
                ForEach(f.models) { m in FindRow(desk: desk, ask: ask, find: m) }
            }
            HStack {
                Button(desk.busy == "import" ? "Looking at it…" : "Import Model…") { choose() }.disabled(desk.busy != nil)
                Small("A model folder or a GGUF file you have already. It stays where it is and is not copied.")
            }
        } header: { Text("Add LLM") } footer: { Small("What you type in the search is sent to huggingface.co. Models are other people’s work with their own licences.") }
    }
    private func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = true; p.allowsMultipleSelection = false; p.message = "Choose a model folder, or one GGUF file"
        if let g = UTType(filenameExtension: "gguf") { p.allowedContentTypes = [g, .folder] }
        if p.runModal() == .OK, let u = p.url { desk.importModel(u) }
    }
}

private struct ModelRow: View {
    @ObservedObject var desk: AssistantDesk
    let ask: ModelAsk, model: AssistantModel
    var body: some View {
        let m = model, used = desk.model?.key == m.key, tests = desk.testing == m.key
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(m.name).fontWeight(.medium)
                if used { Badge(text: "IN USE", color: .green) }
                if m.denbox == true { Badge(text: "ALSO IN DENBOX AI", color: .gray) }
                Spacer()
            }
            Small(line([m.publisher, m.parameters, m.quantization, m.format, size(m.size).map { $0 + " on disk" }, m.need.map { String.localizedStringWithFormat("about %.1f GB of memory", $0) }, m.license, m.imported ? "imported" : m.checked == true ? "files checked" : nil]))
            Small(tests ? "Testing: it has to answer on this Mac…" : m.isTested ? "Tested on this Mac" + (m.canPropose ? ". It can explain and propose changes." : ". It can explain, but gave no answers as data, so it proposes nothing.") : m.tested?.state == "failed" ? "Its test failed: \(m.tested?.text ?? "")" : "Not tested on this Mac yet")
            if let w = m.why, !w.isEmpty { Small(w, Ink.warning) }
            HStack {
                if !used, m.usable { Button("Use Model") { desk.use(m.key) } }
                Button(tests ? "Testing…" : m.isTested ? "Test Again" : "Test Model") { desk.test(m.key) }.disabled(desk.testing != nil || desk.isAnswering)
                if desk.status?.loaded == m.key { Button("Unload") { desk.unload() }.help("Lets it go from memory now. The next question loads it again.") }
                if let r = m.repo, let u = URL(string: "https://huggingface.co/" + r) { Button("View on Hugging Face") { NSWorkspace.shared.open(u) } }
                Button("Remove Model…") { ask.what = .remove(m) }.disabled(m.denbox == true || desk.busy != nil).help(m.denbox == true ? "DENBOX AI uses this model. Choose another one there first." : "Asks first.")
            }
            .controlSize(.small)
        }
        .accessibilityElement(children: .contain)
    }
}
private struct DownloadRow: View {
    @ObservedObject var desk: AssistantDesk
    let ask: ModelAsk, download: AssistantDownload
    var body: some View {
        let d = download, e = desk.progress[d.key], going = desk.isDownloading && e != nil, done = e?.done ?? d.done ?? 0, whole = e?.total ?? d.size ?? 0
        VStack(alignment: .leading, spacing: 5) {
            Text(d.name ?? d.key).fontWeight(.medium)
            if whole > 0 { ProgressView(value: min(done, whole), total: whole).accessibilityLabel("Download of \(d.name ?? "the model")") }
            Small(line([going ? (d.state == "VERIFYING" ? "Checking the files" : "Downloading") : d.state == "FAILED" ? "Stopped with an error" : "Paused", whole > 0 ? "\(size(done)!) of \(size(whole)!)" : nil, e?.speed.map { "\(size($0)!) a second" }, e?.eta.map { "about \(AssistantHands.time(max(1, Int($0 / 60)))) left" }, e?.note, going ? nil : d.error]))
            HStack {
                if going { Button("Pause") { desk.pause(d.key) } } else { Button("Resume") { desk.resume(d.key) }.disabled(desk.isDownloading) }
                Button("Cancel…") { ask.what = .discard(d) }
            }
            .controlSize(.small)
        }
    }
}
private struct AdviceRow: View {
    @ObservedObject var desk: AssistantDesk
    let ask: ModelAsk, advice: AssistantAdvice
    var body: some View {
        let a = advice
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(a.kind.capitalized).scaledFont(.caption.weight(.semibold)).foregroundStyle(Ink.muted); if a.suggested == true { Badge(text: "SUGGESTED FOR THIS MAC", color: .blue) }; Spacer() }
            Text(a.name).fontWeight(.medium)
            Small(line([a.publisher, a.parameters, a.quantization, a.format, size(a.size).map { ((a.about == true ? "about " : "") + $0 + " to download") }, a.need.map { String.localizedStringWithFormat("about %.1f GB of memory while it answers", $0) }, a.license.map { "licence \($0)" }]))
            if let r = a.reason { Small(r) }
            Small(line([a.speed, a.tests]))
            if let d = a.doubt, !d.isEmpty { Small(d, Ink.warning) }
            HStack {
                if let k = a.key { if desk.model?.key != k { Button("Use Model") { desk.use(k) } } else { Small("In use") } }
                else { Button("Download…") { ask.what = .get(repo: a.repo, name: a.name, size: a.size, license: a.license, variant: nil) }.disabled(desk.isDownloading || !a.fits).help(a.fits ? "Asks first." : "It does not fit this Mac well.") }
                if let u = a.source.flatMap(URL.init) { Button("View on Hugging Face") { NSWorkspace.shared.open(u) } }
            }
            .controlSize(.small)
        }
    }
}
private struct FindRow: View {
    @ObservedObject var desk: AssistantDesk
    let ask: ModelAsk, find: AssistantFind
    var body: some View {
        let f = find, d = desk.details?.repo == f.repo ? desk.details : nil
        VStack(alignment: .leading, spacing: 4) {
            Text(f.name).fontWeight(.medium)
            Small(line([f.publisher, f.parameters, f.quantization, f.format, size(d?.size ?? f.size), d?.license.map { "licence \($0)" }, f.fits == "over" ? "too large for this Mac" : f.fits == "within" ? "fits this Mac" : "its size is not known", f.tested == "passed" ? "tested by us" : nil]))
            if let b = f.blocked, !b.isEmpty { Small(b, Ink.warning) }
            if let d {
                if let w = d.why, !w.isEmpty, d.status != "supported" { Small(w, Ink.warning) }
                ForEach(d.variants ?? []) { v in
                    HStack { Small(line([v.id, size(v.size), v.fits == "over" ? "too large" : nil, v.blocked])); Spacer(); Button("Download…") { ask.what = .get(repo: d.repo, name: d.name, size: v.size, license: d.license, variant: v.id) }.controlSize(.small).disabled(desk.isDownloading || v.fits == "over" || !(v.blocked ?? "").isEmpty) }
                }
                if d.format == "MLX", d.status == "supported" { Button("Download…") { ask.what = .get(repo: d.repo, name: d.name, size: d.size, license: d.license, variant: nil) }.controlSize(.small).disabled(desk.isDownloading) }
            } else if (f.blocked ?? "").isEmpty { Button(desk.busy == "details" ? "Asking…" : "Look Closer") { desk.show(details: f.repo) }.controlSize(.small).disabled(desk.busy != nil).help("Asks huggingface.co for the files, sizes and licence of this model.") }
        }
    }
}

// MARK: permissions

extension AssistantTopic {
    var title: String {
        switch self {
        case .cpu: return "CPU limits"
        case .gpu: return "GPU level"
        case .memory: return "GPU memory"
        case .fans: return "Fans"
        case .battery: return "Charging"
        case .apps: return "CPU budgets and memory alerts of apps"
        case .power: return "Profiles, Optimize, Sustained performance, brightness, Keep awake"
        case .goals: return "Goals"
        }
    }
}
struct AssistantPermissionsPage: View {
    @ObservedObject var desk: AssistantDesk
    var body: some View {
        Form {
            Section {
                ForEach(AssistantTopic.allCases, id: \.self) { t in
                    Toggle(t.title, isOn: Binding(get: { desk.prefs.topics.contains(t.rawValue) }, set: { on in if on { desk.prefs.topics.insert(t.rawValue) } else { desk.prefs.topics.remove(t.rawValue) } }))
                }
            } header: { Text("It may propose changes to") } footer: { Small("A proposal is a card. Only Apply Changes on it changes something, once, and every value is checked again right before. Switched off, the assistant can still explain.") }
            Section("It never can") {
                Small("approve a card, run commands or scripts, talk to PerfLimiter’s helper, get around the heat and memory protections, or answer the question about an experimental control for you.")
            }
            Section {
                Toggle("Tell the model the names of running apps", isOn: $desk.prefs.names)
            } header: { Text("What the model is told") } footer: { Small("The readings that matter for your question, with app names and their use if this is on. Never window titles, files, or what is in your apps. It all stays on this Mac. Under each answer you can see what it was.") }
            Section("DENBOX AI") {
                if desk.isReady { HStack { Small("PerfLimiter may ask the models of DENBOX AI."); Spacer(); Button("Disconnect") { desk.unpair() }.controlSize(.small) } } else { AssistantEngineNote(desk: desk) }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: what it costs

struct AssistantUsagePage: View {
    @ObservedObject var desk: AssistantDesk
    var body: some View {
        let s = desk.status, last = desk.items.last { $0.speed != nil }
        Form {
            Section {
                row("Model in memory", s?.loaded == nil ? "none" : desk.models.first { $0.key == s?.loaded }?.name ?? "yes")
                row("Memory it holds", s?.memory.map { ByteWords.short(UInt64(max(0, $0))) } ?? "0 GB")
                if s?.loaded != nil { row("Leaves memory", s?.answering == true ? "after this answer" : s?.left.map { "in \(Int($0)) s without a question" } ?? "by itself") }
                row("Model program", desk.isReady ? (s?.worker != nil ? "running, with its model" : "running, without a model") : "not running")
                row("Memory pressure", s?.pressure.map { $0 >= 4 ? "critical" : $0 >= 2 ? "raised" : "normal" } ?? "not read")
                if s?.loaded != nil { Button("Unload Now") { desk.unload() }.controlSize(.small) }
            } header: { Text("Now") } footer: { Small("Reported by DENBOX AI, which runs the model. PerfLimiter’s own readings beside it are on the Now page.") }
            Section {
                row("First words after", last?.first.map { String.localizedStringWithFormat("%.1f s", $0) } ?? "no answer yet")
                row("Speed", last?.speed.map { "\(Int($0)) tokens a second" } ?? "no answer yet")
            } header: { Text("Last answer") } footer: { Small("Measured. The first answer after a pause includes loading the model. While it writes, the GPU is busy and the Mac uses more power. PerfLimiter never asks the model by itself.") }
        }
        .formStyle(.grouped)
    }
    private func row(_ n: String, _ v: String) -> some View { LabeledContent(n) { Text(v).monospacedDigit().foregroundStyle(Ink.muted) }.scaledFont(.callout) }
}

struct AssistantPreferencesPage: View {
    @ObservedObject var desk: AssistantDesk
    var body: some View {
        Form {
            Section {
                Picker("Keep the model in memory", selection: $desk.prefs.keep) { Text("Only for the answer").tag(0); Text("2 minutes").tag(120); Text("10 minutes").tag(600); Text("1 hour").tag(3600) }
                Picker("Longest answer", selection: $desk.prefs.length) { Text("Short").tag(300); Text("Normal").tag(600); Text("Long").tag(1200) }
            } footer: { Small("A model that stays in memory answers sooner. It leaves at once when memory is short, or when DENBOX AI needs the engine.") }
            Section { LabeledContent("Conversation") { Button("Clear") { desk.clear() }.disabled(desk.items.isEmpty) } } footer: { Small("It is kept in memory only and is gone when PerfLimiter quits. What was changed is noted in History, without your words.") }
            Section { Button("Turn Off the Assistant") { desk.set(on: false) } } footer: { Small("Ends the model program, clears the conversation and withdraws open cards. What you applied stays until you undo it. Your models stay in DENBOX AI.") }
        }
        .formStyle(.grouped)
    }
}
