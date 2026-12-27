// CompareJobsViews.swift — "Compare jobs": enter export, compile and light-use results and see what may be
// said from them (Trials.swift in core). Nothing here changes a setting of the Mac.
import SwiftUI
import PerfLimiterShared

/// The entered results and the form in front of them.
@MainActor final class TrialBook: ObservableObject {
    @Published private(set) var trials: [Trial] = []
    @Published var kind = TrialKind.export { didSet { if kind != oldValue { chooseWhatToCompare() } } }
    @Published var job = "" { didSet { if job != oldValue { chooseWhatToCompare() } } }
    @Published var cpu = 100
    @Published var gpu = 100
    @Published var pair = 1
    @Published var onBattery = false
    @Published var brightness = ""
    /// Seconds for a job, minutes for light use.
    @Published var time = ""
    @Published var wattHours = ""
    @Published var chargeStart = ""
    @Published var chargeEnd = ""
    @Published var finished = true
    @Published var hot = false
    @Published var baseline = TrialSetting()
    @Published var candidate = TrialSetting()
    @Published var note: String?
    private let store: TrialStore?
    /// False when the file is there but cannot be read: it is then left as it is.
    private var writable = true

    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PerfLimiter/trials.json")
    }

    /// `store` is nil in a run that may write nothing.
    init(store: TrialStore?) {
        self.store = store
        if let store {
            if let t = store.load() { trials = t }
            else { writable = false; note = "The saved results could not be read, so nothing will be written over them." }
        }
        if let last = trials.last { kind = last.kind; job = last.job }
        chooseWhatToCompare()
    }

    /// One entry per job: the comparison does not tell capitals apart.
    var jobs: [String] { trials.filter { $0.kind == kind }.map(\.job).reduce(into: []) { list, job in if !list.contains(where: { $0.lowercased() == job.lowercased() }) { list.append(job) } } }
    var ofThisJob: [Trial] { trials.filter { $0.kind == kind && $0.job.lowercased() == job.trimmingCharacters(in: .whitespaces).lowercased() } }
    var settings: [TrialSetting] { ofThisJob.map(\.setting).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    var report: TrialReport? {
        settings.count < 2 ? nil : TrialComparison.report(trials, kind: kind, job: job, baseline: baseline, candidate: candidate)
    }

    private func chooseWhatToCompare() {
        let s = settings
        baseline = s.first { $0 == TrialSetting() } ?? s.first ?? TrialSetting()
        candidate = s.first { $0 != baseline } ?? baseline
    }

    private static func number(_ text: String) -> Double? { Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }
    /// "1,200" seconds are twelve hundred, as in the Apps window; "0,5" is still a half.
    private static func duration(_ text: String) -> Double? {
        text.trimmingCharacters(in: .whitespaces).hasPrefix("0,") ? number(text) : NumberEntry.parse(text)
    }

    func add() {
        let name = job.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { note = "Say what was done."; return }
        guard let level = Self.number(brightness), (0...100).contains(level) else { note = "Brightness is a number from 0 to 100."; return }
        guard let t = Self.duration(time), t.isFinite, t > 0 else { note = kind == .lightUse ? "Give the length in minutes." : "Give the time in seconds."; return }
        var energy: Double?
        if kind != .lightUse, !wattHours.trimmingCharacters(in: .whitespaces).isEmpty {
            if NumberEntry.unclearComma(wattHours) { note = NumberEntry.commaQuestion; return }
            guard let w = Self.number(wattHours), w.isFinite, w > 0 else { note = "Energy is a number of watt-hours, or left empty."; return }
            energy = w
        }
        var start: Int?, end: Int?
        if kind == .lightUse {
            guard let a = Int(chargeStart), let b = Int(chargeEnd), (0...100).contains(a), (0...100).contains(b), b <= a else {
                note = "Give the charge at the start and at the end, in percent."; return
            }
            start = a; end = b
        }
        let trial = Trial(kind: kind, job: name, setting: TrialSetting(cpu: cpu, gpu: gpu), pair: pair, onBattery: kind == .lightUse || onBattery,
                          brightness: Int(level.rounded()), seconds: kind == .lightUse ? t * 60 : t, wattHours: energy,
                          batteryStart: start, batteryEnd: end, completed: finished, hot: hot)
        let unsaved = keep(trials + [trial])
        time = ""; wattHours = ""; chargeStart = ""; chargeEnd = ""; finished = true; hot = false
        chooseWhatToCompare()
        note = Self.say(trial.problem.map { "Added, but it will not be counted: \($0)." } ?? "Added.", unsaved)
    }

    func delete(_ id: UUID) {
        let unsaved = keep(trials.filter { $0.id != id })
        chooseWhatToCompare()
        note = unsaved.map { Self.say("Deleted.", $0) }
    }

    /// What was done, and why it will not last if it was not saved.
    private static func say(_ done: String, _ unsaved: String?) -> String {
        unsaved.map { "\(done) But it was not saved, and lasts only until you press Done: \($0)" } ?? done
    }

    /// Why the results could not be saved; nil when they were.
    private func keep(_ new: [Trial]) -> String? {
        trials = Array(new.suffix(TrialStore.limit))
        guard let store else { return "This run of PerfLimiter saves nothing." }
        guard writable else { return "The saved results could not be read, and nothing is written over them." }
        do { try store.save(trials); return nil } catch { return error.localizedDescription }
    }
}

struct TrialPage: View {
    @ObservedObject var book: TrialBook

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Compare one job at two settings").scaledFont(.headline).accessibilityAddTraits(.isHeader)
            Text("Run the same job with each setting, at least three pairs, taking turns at which goes first. Keep the power source and brightness the same. Enter what you measured; PerfLimiter runs nothing and changes nothing here. The results are kept in a file on this Mac until you delete them.")
                .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            Picker("Kind of work", selection: $book.kind) { ForEach(TrialKind.allCases, id: \.self) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented)
            result
            Divider()
            form
            if !book.ofThisJob.isEmpty { Divider(); entered }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var result: some View {
        if book.jobs.count > 1 {
            Picker("Job", selection: $book.job) {
                ForEach(book.jobs, id: \.self) { Text($0).tag($0) }
                if !book.jobs.contains(book.job) { Text("New job").tag(book.job) }
            }
        }
        if let r = book.report {
            HStack {
                Picker("Compare", selection: $book.baseline) { ForEach(book.settings, id: \.self) { Text($0.title).tag($0) } }
                Picker("with", selection: $book.candidate) { ForEach(book.settings, id: \.self) { Text($0.title).tag($0) } }
            }
            Text(r.headline).scaledFont(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            ForEach(r.details + r.runtime, id: \.self) { line($0) }
            if let s = r.suggestion { Text(s).scaledFont(.caption).fixedSize(horizontal: false, vertical: true) }
            ForEach(r.leftOut, id: \.self) { Text("Not counted. \($0)").scaledFont(.caption).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true) }
        } else {
            line("Enter results for two settings of the same job to compare them.")
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("What was done (the same words for the same job)", text: $book.job)
            HStack {
                Picker("CPU", selection: $book.cpu) { ForEach(Array(stride(from: 100, through: 10, by: -10)), id: \.self) { Text("\($0) %").tag($0) } }
                Picker("GPU", selection: $book.gpu) { ForEach(Array(stride(from: 100, through: 10, by: -10)), id: \.self) { Text("\($0) %").tag($0) } }
                Stepper("Pair \(book.pair)", value: $book.pair, in: 1...99)
            }
            HStack {
                TextField(book.kind == .lightUse ? "Length, minutes" : "Time, seconds", text: $book.time)
                TextField("Brightness, %", text: $book.brightness)
                if book.kind == .lightUse {
                    TextField("Charge at start, %", text: $book.chargeStart)
                    TextField("at end, %", text: $book.chargeEnd)
                } else {
                    TextField("Energy, Wh (if measured)", text: $book.wattHours)
                }
            }
            HStack {
                if book.kind != .lightUse { Toggle("On battery", isOn: $book.onBattery) }
                Toggle("It finished", isOn: $book.finished)
                Toggle("The Mac got hot", isOn: $book.hot)
                Spacer()
                Button("Add result") { book.add() }
            }
            if let n = book.note { line(n) }
        }
        .textFieldStyle(.roundedBorder)
    }

    private var entered: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Entered for this job").scaledFont(.caption.weight(.semibold)).accessibilityAddTraits(.isHeader)
            ForEach(book.ofThisJob) { t in
                HStack {
                    line(Self.describe(t))
                    Spacer()
                    Button("Delete") { book.delete(t.id) }.controlSize(.small).accessibilityLabel("Delete \(Self.describe(t))")
                }
            }
        }
    }

    static func describe(_ t: Trial) -> String {
        var s = "Pair \(t.pair) · \(t.setting.title) · "
        if t.kind == .lightUse {
            s += String(format: "%.0f min", t.seconds / 60)
            if let a = t.batteryStart, let b = t.batteryEnd { s += " · \(a) % to \(b) %" }
        } else {
            s += String(format: "%.0f s", t.seconds)
            if let w = t.wattHours { s += String.localizedStringWithFormat(" · %.2f Wh", w) }
        }
        s += " · brightness \(t.brightness) % · \(t.onBattery ? "battery" : "adapter")"
        if !t.completed { s += " · did not finish" }
        if t.hot { s += " · hot" }
        return s
    }

    private func line(_ text: String) -> some View {
        Text(text).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// Opens the comparison from the History page.
struct TrialButton: View {
    @EnvironmentObject var model: AppModel
    var body: some View { TrialSheetButton(sheets: model.openSheets, textSize: model.textSize) }
}

private struct TrialSheetButton: View {
    @ObservedObject var sheets: OpenSheets
    let textSize: TextSize
    var body: some View {
        Button("Compare jobs…") {
            sheets.jobs = TrialBook(store: HelperClient.readOnly ? nil : TrialStore(url: TrialBook.file))
        }
        .sheet(isPresented: sheets.isOpen(\.jobs)) {
            if let book = sheets.jobs {
                PageSheet(done: { sheets.jobs = nil }) { TrialPage(book: book) }.appAccessibility(textSize)
            }
        }
    }
}

/// A scrolling page with a Done button under it.
struct PageSheet<Content: View>: View {
    let done: () -> Void
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            ScrollView { content().padding(16) }
            Divider()
            HStack { Spacer(); Button("Done", action: done).keyboardShortcut(.cancelAction) }.padding(10)
        }
        .frame(width: 600, height: 520)
    }
}
