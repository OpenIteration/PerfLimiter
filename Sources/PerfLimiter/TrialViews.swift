// TrialViews.swift: "did it help?". The person's own task, run in turns with their own setting and
// with one limit changed; their setting is put back at the end unless they choose to keep the limit.
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared

struct TrialControl: Hashable {
    var gpu: Bool, level: Int
    var title: String { "\(gpu ? "GPU limit" : "CPU limit") \(level) %" }
    static let choices = [true, false].flatMap { gpu in [80, 60, 40].map { TrialControl(gpu: gpu, level: $0) } }

    /// Why this limit cannot be tried against the setting in `config`; nil when it can.
    func unavailable(config: LimitConfig, hasGPUCap: Bool, status: HelperStatus?) -> String? {
        let own = Levels(config)
        if gpu {
            if !hasGPUCap { return "This Mac’s GPU driver has no power target, so there is no GPU limit to try." }
            if status?.undocumentedHeld == true { return OSGate.reason }
            if status?.fields?.contains(where: { $0.key.field == "gpu.cap" && $0.switchedOff == true }) == true {
                return "The GPU limit is switched off under “What PerfLimiter has changed”."
            }
        } else {
            let rule = config.cpuRule(level: level)
            if !rule.pausesApps, !rule.asksForLowPowerMode {
                return "With your settings this CPU limit would change nothing: the time budget is off and Low Power Mode is not asked for at this level."
            }
        }
        if own.effective == own.trying(gpu: gpu, level: level).effective { return "Your setting has this limit already, so there is nothing to compare." }
        return nil
    }

    /// Whether this limit switches Low Power Mode by itself, from the setting in `config`.
    func switchesLowPower(config: LimitConfig) -> Bool {
        let own = Levels(config)
        // With the limits off nothing asks for it, whatever the slider and the threshold say.
        return (own.on && config.cpuRule(level: own.effective.cpu).asksForLowPowerMode)
            != config.cpuRule(level: own.trying(gpu: gpu, level: level).cpu).asksForLowPowerMode
    }
}

extension Levels {
    init(_ c: LimitConfig) { self.init(on: c.enabled, cpu: c.cpuLevel, gpu: c.gpuLevel, linked: c.linked) }
}

/// Runs a `TaskTrial` with whatever it is given to work with, so that tests need no app and no Mac.
@MainActor final class TrialModel: ObservableObject {
    struct Hands {
        /// Put the limit on (true) or the person's own setting back for a run without it (false).
        var set: (Bool) -> Void
        /// The person's own setting, exactly as it was.
        var restore: () -> Void
        /// Whether the limits are still as the trial last left them.
        var untouched: () -> Bool = { true }
        /// After a change by hand: what only the trial had changed goes back, the change stays.
        var takeBack: () -> Void = {}
        /// The same for the slider positions alone, switching nothing on or off: for when everything
        /// is being released or Optimize takes over.
        var slidersBack: () -> Void = {}
        /// The person's own setting in words, and whether the chosen limit switches Low Power Mode.
        var about: () -> (own: String, switchesLowPower: Bool) = { ("", false) }
        /// Why the limit is not shown to be in force; nil when it is.
        var inForce: () -> String? = { nil }
        /// The next limit set is the person's own request (Start comparing, Keep), so it may manage again
        /// what they had taken back. Every other switch between runs is the comparison's.
        var asPerson: () -> Void = {}
        /// Controls the person has taken back, by title.
        var takenBack: () -> Set<String> = { [] }
        /// Whether a limit set now would stay. While something else holds the limits it would not.
        var canKeep: () -> Bool = { true }
        /// The app is quitting: hand the restored setting to the helper before returning.
        var deliver: () -> Void = {}
        var now: () -> Double
        var date: () -> Date
        var conditions: () -> ComparisonConditions
        var power: (Date, Date) -> [TaskTrial.TracePoint]
    }
    @Published private(set) var trial: TaskTrial?
    @Published var choice = TrialControl.choices[1]
    /// The question before anything is changed.
    @Published var asking = false
    /// What a chosen results file said.
    @Published var imported: [String] = []
    private let hands: Hands
    private var runStarted = Date()
    private var runStartedAt = 0.0
    /// Taken back before this comparison and not managed since: no news.
    private var takenBefore: Set<String> = []

    init(hands: Hands) { self.hands = hands }

    var underWay: Bool { trial?.wantsSetting != nil }
    /// A run is being timed right now.
    var timing: Bool { trial?.phase == .running }

    func begin() {
        asking = false
        let about = hands.about()
        takenBefore = hands.takenBack()
        hands.asPerson()
        trial = TaskTrial(setting: choice.title, conditions: hands.conditions(), own: about.own, switchesLowPower: about.switchesLowPower)
        follow()
    }
    func start() {
        guard stillOurs() else { return }
        runStarted = hands.date(); runStartedAt = hands.now()
        trial?.start(now: runStartedAt, conditions: hands.conditions())
        if !underWay { follow() }
    }
    func finishRun() {
        guard stillOurs() else { return }
        // A run that counts, with the limit: it must have been in force.
        if trial?.phase == .running, trial?.wantsSetting == true, hands.now() - runStartedAt >= TaskTrial.shortestRun, let why = hands.inForce() {
            trial?.cancel(because: why)
        } else {
            trial?.finish(now: hands.now(), conditions: hands.conditions(), power: hands.power(runStarted, hands.date()))
        }
        follow()
    }
    func stop() { guard underWay, stillOurs() else { return }; trial?.cancel(); follow() }
    /// The person released everything or started Optimize: that choice stands, and the trial is over.
    func abandon() {
        guard underWay else { return }
        trial?.cancel(because: "You changed a setting, and that choice stays.")
        hands.slidersBack()
    }
    private func stillOurs() -> Bool {
        let was = underWay
        if underWay, !hands.untouched() {
            trial?.cancel(because: "A setting was changed during the comparison. That change stays, and what only the comparison had changed is put back.")
            hands.takeBack()
            return false
        }
        lookForChangesByHand()
        return underWay == was
    }
    /// Called with every answer of the helper: a control changed by hand ends the comparison at once.
    func lookForChangesByHand() {
        guard underWay else { return }
        let taken = hands.takenBack()
        let new = taken.subtracting(takenBefore)
        takenBefore.formIntersection(taken)
        guard let what = new.sorted().first else { return }
        trial?.cancel(because: "\(what) was changed during the comparison. That change stays, and what only the comparison had changed is put back.")
        hands.takeBack()
    }
    /// Only after the trial: the limit stays on because the person asked for it.
    func keep() { guard !underWay, trial != nil, hands.canKeep() else { return }; hands.asPerson(); hands.set(true); trial = nil }
    func close() { if underWay { stop() }; trial = nil }
    /// The app is quitting: never leave a half-finished trial's limit behind. Called before the
    /// goodbye, after which the helper takes nothing more from this app.
    func quitting() {
        if underWay { stop() }
        if trial != nil { hands.deliver() }
    }

    /// Sets what the next run needs; with no next run, the person's setting comes back.
    private func follow() {
        if let with = trial?.wantsSetting { hands.set(with) } else if trial != nil { hands.restore() }
    }
}

/// The switching itself, over whatever holds the limits, so that tests need no app and no Mac.
@MainActor final class TrialSwitch {
    private let levels: () -> Levels
    private let sliders: (Levels) -> Void
    private let enable: (Bool) -> Void
    /// Says about the request just made: nobody asked for it now; it puts the person's setting back.
    private let mark: (_ automatic: Bool, _ own: Bool) -> Void
    /// The next limit is set because the person asked.
    private var byPerson = false
    /// The person's setting from before the trial, and the limit under trial.
    private let own: () -> Levels?
    private let control: () -> TrialControl?
    /// Optimize sets the levels then, and they are never written over.
    private let optimizing: () -> Bool
    /// The limits as the trial last left them.
    private var left: Levels?

    init(levels: @escaping () -> Levels, sliders: @escaping (Levels) -> Void, enable: @escaping (Bool) -> Void,
         mark: @escaping (_ automatic: Bool, _ own: Bool) -> Void = { _, _ in },
         own: @escaping () -> Levels?, control: @escaping () -> TrialControl?, optimizing: @escaping () -> Bool = { false }) {
        self.levels = levels; self.sliders = sliders; self.enable = enable; self.mark = mark
        self.own = own; self.control = control; self.optimizing = optimizing
    }

    var untouched: Bool { !optimizing() && (left == nil || left == levels()) }
    func set(_ with: Bool) {
        guard with, let t = control() else { restore(); return }
        guard !optimizing() else { byPerson = false; return }
        apply(levels().trying(gpu: t.gpu, level: t.level), automatic: !byPerson, own: false)
        byPerson = false
    }
    func asPerson() { byPerson = true }
    /// What only the trial had changed goes back; what was changed by hand stays.
    func restore() { if !optimizing(), let l = back() { apply(l, automatic: true, own: true) } }
    /// The same for the slider positions alone.
    func slidersBack() { if !optimizing(), let l = back() { sliders(l); left = levels() } }

    private func back() -> Levels? { own().map { levels().puttingBack($0, leftAs: left) } }
    private func apply(_ l: Levels, automatic: Bool, own: Bool) { sliders(l); mark(automatic, own); enable(l.on); left = levels() }
}

/// What stands in the way of a comparison, and of keeping its limit afterwards.
enum TrialObstacle: CaseIterable {
    case helper, optimize, goal, profiles, measuring, sustained

    /// Before a comparison.
    var toCompare: String {
        switch self {
        case .helper: return "Comparing needs the helper: Settings → Helper."
        case .optimize, .goal, .profiles: return "\(action), so that only one thing changes between runs."
        case .measuring, .sustained: return "\(action)."
        }
    }
    /// After it, when there are no runs left to speak of.
    func toKeep(_ setting: String) -> String { "\(setting) cannot be kept now. \(action)." }

    private var action: String {
        switch self {
        case .helper: return "Limits need the helper: Settings → Helper"
        case .optimize: return "Turn Optimize off first"
        case .goal: return "Stop the goal first"
        case .profiles: return "Turn automatic profiles off first"
        case .measuring: return "A measurement is running"
        case .sustained: return "Turn Sustained performance off first"
        }
    }
}

extension AppModel {
    var trialUnavailable: TrialObstacle? {
        if !helperReachable { return .helper }
        if optimizeOn { return .optimize }
        if goals.run != nil { return .goal }
        if profiles.settings.automatic { return .profiles }
        if checking || calibrating { return .measuring }
        if overclockOn { return .sustained }
        return nil
    }

    func beginTrial(_ control: TrialControl) {
        guard trialUnavailable == nil, control.unavailable(config: config, hasGPUCap: chip.hasGPUPowerCap, status: helperStatus) == nil,
              !control.gpu || mayUse(.gpuPower) else { return }
        trialControl = control; trialOriginal = config
        trials.begin()
    }

    func trialHands() -> TrialModel.Hands {
        let limits = TrialSwitch(
            levels: { [weak self] in self.map { Levels($0.config) } ?? Levels(on: false, cpu: 100, gpu: 100) },
            sliders: { [weak self] l in self?.update { c in c.linked = l.linked; c.cpuLevel = l.cpu; c.gpuLevel = l.gpu } },
            enable: { [weak self] on in self?.setEnabled(on, byItself: true) },
            mark: { [weak self] automatic, own in
                guard let self, !self.optimizeOn else { return }
                self.config.automatic = automatic ? true : nil; self.config.ownLevels = automatic && own ? true : nil
            },
            own: { [weak self] in self?.trialOriginal.map { Levels($0) } },
            control: { [weak self] in self?.trialControl },
            optimizing: { [weak self] in self?.optimizeOn ?? false })
        return .init(
            set: { limits.set($0) },
            restore: { limits.restore() },
            untouched: { limits.untouched },
            takeBack: { limits.restore() },
            slidersBack: { limits.slidersBack() },
            about: { [weak self] in
                guard let self, let t = self.trialControl else { return ("", false) }
                return (Levels(self.config).words, t.switchesLowPower(config: self.config))
            },
            inForce: { [weak self] in
                guard let self, let t = self.trialControl else { return nil }
                guard self.helperReachable, let s = self.helperStatus else { return "The helper stopped answering." }
                return s.limitMissing(gpu: t.gpu, level: t.level)
            },
            asPerson: { limits.asPerson() },
            takenBack: { [weak self] in
                Set((self?.helperStatus?.fields ?? []).filter { ["gpu.cap", "power.mode"].contains($0.key.field) && $0.state == .userOverride }.map(\.title))
            },
            canKeep: { [weak self] in self?.trialUnavailable == nil },
            deliver: { [weak self] in
                guard let self, self.helperReachable else { return }
                self.applyWork?.cancel(); self.applyWork = nil
                self.helper.applyAndWait(self.config)
            },
            now: { ProcessInfo.processInfo.systemUptime },
            date: { Date() },
            conditions: { [weak self] in
                let p = ProcessInfo.processInfo
                return ComparisonConditions(onAC: self?.sample.onAC ?? true, lowPowerMode: p.isLowPowerModeEnabled,
                                            hot: p.thermalState == .serious || p.thermalState == .critical, system: p.operatingSystemVersionString)
            },
            power: { [weak self] from, to in self?.history.measuredPower(from: from, to: to) ?? [] })
    }
}

struct TrialSection: View {
    @ObservedObject var trials: TrialModel
    var unavailable: TrialObstacle?
    /// Why the chosen limit cannot be tried.
    var unfit: (TrialControl) -> String? = { _ in nil }
    var begin: (TrialControl) -> Void

    var body: some View {
        Section {
            if let t = trials.trial {
                if let with = t.wantsSetting { running(t, with: with) } else { outcome(t) }
            } else {
                Text("Run one task of your own three times with your setting as it is and three times with one limit changed, in turns, and see whether it helped. Nothing is compared until you ask.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                if let why = unavailable {
                    Text(why.toCompare).scaledFont(.caption).foregroundStyle(Ink.muted)
                } else {
                    Picker("Compare your setting with", selection: $trials.choice) {
                        ForEach(TrialControl.choices, id: \.self) { Text($0.title).tag($0) }
                    }
                    if let why = unfit(trials.choice) {
                        Text(why).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                    } else if trials.asking {
                        Text("PerfLimiter will switch \(trials.choice.title) on and off between your six runs and put your own setting back at the end. You start and end each run.")
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Start comparing") { begin(trials.choice) }.buttonStyle(.borderedProminent)
                            Button("Cancel") { trials.asking = false }
                        }
                    } else {
                        Button("Compare…") { trials.asking = true }
                    }
                }
            }
            Button("Read a results file…") { chooseResults() }.controlSize(.small)
                .help("A PresentMon frame log, llm-benchmark.py rows or an Ollama response. Only numbers and names are shown; nothing is kept or sent.")
            ForEach(trials.imported, id: \.self) { Text($0).scaledFont(.caption.monospacedDigit()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
        } header: { Text("Did it help?") }
    }

    private func chooseResults() {
        let p = NSOpenPanel()
        p.canChooseFiles = true; p.canChooseDirectories = false; p.prompt = "Read"
        guard p.runModal() == .OK, let u = p.url else { return }
        let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? Int.max
        let data = size <= ResultImport.mostBytes ? try? Data(contentsOf: u) : nil
        trials.imported = data.map(ResultImport.summary) ?? ["That file could not be read, or is too large."]
    }

    @ViewBuilder private func running(_ t: TaskTrial, with: Bool) -> some View {
        Text("Run \(t.runs.count + 1) of \(t.total): \(with ? "with \(t.setting)" : "with your own setting").").bold()
        Text(t.phase == .running ? "Press Task finished the moment your task ends." : "Get your task ready, press Start and begin it.")
            .scaledFont(.caption).foregroundStyle(Ink.muted)
        HStack {
            if t.phase == .running { Button("Task finished") { trials.finishRun() }.buttonStyle(.borderedProminent) }
            else { Button("Start") { trials.start() }.buttonStyle(.borderedProminent) }
            Button("Stop and put my setting back") { trials.stop() }
        }
    }

    @ViewBuilder private func outcome(_ t: TaskTrial) -> some View {
        ForEach(t.answer, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
        if let pair = TrialTraces.lastPair(t.runs) { TrialTraces(without: pair.without, with: pair.with) }
        if t.phase == .finished {
            Text("Your own setting is back.").scaledFont(.caption).foregroundStyle(Ink.muted)
            if let why = unavailable {
                Text(why.toKeep(t.setting)).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        HStack {
            if t.phase == .finished, unavailable == nil { Button("Keep \(t.setting)") { trials.keep() } }
            Button("Copy report") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t.report, forType: .string) }
            Button("Done") { trials.close() }
        }
    }
}

/// The power of the last pair on one time axis and one scale: the dashed line is the run without.
struct TrialTraces: View {
    var without: TaskTrial.Run, with: TaskTrial.Run

    static func lastPair(_ runs: [TaskTrial.Run]) -> (without: TaskTrial.Run, with: TaskTrial.Run)? {
        for r in runs.reversed() where !r.trace.isEmpty {
            if let other = runs.last(where: { $0.pair == r.pair && $0.withSetting != r.withSetting && !$0.trace.isEmpty }) {
                return r.withSetting ? (other, r) : (r, other)
            }
        }
        return nil
    }

    var body: some View {
        let span = max(without.seconds, with.seconds, 1), top = max((without.trace + with.trace).map(\.watts).max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 2) {
            // Plain shapes, not a Canvas (see HistoryChart).
            ZStack {
                PowerTrace(points: without.trace, span: span, top: top).stroke(Color.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                PowerTrace(points: with.trace, span: span, top: top).stroke(Palette.gpu, style: StrokeStyle(lineWidth: 1.5))
            }
            .frame(height: 60)
            Text(String.localizedStringWithFormat("Power in the last pair, up to %.0f W over %.0f s. Dashed: your own setting.", top, span))
                .scaledFont(.caption2).foregroundStyle(Ink.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PowerTrace: Shape {
    let points: [TaskTrial.TracePoint], span: Double, top: Double
    func path(in r: CGRect) -> Path {
        var p = Path()
        for (i, t) in points.enumerated() {
            let at = CGPoint(x: t.at / span * r.width, y: r.height - t.watts / top * (r.height - 2))
            if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
        }
        return p
    }
}
