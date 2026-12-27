// ProfilesViews.swift: Settings → Profiles and the panel's chooser. A profile is applied through
// the ordinary CPU and GPU sliders; what it would change is shown first.
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared

/// Runs a `ProfileSession` with whatever it is given, so that tests need no app and no Mac.
@MainActor final class ProfilesModel: ObservableObject {
    struct Hands {
        var levels: () -> Levels
        var apply: (Levels) -> Void
        var context: () -> ProfileContext
        /// Why no profile may be put on right now.
        var blocked: () -> String?
        var save: (ProfileSettings) -> Void
        /// What the Mac reports back about the limits now.
        var readBack: () -> String
        var now: () -> Double
        /// What of these levels may be asked for. A GPU limit that was not allowed yet is left out.
        var allowed: (Levels) -> Levels = { $0 }
        /// Whose the screen is right now (fast user switching).
        var screen: () -> ConsoleOwner.Screen = { .mine }
        /// Said before each `apply`: true when nobody asked for these levels just now.
        var byItself: (Bool) -> Void = { _ in }
        /// Said before each `apply`: true when these are the person's own levels again.
        var own: (Bool) -> Void = { _ in }
        /// PerfLimiter itself is moving the levels (a comparison, a measurement): not a change by hand.
        var switching: () -> Bool = { false }
        /// The CPU level from which Low Power Mode is asked for (Settings → Limits).
        var lowPowerAtOrBelow: () -> Int? = { nil }
        /// The levels under a goal that is on (GoalsModel); nil without one. The profile in use waits meanwhile.
        var underGoal: () -> Levels? = { nil }
        /// That goal has set limits of its own, so the ones in force are not the profile's.
        var covered: () -> Bool = { false }
        /// A profile chosen now takes the goal's place.
        var endGoal: () -> Void = {}
        /// The profile under the goal was dropped: the goal goes on over these levels.
        var goalOver: (Levels) -> Void = { _ in }
        /// Writes down the person's own setting while a profile is on; nil when none is.
        var keep: (ProfileReturn?) -> Void = { _ in }
        /// The helper's setting was read, and is the one shown.
        var ready: () -> Bool = { true }
    }
    @Published private(set) var settings: ProfileSettings
    @Published private(set) var session = ProfileSession()
    @Published private(set) var pausedUntil: Double?
    @Published private(set) var conflicts: [String] = []
    /// Per profile: what was read back the last time it was on.
    @Published private(set) var evidence: [String: String] = [:]
    @Published var problem: String?
    private let hands: Hands
    /// What was put on last; anything else in force means the person changed it.
    private var applied: Levels? {
        didSet {
            guard applied != oldValue else { return }
            hands.keep(applied.flatMap { put in session.baseline.map { ProfileReturn(own: $0, put: put) } })
        }
    }
    /// Kept by a run that ended with a profile on.
    private var left: ProfileReturn?
    /// What a pause went back to. While that is still in force nobody chose anything since.
    private var pausedAt: Levels?
    /// Another person has the screen. What is in force is judged once, as they arrive: later it may be theirs.
    private var another = false

    init(settings: ProfileSettings, left: ProfileReturn? = nil, hands: Hands, problem: String? = nil) { self.settings = settings; self.left = left; self.hands = hands; self.problem = problem }

    var current: Profile? { settings.profiles.first { $0.id == session.current } }
    /// The profile whose levels are really in force, and what leaving it goes back to.
    var inForce: GoalInForce? {
        guard let p = current, let own = session.baseline, hands.switching() || applied == hands.levels() else { return nil }
        return GoalInForce(kind: "Profile", name: p.name, returnsTo: own)
    }
    var paused: Bool { pausedUntil.map { hands.now() < $0 } ?? false }
    var blocked: String? { hands.blocked() }
    var levelsNow: Levels { hands.levels() }
    var readBack: String { hands.readBack() }
    /// What putting `p` on would change, Low Power Mode included.
    func changes(_ p: Profile) -> [String] {
        let now = beneath
        return (now.on ? [] : ["switches Limit performance on"]) + p.changes(from: now, lowPowerAtOrBelow: hands.lowPowerAtOrBelow())
    }

    var underGoal: Bool { hands.underGoal() != nil }
    /// The profile in use waits: a goal's limits are in force instead.
    var covered: Bool { hands.covered() }
    /// The setting without the goal's own limits.
    private var beneath: Levels { covered ? hands.underGoal() ?? levelsNow : levelsNow }

    /// The helper's setting was read. After a run that ended with a profile on, its sliders are the person's own again.
    func helperBack() {
        guard let l = left, hands.ready(), !underGoal, !hands.switching(), hands.screen() == .mine else { return }
        left = nil
        if session.current == nil {
            if let own = l.sliders(from: hands.levels()) { hands.byItself(false); hands.own(true); hands.apply(own) }
            hands.keep(nil)
        }
    }

    private var match: ProfileRules.Match? { ProfileRules.match(settings.profiles, in: hands.context()) }
    private func put(_ wanted: Levels, byItself: Bool = false) {
        let l = hands.allowed(wanted)
        applied = session.current == nil ? nil : l
        hands.byItself(byItself)
        hands.own(session.current == nil)
        hands.apply(l)
    }

    /// A goal's levels, by the same way as a profile's. The profile in use keeps what it had applied, and
    /// goes on from there when the goal has put it back.
    func put(goal l: Levels, byItself: Bool, own: Bool) {
        hands.byItself(byItself)
        hands.own(own && session.current == nil)
        hands.apply(l)
    }

    /// Two things cannot set the limits. A goal that set none is not in the way.
    private func endGoal() { if covered { hands.endGoal() } }
    func choose(_ p: Profile) {
        guard hands.blocked() == nil else { return }
        helperBack()
        pausedAt = nil
        endGoal()
        noticeHandChange()
        put(session.choose(p, now: hands.levels(), matching: match))
    }
    /// Back to the person's own setting.
    func leave() {
        pausedAt = nil
        if session.current != nil { endGoal() }
        noticeHandChange()
        if let l = session.leave(matching: match) { put(l) }
    }
    /// Profiles are switched off, paused or deleted. That is no word about the goal: one whose limits are in
    /// force stays, and only the profile that waits under it goes.
    private func stepAside() {
        guard covered, session.current != nil else { leave(); return }
        if let own = session.leave(matching: match) { applied = nil; hands.goalOver(own) }
    }
    /// The limits were changed by hand while a goal was on.
    func handTookOver() {
        pausedAt = nil
        if session.current != nil { noticeHandChange() } else { session.handTookOver(matching: match) }
    }
    func pause(minutes: Double) {
        noticeHandChange()
        // Without a profile in use there is nothing to put back, and a choice made by hand goes on holding.
        if session.current != nil { stepAside(); pausedAt = beneath }
        pausedUntil = hands.now() + minutes * 60
    }
    func resume() { pausedUntil = nil; tick() }
    /// Restore everything: nothing is put back and nothing chooses itself again.
    func abandon() {
        session.handTookOver(); applied = nil; pausedAt = nil
        if settings.automatic { settings.automatic = false; hands.save(settings) }
    }
    func setAutomatic(_ on: Bool) {
        settings.automatic = on; hands.save(settings)
        if on { session = session.current == nil ? ProfileSession() : session; tick() } else { conflicts = []; stepAside() }
    }
    func setAutomaticGPU(_ on: Bool) { settings.automaticGPU = on; hands.save(settings) }
    func change(_ edit: (inout [Profile]) -> Void) {
        var list = settings.profiles
        edit(&list)
        guard list != settings.profiles else { return }
        let before = current
        settings.profiles = list; hands.save(settings)
        if let id = session.current {
            if current != nil, current?.levels != before?.levels { endGoal() }
            if let p = current { if p.levels != before?.levels { noticeHandChange(); if session.current != nil { put(session.levels(for: p)) } } }
            else if !list.contains(where: { $0.id == id }) { stepAside() }
        }
    }

    /// The GPU limit was just allowed: what the profile in use had to leave out is put on now.
    func allowedMore() {
        noticeHandChange()
        guard hands.underGoal() == nil, let p = current, hands.blocked() == nil, hands.screen() == .mine else { return }
        let wanted = session.levels(for: p)
        if hands.allowed(wanted) != applied { put(wanted) }
    }

    private func noticeHandChange() {
        if !hands.switching(), !covered, session.current != nil, let a = applied, hands.levels() != a { session.handTookOver(matching: match); applied = nil }
    }
    func tick() {
        switch hands.screen() {
        case .another:
            // The helper hands the limits back then, and nothing may turn them on again by itself.
            if !another, session.current != nil || hands.levels().on { abandon() }
            another = true
            return
        case .nobody: return
        case .mine: another = false
        }
        helperBack()
        if covered { return }
        noticeHandChange()
        if let id = session.current { let r = hands.readBack(); if evidence[id] != r { evidence[id] = r } }
        if pausedUntil != nil, !paused { pausedUntil = nil }
        if !paused, let l = pausedAt, !hands.switching() {
            // The pause is over, and it was no choice against the profile: what fits is chosen again.
            pausedAt = nil
            if session.current == nil, hands.levels() == l { session = ProfileSession() }
        }
        guard settings.automatic, !paused, !underGoal, hands.blocked() == nil else { return }
        let m = match
        conflicts = m?.conflicts ?? []
        if let l = session.follow(m, now: hands.levels(), gpu: settings.automaticGPU == true) { put(l, byItself: true) }
    }
}

extension AppModel {
    static var profilesStore: ProfileStore {
        ProfileStore(path: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PerfLimiter/profiles.json").path)
    }
    func makeProfiles() -> ProfilesModel {
        let loaded = Self.profilesStore.load()
        var byItself = false, own = false
        return ProfilesModel(settings: loaded.settings, left: ProfileMemory().saved, hands: .init(
            levels: { [weak self] in
                guard let c = self?.config else { return Levels(on: false, cpu: 100, gpu: 100) }
                return Levels(on: c.enabled, cpu: c.cpuLevel, gpu: c.gpuLevel, linked: c.linked)
            },
            apply: { [weak self] l in
                guard let self else { return }
                self.update { c in c.linked = l.linked; c.cpuLevel = l.cpu; c.gpuLevel = l.gpu }
                // A request nobody made just now never takes back a control the person changed by hand.
                let was = self.config.enabled
                if !self.optimizeOn { self.config.automatic = byItself ? true : nil; self.config.ownLevels = byItself && own ? true : nil }
                self.setEnabled(l.on, byItself: byItself, by: self.goals.setsLevels ? .goal : self.profiles.current.map { .profile($0.name) } ?? .hand)
                // Told even when no level moved: a restart may now bring these levels back.
                if byItself, own, was, l.on { self.scheduleApply() }
            },
            context: { [weak self] in
                let d = Calendar.current.dateComponents([.hour, .minute, .weekday], from: Date())
                return ProfileContext(onAC: self?.sample.onAC ?? true, minute: (d.hour ?? 0) * 60 + (d.minute ?? 0), weekday: d.weekday ?? 1,
                                      frontApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
            },
            blocked: { [weak self] in
                guard let self else { return nil }
                if !self.helperReachable { return "Profiles need the helper: Settings → Helper." }
                if self.optimizeOn { return "Optimize is on and decides by itself, so profiles wait." }
                if self.trials.underWay { return "A comparison is running." }
                if self.checking || self.calibrating { return "A measurement is running." }
                if self.overclockOn { return "Sustained performance is on." }
                return nil
            },
            save: { s in
                if HelperClient.readOnly { return }
                try? Self.profilesStore.save(s)
            },
            readBack: { [weak self] in
                guard let s = self?.helperStatus else { return "Nothing was read back." }
                let gpu = s.gpuCapW.map { String.localizedStringWithFormat("GPU power limit read back: %.0f W", $0) } ?? "No GPU power limit is set"
                return gpu + ", Low Power Mode \(s.lowPowerMode ? "on" : "off"). Frame times unavailable: macOS does not give another app’s."
            },
            now: { Date().timeIntervalSince1970 },
            allowed: { [weak self] l in
                // The one-time question about the GPU limit covers profiles too.
                guard let self, l.gpu < 100, !self.mayUse(.gpuPower) else { return l }
                var l = l
                l.gpu = 100
                return l
            },
            screen: { getuid() < 501 ? .mine : ConsoleOwner.screen(of: getuid(), console: consoleUser()) },
            byItself: { byItself = $0 },
            own: { own = $0 },
            switching: { [weak self] in
                guard let self else { return false }
                return self.trials.underWay || self.checking || self.calibrating || self.restoringCalibration
            },
            lowPowerAtOrBelow: { [weak self] in self?.config.lowPowerModeAtOrBelow },
            underGoal: { [weak self] in self?.goals.beneath },
            covered: { [weak self] in self?.goals.setsLevels ?? false },
            endGoal: { [weak self] in self?.goals.giveWay() },
            goalOver: { [weak self] in self?.goals.lie(over: $0) },
            keep: { [weak self] in if !HelperClient.readOnly, self?.settingsRemoved != true { ProfileMemory().keep($0) } },
            ready: { [weak self] in self?.helperRead ?? false }), problem: loaded.problem)
    }
}

/// Kept in the preferences, like the sliders from before Optimize (SliderMemory).
struct ProfileMemory {
    static let key = "slidersBeforeProfile"
    var defaults: UserDefaults = .standard

    var saved: ProfileReturn? { defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(ProfileReturn.self, from: $0) } }
    func keep(_ r: ProfileReturn?) {
        if let r, let d = try? JSONEncoder().encode(r) { defaults.set(d, forKey: Self.key) } else { defaults.removeObject(forKey: Self.key) }
    }
}

/// The panel's chooser.
struct ProfileMenu: View {
    @ObservedObject var profiles: ProfilesModel

    var body: some View {
        Menu {
            ForEach(profiles.settings.profiles) { p in
                Button("\(p.name) — \(profiles.changes(p).joined(separator: ", ").nonEmpty ?? "no change")") { profiles.choose(p) }
                    .disabled(profiles.blocked != nil || profiles.session.current == p.id)
            }
            if profiles.current != nil { Divider(); Button("My own setting again") { profiles.leave() } }
        } label: {
            Text("Profile: \(profiles.current?.name ?? "none")\(profiles.current != nil && profiles.covered ? " (waiting)" : "")")
        }
        .controlSize(.small)
    }
}

private extension String { var nonEmpty: String? { isEmpty ? nil : self } }

/// Settings → Profiles.
struct ProfilesPage: View {
    @ObservedObject var profiles: ProfilesModel

    var body: some View {
        Form {
            Section {
                if let why = profiles.blocked { Text(why).scaledFont(.caption).foregroundStyle(Ink.muted) }
                if profiles.underGoal {
                    Text(profiles.covered ? "A goal is on and its limits are in force, so profiles wait. Using a profile here, or “My own setting again”, ends the goal. Switching profiles off or pausing them does not. What a profile would change is counted from the setting the goal gives back."
                         : "A goal is on, so no profile is chosen by itself until it ends. It sets no limits, so using a profile here does not end it.")
                        .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }
                if let p = profiles.problem { Text(p).scaledFont(.caption).foregroundStyle(Ink.warning) }
                Toggle("Switch profiles automatically", isOn: Binding(get: { profiles.settings.automatic }, set: { profiles.setAutomatic($0) }))
                Text("Only profiles with a condition. An app in front counts before a time window, and that before the power source. A slider moved by hand stays until something else matches. This is off again after PerfLimiter restarts, and after another person took the screen while limits were on.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                Toggle("They may also set the GPU limit (experimental)", isOn: Binding(get: { profiles.settings.automaticGPU == true }, set: { profiles.setAutomaticGPU($0) }))
                Text("Off, a profile chosen by itself sets the CPU limit and leaves your GPU setting. Takes effect at the next switch.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
                if !profiles.conflicts.isEmpty { Text("Also matching, and overruled: \(profiles.conflicts.joined(separator: ", ")).").scaledFont(.caption) }
                HStack {
                    if profiles.paused { Button("Resume") { profiles.resume() } } else { Button("Pause for 1 hour") { profiles.pause(minutes: 60) }.disabled(!profiles.settings.automatic) }
                    if profiles.current != nil { Button("My own setting again") { profiles.leave() } }
                }
            } header: { Text("Profiles") }

            ForEach(profiles.settings.profiles) { p in
                Section { row(p) }
            }
            Section {
                Button("Add a profile") { profiles.change { $0.append(Profile(id: UUID().uuidString, name: "New profile", cpu: 100, gpu: 100)) } }
                    .disabled(profiles.settings.profiles.count >= 20)
                Text("A profile only sets the CPU and GPU limits. Fans, GPU memory and Sustained performance stay as they are. A low CPU limit also asks macOS for Low Power Mode, as the slider does (Settings → Limits).")
                    .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private func row(_ p: Profile) -> some View {
        let changes = profiles.changes(p)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).scaledFont(.headline)
                Text("CPU \(p.levels.cpu) %, GPU \(p.levels.gpu) %. \(p.when(appName: Self.appName)).").scaledFont(.caption).foregroundStyle(Ink.muted)
                Text(changes.isEmpty ? "Would change nothing now." : "Would change: " + changes.joined(separator: ", ")).scaledFont(.caption)
            }
            Spacer()
            if profiles.session.current == p.id { if profiles.covered { Text("Waiting").foregroundStyle(Ink.muted) } else { Text("In use").foregroundStyle(Ink.free) } }
            else { Button("Use") { profiles.choose(p) }.disabled(profiles.blocked != nil) }
        }
        if let e = profiles.evidence[p.id] { Text("Last time on: \(e)").scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
        DisclosureGroup("Change") {
            TextField("Name", text: field(p, \.name))
            Stepper("CPU \(p.cpu) %", value: field(p, \.cpu), in: 0...100, step: 10)
            Stepper("GPU \(p.gpu) %", value: field(p, \.gpu), in: 0...100, step: 10)
            Toggle("Keep the display smooth (GPU not below \(Profile.smoothGPU) %)", isOn: field(p, \.keepDisplaySmooth))
            Picker("Power source", selection: field(p, \.onAC)) {
                Text("Any").tag(Bool?.none); Text("Adapter").tag(Bool?(true)); Text("Battery").tag(Bool?(false))
            }
            Toggle("Only in a time window", isOn: Binding(get: { p.window != nil }, set: { field(p, \.window).wrappedValue = $0 ? TimeWindow(start: 22 * 60, end: 7 * 60) : nil }))
            if let w = p.window {
                Stepper("From \(Self.clock(w.start))", value: field(p, \.window, w, \.start), in: 0...1410, step: 30)
                Stepper("To \(Self.clock(w.end))", value: field(p, \.window, w, \.end), in: 0...1410, step: 30)
                HStack {
                    ForEach(1...7, id: \.self) { d in
                        Toggle(Calendar.current.veryShortWeekdaySymbols[d - 1], isOn: Binding(get: { w.days.contains(d) }, set: { on in
                            var n = w; if on { n.days.insert(d) } else { n.days.remove(d) }; field(p, \.window).wrappedValue = n
                        }))
                        .toggleStyle(.button).accessibilityLabel(Calendar.current.weekdaySymbols[d - 1])
                    }
                }
                Text("No day chosen means every day.").scaledFont(.caption).foregroundStyle(Ink.muted)
            }
            Picker("While this app is in front", selection: field(p, \.frontApp)) {
                Text("No app condition").tag(String?.none)
                ForEach(Self.apps(including: p.frontApp), id: \.id) { Text($0.name).tag(String?($0.id)) }
            }
            Button("Delete this profile", role: .destructive) { profiles.change { $0.removeAll { $0.id == p.id } } }
        }
    }

    private func field<T>(_ p: Profile, _ path: WritableKeyPath<Profile, T>) -> Binding<T> {
        Binding(get: { p[keyPath: path] }, set: { v in profiles.change { list in if let i = list.firstIndex(where: { $0.id == p.id }) { list[i][keyPath: path] = v } } })
    }
    private func field<T>(_ p: Profile, _ path: WritableKeyPath<Profile, TimeWindow?>, _ window: TimeWindow, _ part: WritableKeyPath<TimeWindow, T>) -> Binding<T> {
        Binding(get: { window[keyPath: part] }, set: { v in var w = window; w[keyPath: part] = v; field(p, path).wrappedValue = w })
    }
    static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }
    static func appName(_ id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id
    }
    static func apps(including chosen: String?) -> [(id: String, name: String)] {
        var found: [String: String] = [:]
        for a in NSWorkspace.shared.runningApplications where a.activationPolicy == .regular {
            if let id = a.bundleIdentifier { found[id] = a.localizedName ?? id }
        }
        if let c = chosen, found[c] == nil { found[c] = appName(c) }
        return found.map { (id: $0.key, name: $0.value) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
