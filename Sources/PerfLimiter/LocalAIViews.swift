// LocalAIViews.swift — prompt processing and generation of a local model at 30, 50 and 80 % GPU
// beside no limit (LocalAI.swift in core). It shows figures; it applies nothing.
import SwiftUI
import AppKit
import PerfLimiterShared

@MainActor final class AIBook: ObservableObject {
    @Published private(set) var rows: [AIRow] = []
    @Published var chosen = AISet(model: LocalAI.publishedModel, source: .published)
    @Published var model = ""
    @Published var gpu = 100
    @Published var prompt = ""
    @Published var generation = ""
    @Published var watts = ""
    @Published var note: String?
    private let store: ListStore<AIRow>?
    private var writable = true

    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PerfLimiter/local-ai.json")
    }

    /// `store` is nil in a run that may write nothing.
    init(store: ListStore<AIRow>?) {
        self.store = store
        if let store {
            if let r = store.load() { rows = r }
            else { writable = false; note = "The saved figures could not be read, so nothing will be written over them." }
        }
        if let last = rows.last { chosen = AISet(model: last.model, source: last.source) }
    }

    var all: [AIRow] { LocalAI.published + rows }
    var sets: [AISet] { LocalAI.sets(all) }
    var lines: [AILine] { LocalAI.lines(all, of: chosen) }

    private static func number(_ text: String) -> Double? { Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }

    func add() {
        let name = model.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { note = "Name the model, so that its figures are kept together."; return }
        var values: [Double?] = []
        for text in [prompt, generation, watts] {
            if text.trimmingCharacters(in: .whitespaces).isEmpty { values.append(nil); continue }
            guard let v = Self.number(text), v.isFinite, v > 0 else { note = "The figures are numbers above zero, or left empty."; return }
            values.append(v)
        }
        guard values[0] != nil || values[1] != nil else { note = "Give at least one speed."; return }
        keep(rows + [AIRow(model: String(name.prefix(80)), gpu: gpu, prompt: values[0], generation: values[1], chipWatts: values[2])])
        chosen = AISet(model: String(name.prefix(80)), source: .entered)
        prompt = ""; generation = ""; watts = ""
        note = "Added."
    }

    func take(results data: Data) {
        let new = LocalAI.rows(fromResults: data)
        guard let first = new.first else { note = "No figures were found in that file. Choose an llm.jsonl written by scripts/llm-benchmark.py."; return }
        // The same file read twice must not count its runs twice.
        let fresh = new.filter { n in !rows.contains { o in o.source == n.source && o.model == n.model && o.gpu == n.gpu && o.prompt == n.prompt && o.generation == n.generation && o.chipWatts == n.chipWatts } }
        keep(rows + fresh)
        chosen = AISet(model: first.model, source: .imported)
        note = fresh.isEmpty ? "Those figures are already here." : "\(fresh.count) runs added."
    }

    func removeChosen() {
        keep(rows.filter { AISet(model: $0.model, source: $0.source) != chosen })
        chosen = sets.last ?? chosen
        note = "Removed."
    }

    private func keep(_ new: [AIRow]) {
        rows = Array(new.suffix(ListStore<AIRow>.limit))
        guard writable, let store else { return }
        do { try store.save(rows) } catch { note = "The figures could not be saved: \(error.localizedDescription)" }
    }
}

struct LocalAIPage: View {
    @ObservedObject var book: AIBook
    /// What 100 % stands for on this Mac, in watts.
    var referenceWatts: Double? = nil
    var chooseFile: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Local AI at 30, 50 and 80 % GPU").scaledFont(.headline).accessibilityAddTraits(.isHeader)
            Text(LocalAI.warning).scaledFont(.callout).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true)
            line("Reading the prompt and writing the answer slow down differently, so they are shown apart. PerfLimiter reads no prompt and no model, and nothing here changes a setting. To try a level, set the GPU slider yourself.")
            Picker("Figures", selection: $book.chosen) {
                ForEach(book.sets, id: \.self) { Text("\($0.model) · \($0.source.title)").tag($0) }
            }
            table
            if book.chosen.source == .published { line(LocalAI.publishedNote) }
            else { Button("Remove these figures") { book.removeChosen() }.controlSize(.small) }
            Divider()
            form
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var table: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
            GridRow {
                Text("GPU"); Text("Prompt processing"); Text("Generation"); Text("Tokens per joule")
            }
            .scaledFont(.caption.weight(.semibold))
            ForEach(book.lines) { l in
                Divider()
                GridRow(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading) {
                        Text(l.gpu == 100 ? "No limit" : "\(l.gpu) %")
                        // The cap this level means on this Mac: not for figures from another one.
                        if l.gpu < 100, book.chosen.source != .published, let w = referenceWatts { line(String(format: "%.0f W here", w * Double(l.gpu) / 100)) }
                    }
                    cell(l.prompt, unit: "tok/s", digits: 0)
                    cell(l.generation, unit: "tok/s", digits: 1)
                    cell(l.tokensPerJoule, unit: "", digits: 2)
                }
                .scaledFont(.caption.monospacedDigit())
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func cell(_ f: AIFigure?, unit: String, digits: Int) -> some View {
        if let f {
            VStack(alignment: .leading) {
                Text(String(format: "%.\(digits)f", f.value) + (unit.isEmpty ? "" : " " + unit))
                if let k = f.kept { line(String(format: "%.0f %% of no limit", k * 100)) }
                if f.runs > 1 { line("median of \(f.runs)") }
            }
        } else {
            line("Not measured")
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Add your own figures").scaledFont(.caption.weight(.semibold)).accessibilityAddTraits(.isHeader)
            HStack {
                TextField("Model name", text: $book.model)
                Picker("GPU", selection: $book.gpu) { ForEach(LocalAI.levels, id: \.self) { Text($0 == 100 ? "No limit" : "\($0) %").tag($0) } }.fixedSize()
            }
            HStack {
                TextField("Prompt, tok/s", text: $book.prompt)
                TextField("Generation, tok/s", text: $book.generation)
                TextField("Chip power, W", text: $book.watts)
                Button("Add") { book.add() }
            }
            Button("Add from a results file…", action: chooseFile)
            if let n = book.note { line(n) }
        }
        .textFieldStyle(.roundedBorder)
    }

    private func line(_ text: String) -> some View {
        Text(text).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// Opens the comparison from the AI models page.
struct LocalAIButton: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var sheet = LocalAISheetState()
    var body: some View {
        Button("Compare 30, 50 and 80 %…") { sheet.book = AIBook(store: HelperClient.readOnly ? nil : ListStore(url: AIBook.file)) }
            .sheet(isPresented: Binding(get: { sheet.book != nil }, set: { if !$0 { sheet.book = nil } })) {
                if let book = sheet.book {
                    PageSheet(done: { sheet.book = nil }) {
                        LocalAIPage(book: book, referenceWatts: model.config.gpuReferenceWatts, chooseFile: { choose(into: book) })
                    }.appAccessibility(model.textSize)
                }
            }
    }
    /// Only the file the person picks is read.
    private func choose(into book: AIBook) {
        let panel = NSOpenPanel()
        panel.message = "Choose an llm.jsonl written by scripts/llm-benchmark.py."
        panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? Int.max
        guard size <= 1_000_000, let data = try? Data(contentsOf: url) else { book.note = "That file could not be read, or is too large to be a results file."; return }
        book.take(results: data)
    }
}

@MainActor private final class LocalAISheetState: ObservableObject { @Published var book: AIBook? }
