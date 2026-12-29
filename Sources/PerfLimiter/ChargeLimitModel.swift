// ChargeLimitModel.swift: the control for the highest charge. It looks when its page is open and asks for a change only when Set Limit is pressed.
import SwiftUI
import AppKit
import PerfLimiterCore

/// One command: a fixed tool, its words one by one, no shell in between.
protocol ChargeRunner: Sendable {
    func has(_ tool: String) -> Bool
    func run(_ tool: String, _ words: [String], within seconds: Double) async -> ChargeAnswer
}
struct ChargeAnswer: Equatable, Sendable {
    enum End: Equatable, Sendable { case exit(Int32), tooLong, notStarted }
    var end: End, out = "", errors = ""
    var good: Bool { end == .exit(0) }
}

struct RealChargeRunner: ChargeRunner {
    func has(_ tool: String) -> Bool { FileManager.default.isExecutableFile(atPath: tool) }
    func run(_ tool: String, _ words: [String], within seconds: Double) async -> ChargeAnswer {
        // Picture and test runs never reach a real battery.
        guard !HelperClient.readOnly else { return ChargeAnswer(end: .notStarted) }
        return await Self.start(tool, words, within: seconds)
    }
    /// Reads both pipes while the tool runs, and stops it when it takes too long.
    static func start(_ tool: String, _ words: [String], within seconds: Double) async -> ChargeAnswer {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process(), out = Pipe(), err = Pipe(), ended = DispatchSemaphore(value: 0), read = DispatchGroup()
                p.executableURL = URL(fileURLWithPath: tool); p.arguments = words
                p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = err
                p.terminationHandler = { _ in ended.signal() }
                guard (try? p.run()) != nil else { done.resume(returning: ChargeAnswer(end: .notStarted)); return }
                final class Box: @unchecked Sendable { var data = Data() }
                let a = Box(), b = Box()
                for (pipe, box) in [(out, a), (err, b)] { DispatchQueue.global(qos: .utility).async(group: read) { box.data = pipe.fileHandleForReading.readDataToEndOfFile() } }
                var late = false
                if ended.wait(timeout: .now() + seconds) == .timedOut {
                    late = true; p.terminate()
                    if ended.wait(timeout: .now() + 2) == .timedOut { kill(p.processIdentifier, SIGKILL); _ = ended.wait(timeout: .now() + 2) }
                }
                // Something the tool started may still hold the pipe open; it is not waited for.
                let whole = read.wait(timeout: .now() + 2) == .success
                done.resume(returning: ChargeAnswer(end: late ? .tooLong : .exit(p.terminationStatus), out: whole ? String(decoding: a.data, as: UTF8.self) : "", errors: whole ? String(decoding: b.data, as: UTF8.self) : ""))
            }
        }
    }
}

@MainActor final class ChargeLimitModel: ObservableObject {
    enum Found: Equatable {
        case looking
        case ready(ChargeLimitRoute)
        /// Nothing here can set it, and why.
        case cannot(String)
    }
    enum Step: Equatable { case idle, asking(Int), set(Int), asked(Int), failed(String) }
    struct Asked: Codable, Equatable { var percent: Int, at: Date }
    /// Charging was stopped with one press: the limit that did it, and the one from before.
    struct Stopped: Codable, Equatable { var at: Int, before: Int }

    @Published private(set) var found = Found.looking
    @Published private(set) var batt: BattStatus?
    @Published private(set) var readAt: Date?
    @Published private(set) var step = Step.idle
    /// Where the slider stands. Moving it does nothing else.
    @Published var chosen: Int?
    /// The last request a shortcut carried out without an error. macOS does not say what is set now.
    @Published private(set) var lastAsked: Asked?

    private let runner: ChargeRunner, defaults: UserDefaults, offered: Bool
    private var turn = 0
    static let key = "charge.lastAsked", stoppedKey = "charge.stopped"
    @Published private(set) var stopped: Stopped? {
        didSet { if stopped != oldValue { if let s = stopped, let d = try? JSONEncoder().encode(s) { defaults.set(d, forKey: Self.stoppedKey) } else { defaults.removeObject(forKey: Self.stoppedKey) } } }
    }

    init(runner: ChargeRunner = RealChargeRunner(), defaults: UserDefaults = .standard, version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) {
        self.runner = runner; self.defaults = defaults
        offered = AppleChargeLimit.offered(major: version.majorVersion, minor: version.minorVersion)
        lastAsked = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Asked.self, from: $0) }.flatMap { ChargeLimitPlan.apple.contains($0.percent) ? $0 : nil }
        stopped = defaults.data(forKey: Self.stoppedKey).flatMap { try? JSONDecoder().decode(Stopped.self, from: $0) }
    }

    private var tool: String? { ChargeLimitPlan.battPlaces.first(where: runner.has) }
    var choices: [Int] { if case .ready(let r) = found { return ChargeLimitPlan.choices(r) }; return [] }
    var isBatt: Bool { if case .ready(.batt) = found { return true }; return false }
    /// The shortcut for this choice has still to be made.
    var missingShortcut: String? {
        guard case .ready(.shortcuts(let made)) = found, let c = chosen, !made.contains(c) else { return nil }
        return ChargeLimitPlan.shortcutName(c)
    }
    var busy: Bool { if case .asking = step { return true }; return false }
    func canSet(simulated: Bool) -> Bool {
        guard !simulated, !busy, let c = chosen, choices.contains(c), missingShortcut == nil else { return false }
        return !(isBatt && (batt?.limit == c || batt?.calibrating == true))
    }

    /// Whether the way back to a full charge is open: batt holds a limit, or the shortcut for 100 % is there.
    func canFree(simulated: Bool) -> Bool {
        guard !simulated, !busy, choices.contains(100), case .ready(let r) = found else { return false }
        switch r {
        case .batt: return batt.map { $0.limit < 100 && !$0.calibrating } ?? false
        case .shortcuts(let made): return made.contains(100)
        }
    }
    /// One press, one request for 100 %.
    func free(simulated: Bool) async {
        guard canFree(simulated: simulated) else { return }
        chosen = 100; await set(simulated: simulated)
    }

    /// Charging can be stopped where it is, also on the power adapter. Only batt can do that.
    func canStop(simulated: Bool) -> Bool { !simulated && !busy && isBatt && batt?.calibrating == false && batt.flatMap(ChargeLimitPlan.stop) != nil }
    /// One press: the charge is read again, and the limit goes to it. The Mac goes on running from the adapter.
    func stop(simulated: Bool) async {
        guard canStop(simulated: simulated), let from = batt.flatMap(ChargeLimitPlan.stop) else { return }
        await press(from) { ChargeLimitPlan.stop($0) } then: { [weak self] v, was in if self?.batt?.limit == v { self?.stopped = Stopped(at: v, before: was.limit) } }
    }
    func canGoOn(simulated: Bool) -> Bool { !simulated && !busy && isBatt && stopped != nil && batt?.calibrating == false }
    /// Back to the limit from before the stop, unless another one was chosen since.
    func goOn(simulated: Bool) async {
        guard canGoOn(simulated: simulated), let s = stopped else { return }
        await press(s.before) { $0.limit == s.at ? s.before : nil }
    }
    /// To 100 % one time, by batt: it goes back to the limit by itself.
    func canChargeOnce(simulated: Bool) -> Bool { !simulated && !busy && isBatt && batt.map { $0.canLimit && !$0.calibrating && !$0.once && $0.limit < 100 && ($0.charge ?? 0) < 100 } ?? false }
    func canCancelOnce(simulated: Bool) -> Bool { !simulated && !busy && isBatt && batt?.once == true && batt?.calibrating == false }
    func chargeOnce(_ on: Bool, simulated: Bool) async {
        guard on ? canChargeOnce(simulated: simulated) : canCancelOnce(simulated: simulated), let tool, let was = batt else { return }
        turn += 1; step = .asking(on ? 100 : was.limit)
        let a = await runner.run(tool, ["charge", on ? "full" : "cancel"], within: 30)
        step = .idle; await look()
        if !a.good { step = .failed(why(a, a.errors + "\n" + a.out)) }
        else if batt?.once != on { step = .failed(batt == nil ? "batt took the request, but what it does now could not be read." : "batt took the request, but reports that it is \(on ? "not charging to 100 %" : "still charging to 100 %").") }
    }
    /// Busy from the first moment, so that a second press or a look at the page cannot come between the reading and the request.
    private func press(_ shown: Int, _ level: (BattStatus) -> Int?, then: (Int, BattStatus) -> Void = { _, _ in }) async {
        guard let tool else { return }
        turn += 1; step = .asking(shown)
        let a = await runner.run(tool, ["status", "--json"], within: 5)
        guard a.good, let s = BattStatus(json: Data(a.out.utf8)), !s.calibrating, let v = level(s), let k = ChargeLimitPlan.exact(v, s, batt: tool) else { step = .idle; await look(); return }
        await send(v, k, batt: true)
        then(v, s)
    }

    /// Reads, and changes nothing.
    func look() async {
        guard !busy else { return }
        turn += 1; let mine = turn
        if let tool {
            let a = await runner.run(tool, ["status", "--json"], within: 5)
            guard mine == turn else { return }
            guard a.good, let s = BattStatus(json: Data(a.out.utf8)) else {
                batt = nil
                let why = ChargeLimitPlan.said(a.errors)
                found = .cannot(a.end == .notStarted ? "batt is installed but could not be started." : "batt is installed, but its service gives no usable answer." + (why.isEmpty ? "" : " It said: " + why))
                return
            }
            batt = s; readAt = Date()
            if let p = stopped, p.at != s.limit { stopped = nil }           // somebody chose another limit since
            let steps = ChargeLimitPlan.steps(offered: s.offered)
            if s.canLimit, !steps.isEmpty {
                found = .ready(.batt(steps))
                if chosen == nil || !steps.contains(chosen!) { chosen = ChargeLimitPlan.nearest(Double(s.limit), in: steps) }
                return
            }
            if !offered { found = .cannot("batt reports that it cannot limit charging on this Mac."); return }
        }
        batt = nil
        guard offered else { found = .cannot("Setting it needs macOS Tahoe 26.4 or later, or the free tool batt."); return }
        let a = await runner.run(ChargeLimitPlan.shortcuts, ["list"], within: 10)
        guard mine == turn else { return }
        found = a.good ? .ready(.shortcuts(made: ChargeLimitPlan.made(list: a.out))) : .cannot("macOS did not list your shortcuts" + (a.end == .tooLong ? " in time." : "."))
        if chosen == nil || !ChargeLimitPlan.apple.contains(chosen!) { chosen = lastAsked?.percent ?? 80 }
    }

    /// One press, one request. Afterwards batt is read again; a shortcut only says that it ran.
    func set(simulated: Bool) async {
        guard canSet(simulated: simulated), let c = chosen, case .ready(let route) = found, let k = ChargeLimitPlan.command(c, route, batt: tool) else { return }
        await send(c, k, batt: isBatt)
    }
    private func send(_ c: Int, _ k: (tool: String, words: [String]), batt viaBatt: Bool) async {
        turn += 1; step = .asking(c)
        let a = await runner.run(k.tool, k.words, within: 30)
        let said = a.errors + "\n" + a.out
        if viaBatt {
            step = .idle
            await look()
            if a.good { step = batt?.limit == c ? .set(c) : .failed(batt.map { "batt took the request but reports \(Self.words($0.limit)). Nothing more was tried." } ?? "batt took the request, but what it holds now could not be read.") }
            else { step = .failed(why(a, said) + (batt.map { " batt reports \(Self.words($0.limit)) now." } ?? "")) }
        } else if a.good {
            let l = Asked(percent: c, at: Date()); lastAsked = l
            if let d = try? JSONEncoder().encode(l) { defaults.set(d, forKey: Self.key) }
            step = .asked(c)
        } else { step = .failed(why(a, said) + " Battery Settings shows what is set.") }
    }
    static func words(_ limit: Int) -> String { limit >= 100 ? "no limit" : "\(limit) %" }
    private func why(_ a: ChargeAnswer, _ said: String) -> String {
        switch a.end {
        case .notStarted: return "The request could not be started."
        case .tooLong: return "No answer within 30 seconds. It may or may not have been set."
        case .exit:
            if ChargeLimitPlan.refusedPermission(said) { return isBatt ? "Not allowed: batt takes changes only from an administrator here. Its own guide says how to allow yours." : "Not allowed: macOS or the shortcut refused it." }
            let s = ChargeLimitPlan.said(a.errors.isEmpty ? a.out : a.errors)
            return "Not set." + (s.isEmpty ? "" : " It said: " + s)
        }
    }
}

struct MaximumChargeSection: View {
    @ObservedObject var limit: ChargeLimitModel
    var charge: Double?, status: String? = nil
    var simulated = false
    var openBatterySettings: () -> Void
    @Environment(\.livelyLook) private var lively

    var body: some View {
        Section {
            line("Charge now", charge.map { "\(Int($0.rounded())) %" } ?? "Not reported")
            if let status { line("Charging", status) }
            if limit.isBatt, let b = limit.batt {
                line("Limit in force", (b.limit >= 100 ? "None (100 %)" : "\(b.limit) %") + (b.pending ? " · macOS is still changing to it" : ""))
            } else if let l = limit.lastAsked {
                line("Last requested · \(l.percent) %", l.at.formatted(date: .abbreviated, time: .shortened))
            }
            switch limit.found {
            case .looking: note("Looking for a way to set it…")
            case .cannot(let why): note(why, warn: true); below80
            case .ready: control; if limit.isBatt { stopping; fullOnce }
            }
            state
            HStack {
                Button("Return to 100 %") { Task { await limit.free(simulated: simulated) } }.disabled(!limit.canFree(simulated: simulated))
                    .help(limit.isBatt ? "Takes the limit off through batt." : "Runs your shortcut “\(ChargeLimitPlan.shortcutName(100))” once. It has to be made first.")
                Button("Open Battery Settings", action: openBatterySettings)
                Button("Read again") { Task { await limit.look() } }.disabled(limit.busy)
                if let u = URL(string: ChargeLimitPlan.battURL) { Link("About batt", destination: u) }
            }
            .controlSize(.small)
            note(ChargeLimitPlan.keeps + " This is not the battery’s maximum capacity, which is its health and stands above.")
        } header: { Text("Maximum charge") }
        .task { await limit.look() }
    }

    @ViewBuilder private var control: some View {
        let all = limit.choices, low = Double(all.first ?? 80), high = Double(all.last ?? 100), at = limit.chosen ?? 100
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text("Chosen limit"); Spacer()
                Text(at >= 100 ? "100 % · no limit" : "\(at) %").monospacedDigit().fontWeight(.semibold)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 10) {
                Text("\(Int(low)) %").scaledFont(.caption).foregroundStyle(Ink.muted).accessibilityHidden(true)
                if low < high { slider(low, high, at) }
                Text("\(Int(high)) %").scaledFont(.caption).foregroundStyle(Ink.muted).accessibilityHidden(true)
                if low < high {
                    Stepper("Maximum charge", onIncrement: { nudge(1) }, onDecrement: { nudge(-1) }).labelsHidden().controlSize(.small).disabled(limit.busy).accessibilityValue("\(at) percent")
                }
                Button("Set Limit") { Task { await limit.set(simulated: simulated) } }.disabled(!limit.canSet(simulated: simulated))
            }
            note(ChargeLimitPlan.meaning(at, charge: charge))
        }
        if simulated { note("The battery in this test mode is made up, so nothing is sent.", warn: true) }
        if limit.batt?.calibrating == true { note("batt is calibrating the battery now. The limit can be set when that is done.", warn: true) }
        if limit.isBatt {
            note("Set through batt, the free tool on this Mac. It offers \(Int(low)) to \(Int(high)) % here; Apple’s own setting starts at 80 %.")
        } else {
            if let name = limit.missingShortcut {
                VStack(alignment: .leading, spacing: 4) {
                    note("Once for this value: in the Shortcuts app make a shortcut named “\(name)” with Apple’s action “Set Battery Charge Limit”, choose \(at) % in it, then press Read again.")
                    Button("Open Shortcuts") { if let u = URL(string: "shortcuts://create-shortcut") { NSWorkspace.shared.open(u) } }.controlSize(.small)
                }
            } else { note("Runs your shortcut “\(ChargeLimitPlan.shortcutName(at))” once. macOS does not tell PerfLimiter which limit is set.") }
            below80
        }
    }
    /// Stop charging where it is, with the adapter in.
    private var stopping: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Stop charging while plugged in"); Spacer()
                if let s = limit.stopped { Button(s.before >= 100 ? "Charge again" : "Charge again, up to \(s.before) %") { Task { await limit.goOn(simulated: simulated) } }.disabled(!limit.canGoOn(simulated: simulated)) }
                else { Button("Stop charging now") { Task { await limit.stop(simulated: simulated) } }.disabled(!limit.canStop(simulated: simulated)) }
            }
            note(stopWords)
        }
    }
    private var stopWords: String {
        guard let b = limit.batt else { return "" }
        if let s = limit.stopped { return "Stopped at \(s.at) %. It stays stopped, also when PerfLimiter is closed, until you charge again or set another limit." }
        guard let c = b.charge else { return "batt does not report the charge now, so there is no level to stop at." }
        if b.once { return "The battery charges to 100 % once now. Cancel that first." }
        if c < ChargeLimitPlan.lowest { return "The battery is below \(ChargeLimitPlan.lowest) %. It can be stopped from there on." }
        if b.limit <= c { return "The limit of \(b.limit) % holds it already." }
        return "Sets the limit to the charge of now, \(c) %. The Mac goes on running from the adapter."
    }
    /// One full charge, for a day away from the adapter.
    private var fullOnce: some View {
        let on = limit.batt?.once == true, l = limit.batt?.limit ?? 100
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Charge to 100 % once"); Spacer()
                if on { Button("Cancel") { Task { await limit.chargeOnce(false, simulated: simulated) } }.disabled(!limit.canCancelOnce(simulated: simulated)).accessibilityLabel("Cancel charging to 100 % once") }
                else { Button("Charge full once") { Task { await limit.chargeOnce(true, simulated: simulated) } }.disabled(!limit.canChargeOnce(simulated: simulated)) }
            }
            note(on ? "Charging to 100 % now. After that the limit of \(l) % applies again." : l >= 100 ? "There is no limit, so it charges fully anyway." : "Afterwards the limit of \(l) % applies again by itself.")
        }
    }
    private var below80: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("20 to 79 %, and stopping at once: Apple offers no limit below 80 %. They open here when the free tool batt is installed and running. With Homebrew, enter this in Terminal yourself; it asks for your password:", systemImage: "lock.fill")
                .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(ChargeLimitPlan.battInstall).scaledFont(.system(size: 11, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(ChargeLimitPlan.battInstall, forType: .string) }.controlSize(.small).accessibilityLabel("Copy the command")
            }
        }
    }
    /// To the next value there is.
    private func nudge(_ way: Int) {
        let all = limit.choices
        guard let c = limit.chosen, let i = all.firstIndex(of: c), all.indices.contains(i + way) else { return }
        limit.chosen = all[i + way]
    }
    private func slider(_ low: Double, _ high: Double, _ at: Int) -> some View {
        let limit = limit, all = limit.choices, pick: (Double) -> Void = { if let v = ChargeLimitPlan.nearest($0, in: all), v != limit.chosen { limit.chosen = v } }
        // With every percent on offer it slides freely; with a few values it stops at each.
        let gap = all.count > 1 ? (high - low) / Double(all.count - 1) : 1, step: Double? = gap >= 5 ? gap : nil
        return Group {
            if lively { StarSlider(label: "Maximum charge", spoken: at >= 100 ? "100 percent, no limit" : "\(at) percent", value: Double(at), range: low...high, step: step, keyStep: gap, tint: .fan, onChange: pick) }
            else if let step { Slider(value: Binding(get: { Double(at) }, set: pick), in: low...high, step: step).labelsHidden().accessibilityLabel("Maximum charge").accessibilityValue("\(at) percent") }
            else { Slider(value: Binding(get: { Double(at) }, set: pick), in: low...high).labelsHidden().accessibilityLabel("Maximum charge").accessibilityValue("\(at) percent") }
        }
        .disabled(limit.busy)
    }
    @ViewBuilder private var state: some View {
        switch limit.step {
        case .idle: EmptyView()
        case .asking(let p): HStack(spacing: 7) { ProgressView().controlSize(.small); note("Asking for \(p) %…") }
        case .set(let p): note(p >= 100 ? "Limit taken off. batt reports no limit." : "batt reports \(p) % as the limit. The battery can take a minute or more to follow.")
        case .asked(let p): note("The shortcut for \(p) % ran without an error. Battery Settings shows what is set.")
        case .failed(let why): note(why, warn: true)
        }
    }
    private func line(_ a: String, _ b: String) -> some View {
        HStack { Text(a); Spacer(); Text(b).monospacedDigit().foregroundStyle(Ink.muted) }.accessibilityElement(children: .combine)
    }
    private func note(_ t: String, warn: Bool = false) -> some View {
        Text(t).scaledFont(.caption).foregroundStyle(warn ? Ink.warning : Ink.muted).fixedSize(horizontal: false, vertical: true)
    }
}
