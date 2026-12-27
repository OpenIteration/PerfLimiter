// CompareRunsViews.swift — "Compare runs": which measured GPU target kept the speed you need with the
// least chip power (RunComparison.swift in core). It reads one file you choose or the published
// example, and shows a decision. It has no way to the helper, the settings, the network or a model:
// nothing in this file knows the app's model. Nothing is stored; closing the page forgets the file.
import SwiftUI
import AppKit
import PerfLimiterCore

@MainActor final class RunDesk: ObservableObject {
    enum Showing { case nothing, example, mine }
    @Published private(set) var showing = Showing.nothing
    /// The last file that was valid and confirmed. The example never touches it.
    @Published private(set) var mine: RunSet?
    /// A valid file that waits for the person to say its rows belong together.
    @Published private(set) var waiting: RunSet?
    @Published var comparable = false
    @Published private(set) var problem: String?
    @Published private(set) var note: String?
    @Published var goal = RunGoal.start { didSet { note = nil } }

    var runs: RunSet? { showing == .example ? RunExample.set : showing == .mine ? mine : nil }
    var choice: RunChoice? { runs.map { RunSelection.choose(from: $0, goal: goal) } }

    func showExample() { showing = .example; problem = nil; note = nil }
    func showMine() { if mine != nil { showing = .mine; problem = nil; note = nil } }

    /// A file that cannot be used changes nothing but the message.
    func take(_ data: Data) {
        note = nil
        switch RunFile.read(data) {
        case .failure(let p): problem = p.text + " Nothing was changed."
        case .success(let s) where s.source == .example: waiting = nil; showExample()
        case .success(let s): waiting = s; comparable = false; problem = nil
        }
    }
    func confirm() {
        guard comparable, let s = waiting else { return }
        mine = s; waiting = nil; comparable = false; showing = .mine
    }
    func dropWaiting() { waiting = nil; comparable = false; problem = nil }
    func couldNotOpen(_ why: String) { note = nil; problem = why + " Nothing was changed." }

    /// What to do with the answer. Shares of a graphics card's limit are not positions of this Mac's slider.
    static func next(_ kind: RunSet.TargetKind, staysAsIs: Bool) -> String {
        if staysAsIs { return "Read only. Nothing was changed." }
        return kind == .mac ? "Read only. To try this target, set the GPU slider yourself."
            : "Read only. This target is a share of a graphics card’s power limit, not of this Mac’s GPU slider."
    }

    func resetGoal() { goal = .start }
    func clear() { mine = nil; waiting = nil; comparable = false; problem = nil; showing = .nothing; goal = .start; note = "Cleared. Nothing was kept." }
    func copy(to board: NSPasteboard = .general) {
        guard let runs, let choice else { return }
        put(RunWords.copy(runs, choice), on: board, said: "Copied, without your label, file name or model.")
    }
    func copyTemplate(to board: NSPasteboard = .general) {
        put(RunFile.template, on: board, said: "A blank file is on the clipboard. Save it as .json and replace the zeros with your means.")
    }
    private func put(_ text: String, on board: NSPasteboard, said: String) {
        board.clearContents()
        note = board.setString(text, forType: .string) ? said : "It could not be copied."
    }

    /// Reads one ordinary file, at most a byte more than allowed.
    nonisolated static func bytes(of url: URL) -> Result<Data, RunFileProblem> {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let handle = try? FileHandle(forReadingFrom: url) else { return .failure(.init(text: "That file could not be opened.")) }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: RunFile.mostBytes + 1) else { return .failure(.init(text: "That file is empty or could not be read.")) }
        return .success(data)
    }
}

struct CompareRunsPage: View {
    @ObservedObject var desk: RunDesk
    var chooseFile: () -> Void = {}
    @Environment(\.textScale) private var textScale

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Compare runs").scaledFont(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                small("How little chip power did a local model use while keeping the speed you need? This page only reads figures somebody measured. It changes no setting and starts no model.")
            }
            HStack {
                Button("Open my results…", action: chooseFile).keyboardShortcut("o", modifiers: .command)
                Button("Explore one M4 Max example") { desk.showExample() }.disabled(desk.showing == .example)
                if desk.mine != nil, desk.showing != .mine { Button("Back to my results") { desk.showMine() } }
            }
            if let p = desk.problem {
                Label { Text(p) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Ink.limited) }
                    .scaledFont(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if let w = desk.waiting { preview(w) }
            if let set = desk.runs, let choice = desk.choice {
                heading(set)
                goals
                Decision(set: set, choice: choice)
                RunTable(set: set, choice: choice)
                VStack(alignment: .leading, spacing: 3) {
                    small("The smaller figures are shares of the speed and power with limits off. Chip power was measured during generation.")
                    ForEach(RunWords.trust(set, choice), id: \.self) { small($0) }
                }
            } else if desk.waiting == nil {
                VStack(alignment: .leading, spacing: 6) {
                    small("Nothing is open. Your file stays on this Mac, is not copied anywhere, and is forgotten when you close this page.")
                    Button("Copy a blank results file") { desk.copyTemplate() }.controlSize(.small)
                }
            }
            if desk.runs != nil || desk.waiting != nil {
                Divider()
                HStack {
                    Button("Copy comparison") { desk.copy() }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(desk.runs == nil)
                    Button("Reset goal") { desk.resetGoal() }.keyboardShortcut("r", modifiers: .command).disabled(desk.goal == .start)
                    Button("Clear everything", role: .destructive) { desk.clear() }.keyboardShortcut(.delete, modifiers: [.command, .shift])
                }
            }
            if let n = desk.note { small(n) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: a new file

    private func preview(_ s: RunSet) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text("The file can be read: “\(s.cohort)”").scaledFont(.callout.weight(.semibold))
                small("Limits off and \(s.rows.count - 1) GPU target\(s.rows.count == 2 ? "" : "s")"
                      + (s.rows.count > 1 ? " (\(s.rows.compactMap(\.target).prefix(8).map { "\($0) %" }.joined(separator: ", "))\(s.rows.count > 9 ? ", …" : ""))" : "")
                      + ". \(s.targetKind.title).")
                Toggle("Every row comes from the same computer, system version, power source, model, quantization, context length, runtime and task.", isOn: $desk.comparable)
                    .toggleStyle(.checkbox).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Compare these runs") { desk.confirm() }.buttonStyle(.borderedProminent).disabled(!desk.comparable)
                    Button("Don’t use this file") { desk.dropWaiting() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(4)
        }
    }

    private func heading(_ s: RunSet) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(s.source == .example ? "Example: one M4 Max" : "Your results: \(s.cohort)").scaledFont(.headline).accessibilityAddTraits(.isHeader)
            small(s.source == .example ? RunExample.context : "\(s.targetKind.title). You confirmed that the rows can be compared.")
        }
    }

    // MARK: what is needed

    private var goals: some View {
        VStack(alignment: .leading, spacing: 8) {
            minimum("Keep at least", "of generation speed", $desk.goal.minGeneration, name: "Minimum generation speed")
            // One row where it fits; at the largest text sizes the minimum goes below.
            let prompts = Toggle("Also protect long prompts", isOn: $desk.goal.protectsPrompts).toggleStyle(.checkbox).fixedSize()
            if desk.goal.protectsPrompts {
                let least = minimum("at least", "of their speed", $desk.goal.minPrompt, name: "Minimum long-prompt speed")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { prompts; least }
                    VStack(alignment: .leading, spacing: 6) { prompts; least }
                }
            } else { prompts }
            small("In percent of the speed with limits off. A model can answer quickly and still take longer to read a long prompt.")
        }
    }

    private func minimum(_ before: String, _ after: String, _ value: Binding<Int>, name: String) -> some View {
        HStack(spacing: 6) {
            Text(before).fixedSize()
            TextField(name, value: value, format: .number.grouping(.never)).labelsHidden().multilineTextAlignment(.trailing).monospacedDigit()
                .textFieldStyle(.roundedBorder).frame(width: 48 * textScale).fixedSize(horizontal: false, vertical: true).accessibilityLabel(name + ", percent")
            Text("%")
            Stepper(name, value: value, in: RunGoal.range).labelsHidden().accessibilityValue("\(value.wrappedValue) percent")
            Text(after).fixedSize()
        }
    }

    private func small(_ text: String) -> some View {
        Text(text).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
    }
}

private struct Decision: View {
    let set: RunSet
    let choice: RunChoice
    @Environment(\.textScale) private var textScale

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text(RunWords.headline(choice)).scaledFont(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Text(RunWords.detail(choice, baseline: set.baseline)).scaledFont(.callout).fixedSize(horizontal: false, vertical: true)
                // Pictures of figures that are also in the text above and in the table.
                VStack(alignment: .leading, spacing: 6) {
                    bar("Generation", choice.chosen.generationKept, RunWords.keptGeneration(choice.chosen, choice.goal), mark: choice.goal.minGeneration, Palette.gpu)
                    bar("Long prompts", choice.chosen.promptKept, RunWords.keptPrompt(choice.chosen, choice.goal), mark: choice.goal.protectsPrompts ? choice.goal.minPrompt : nil, Palette.gpu)
                    bar("Chip power", choice.chosen.powerRatio, RunWords.percent(choice.chosen.powerRatio), mark: nil, .secondary)
                }
                .accessibilityHidden(true)
                Label(RunDesk.next(set.targetKind, staysAsIs: choice.staysAsIs), systemImage: "eye").scaledFont(.caption).foregroundStyle(Ink.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(4)
        }
    }

    /// Filled to its share of the figure with limits off; the line is the minimum asked for.
    private func bar(_ name: String, _ share: Double, _ figure: String, mark: Int?, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Text(name).scaledFont(.caption).frame(width: 80 * textScale, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(color).frame(width: g.size.width * min(max(share, 0), 1))
                    if let mark { Rectangle().fill(.primary).frame(width: 2).offset(x: (g.size.width - 2) * Double(mark) / 100) }
                }
            }
            .frame(height: 8)
            Text(figure).scaledFont(.caption.monospacedDigit()).frame(width: 56 * textScale, alignment: .trailing)
        }
    }
}

private struct RunTable: View {
    let set: RunSet
    let choice: RunChoice

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow { Text("Target"); Text("Generation"); Text("Long prompt"); Text("Chip power"); Text("Result") }
                .scaledFont(.caption.weight(.semibold))
            ForEach(choice.verdicts) { v in
                Divider()
                GridRow(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading) {
                        Text(RunWords.target(v.row.target)).fontWeight(v.reason == .chosen ? .bold : .regular)
                        faint(v.row.runs == 1 ? "1 run" : "mean of \(v.row.runs)")
                    }
                    cell("\(RunWords.number(v.row.generation, digits: 1)) tok/s", v, RunWords.keptGeneration(v, choice.goal), v.generationCertainty)
                    cell("\(RunWords.number(v.row.prompt, digits: 0)) tok/s", v, RunWords.keptPrompt(v, choice.goal), v.promptCertainty)
                    cell("\(RunWords.number(v.row.chipWatts, digits: 1)) W", v, RunWords.percent(v.powerRatio), v.powerCertainty)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: symbol(v.reason)).accessibilityHidden(true)
                        Text(RunWords.reason(v, in: choice)).fixedSize(horizontal: false, vertical: true)
                    }
                    .fontWeight(v.reason == .chosen ? .semibold : .regular)
                }
                .scaledFont(.caption.monospacedDigit())
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func symbol(_ r: RunVerdict.Reason) -> String {
        switch r { case .chosen: "checkmark.circle.fill"; case .higherPower, .samePower: "circle"; default: "xmark" }
    }
    private func cell(_ value: String, _ v: RunVerdict, _ share: String, _ certainty: RunVerdict.Certainty?) -> some View {
        VStack(alignment: .leading) {
            Text(value)
            if v.row.target != nil { faint(share + (certainty == .withinSpread ? ", uncertain" : "")) }
        }
    }
    private func faint(_ text: String) -> some View { Text(text).foregroundStyle(Ink.muted) }
}

/// Opens the page from Settings → AI models.
struct CompareRunsButton: View {
    /// The sheet needs the text size only; the page itself is given nothing of the app.
    let textSize: TextSize
    @ObservedObject var sheets: OpenSheets
    var body: some View {
        Button("Compare runs…") { sheets.runs = RunDesk() }
            .sheet(isPresented: sheets.isOpen(\.runs)) {
                if let desk = sheets.runs {
                    PageSheet(done: { sheets.runs = nil }) { CompareRunsPage(desk: desk, chooseFile: { choose(into: desk) }) }.appAccessibility(textSize)
                }
            }
    }
    /// Only the file the person picks is read.
    private func choose(into desk: RunDesk) {
        let panel = NSOpenPanel()
        panel.message = "Choose a comparison file (perflimiter.comparison.v1)."
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        switch RunDesk.bytes(of: url) {
        case .success(let data): desk.take(data)
        case .failure(let p): desk.couldNotOpen(p.text)
        }
    }
}
