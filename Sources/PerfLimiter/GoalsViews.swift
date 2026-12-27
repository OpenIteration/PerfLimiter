// GoalsViews.swift: Settings → Goals and the panel's line about the goal that is on. Nothing is
// changed before its preview was on screen and Start was pressed; "Leave unchanged" is always beside it.
import SwiftUI
import PerfLimiterCore

extension GoalTask {
    var symbol: String {
        switch self {
        case .localAI: return "memorychip"
        case .build: return "hammer"
        case .gaming: return "gamecontroller"
        case .quiet: return "moon"
        case .videoExport: return "film"
        case .batteryDeadline: return "battery.50percent"
        }
    }
}

/// Small grey words that wrap.
private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
}

/// Words for those who want to know more, folded away so that the first sentences are read.
struct MoreWords: View {
    let title: String, parts: [String]
    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) { ForEach(parts, id: \.self) { Note($0) } }.wide()
        } label: { Text(title).scaledFont(.caption) }
    }
}

/// An open group centres what is narrower than itself.
private extension View { func wide() -> some View { frame(maxWidth: .infinity, alignment: .leading) } }

/// Something to read before going on. The sign says so without its colour, too.
private struct Caution: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Label { Text(text).foregroundStyle(Ink.warning) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(Ink.warning) }
            .scaledFont(.caption).fixedSize(horizontal: false, vertical: true)
    }
}

/// "CPU limit   no limit → 60 %", in one line where it fits.
private struct ChangeRow: View {
    let change: GoalChange
    /// What it is now, and what it was before, once the goal is on.
    var body: some View {
        let from = Text(change.from).foregroundStyle(Ink.muted), arrow = Image(systemName: "arrow.right").foregroundStyle(Ink.muted), to = Text(change.to).fontWeight(.semibold)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { Text(change.what); Spacer(minLength: 12); from; arrow; to }.lineLimit(1)
            VStack(alignment: .leading, spacing: 2) {
                Text(change.what)
                HStack(alignment: .firstTextBaseline, spacing: 6) { from; arrow; to.fixedSize(horizontal: false, vertical: true) }
            }
        }
        .scaledFont(.callout.monospacedDigit())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(change.what): from \(change.from) to \(change.to)")
    }
}

struct GoalsPage: View {
    @ObservedObject var goals: GoalsModel

    var body: some View {
        Form {
            if let r = goals.run { Section { running(r) } header: { Text(goals.ending == nil ? "On now" : "Ending") } }
            Section {
                Note("A goal sets the CPU and GPU limits for one job, and can keep the Mac awake and chosen apps from being paused. You see exactly what it would change before it starts. When it ends, only that goes back.")
                if let p = goals.problem { Caution(p) }
                if let e = goals.lastEnd {
                    Text(e).scaledFont(.callout).fixedSize(horizontal: false, vertical: true)
                    if !goals.pending.isEmpty { Caution("Not confirmed by macOS yet: \(goals.pending.joined(separator: ", ")). Settings → General → How to undo? shows what to do.") }
                }
                if goals.run == nil, let why = goals.blocked { Note(why) }
            } header: { Text("Goals") }

            ForEach(Array(goals.goals.enumerated()), id: \.element.id) { i, g in
                if goals.deleted?.at == i { DeletedGoal(goals: goals) }
                Section { GoalRow(goals: goals, goal: g) }
            }
            if let d = goals.deleted, d.at >= goals.goals.count { DeletedGoal(goals: goals) }
            Section {
                Menu("Add a goal") { ForEach(GoalTask.allCases, id: \.self) { t in Button { goals.add(t) } label: { Label(t.title, systemImage: t.symbol) } } }
                    .fixedSize().disabled(goals.goals.count >= GoalStore.mostGoals)
                Note("Fans, GPU memory and app budgets are never part of a goal. Goals are kept on this Mac and never start by themselves.")
            }
        }
        .formStyle(.grouped)
        .onDisappear { goals.forgetDeleted() }
    }

    @ViewBuilder private func running(_ r: GoalRun) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(r.goal.name, systemImage: r.goal.task.symbol).scaledFont(.headline)
                Spacer()
                Text(goals.ending == nil ? goals.endWords : "").scaledFont(.callout.monospacedDigit()).foregroundStyle(Ink.muted)
            }
            ForEach(goals.changes, id: \.self) { ChangeRow(change: $0) }
            if let d = goals.deadline { DeadlineLines(deadline: d) }
            if let e = goals.ending {
                Caution(e == .interrupted ? "PerfLimiter stopped while this goal was on. What it changed goes back as soon as the helper answers."
                                          : "\(e.words) What is left of its changes goes back as soon as that is possible. Until then it is not known whether they are still in force.")
            } else {
                Button("Stop this goal") { goals.stop(); AccessibilityNotification.Announcement("Goal stopped").post() }
                if r.usesHelper, !goals.readBack.isEmpty { Note(goals.readBack) }
                Note("Stop puts back only what is listed here." + (goals.setsLevels ? " If you move a limit yourself, the goal ends and your change stays." : ""))
            }
        }
    }
}

/// Stands where the goal stood, so that a slip of the hand costs nothing.
private struct DeletedGoal: View {
    @ObservedObject var goals: GoalsModel
    var body: some View {
        if let d = goals.deleted {
            Section {
                HStack {
                    Text("“\(d.goal.title)” was deleted.").scaledFont(.callout).foregroundStyle(Ink.muted)
                    Spacer()
                    Button("Undo") { goals.undoDelete(); AccessibilityNotification.Announcement("Goal is back").post() }
                        .disabled(goals.goals.count >= GoalStore.mostGoals).accessibilityLabel("Undo deleting \(d.goal.title)")
                }
            }
        }
    }
}

private struct DeadlineLines: View {
    let deadline: BatteryDeadline
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(deadline.lines.enumerated()), id: \.offset) { i, line in
                if i == 0 { Text(line).scaledFont(.callout).fixedSize(horizontal: false, vertical: true) }
                else if i == 1, deadline.standing == .over { Caution(line) }
                else { Note(line) }
            }
        }
    }
}

private struct GoalRow: View {
    @ObservedObject var goals: GoalsModel
    let goal: Goal
    @Environment(\.textScale) private var textScale

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                // Signs differ in width; the names under one another do not start at different places.
                Label { Text(goal.title) } icon: { Image(systemName: goal.task.symbol).frame(width: 22 * textScale) }.scaledFont(.headline)
                Note(summary)
            }
            Spacer()
            if goals.run?.goal.id == goal.id { Text(goals.ending == nil ? "On" : "Ending").scaledFont(.callout).foregroundStyle(goals.ending == nil ? Ink.free : Ink.warning) }
            else if goals.plan?.goal.id != goal.id {
                Button("Preview…") { goals.preview(goal) }.disabled(goals.run != nil)
                    .accessibilityLabel("Preview \(goal.title)")
                    .help(goals.run == nil ? "Shows what it would change. Nothing is changed yet." : "One goal at a time. Stop the one that is on first.")
            }
        }
        if let p = goals.plan, p.goal.id == goal.id { PlanView(goals: goals, plan: p) }
        // The name belongs to the title alone: on the whole group it would replace every control's own.
        DisclosureGroup { GoalEditor(goals: goals, goal: goal) } label: { GoalEditor.title(goal) }
    }

    /// While it is on, what is in force; its changes count from the next start.
    private var summary: String {
        let goal = goals.run.flatMap { $0.goal.id == self.goal.id ? $0.goal : nil } ?? goal
        var parts = GoalRule.line(goal.must + goal.prefers)
        if goal.stayAwake { parts.append("Mac kept awake") }
        if !goal.neverPause.isEmpty { parts.append(goal.neverPause.count == 1 ? "\(goal.neverPause[0]) never paused" : "\(goal.neverPause.count) apps never paused") }
        if goal.task == .batteryDeadline { parts.append("\(goal.reservePercent) % left at the end") }
        return (parts.isEmpty ? "Nothing asked for yet" : parts.joined(separator: ", ")) + ", " + goal.end.words() + "."
    }
}

/// What starting it now would do. It is the plan itself, so nothing else can be started from here.
private struct PlanView: View {
    @ObservedObject var goals: GoalsModel
    let plan: GoalPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if plan.problems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(plan.changes.isEmpty ? "Nothing would change" : "If you start it now").scaledFont(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    if plan.changes.isEmpty { Note("Your Mac is already set the way this goal asks for, as far as it may change anything.") }
                    ForEach(plan.changes, id: \.self) { ChangeRow(change: $0) }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("It cannot start").scaledFont(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(plan.problems, id: \.self) { Caution($0) }
                }
            }
            if let d = plan.deadline, d.problem == nil { DeadlineLines(deadline: d) }
            if !plan.conflicts.isEmpty { part("Left out", plan.conflicts) }
            if plan.wantsGPUConsent, goals.outOfDate == nil { Button("Decide about the GPU limit…") { goals.askGPU() }.controlSize(.small).help("Shows what it does and what is known about it. Allowing it changes nothing by itself, except that a profile in use then also sets its GPU limit.") }
            if !plan.tradeoffs.isEmpty { part("What it costs", plan.tradeoffs) }
            if !plan.changes.isEmpty {
                if !plan.stays.isEmpty { part("Stays as it is", [plan.stays.joined(separator: ". ") + "."]) }
                part("It ends", plan.stops.map { $0.prefix(1).uppercased() + $0.dropFirst() + "." } + ["Then only what is listed above goes back to what it was."])
                part("What this rests on", [plan.evidence.joined(separator: " ")])
            }
            if let why = goals.outOfDate { Caution("\(why) This preview no longer fits.") }
            ViewThatFits(in: .horizontal) { HStack { buttons }; VStack(alignment: .leading) { buttons } }
        }
        .padding(.vertical, 2)
    }

    private func part(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).scaledFont(.caption.weight(.semibold))
            ForEach(lines, id: \.self) { Note($0) }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var buttons: some View {
        if goals.outOfDate != nil { Button("Preview again") { if let g = goals.goals.first(where: { $0.id == plan.goal.id }) { goals.preview(g) } }.buttonStyle(.borderedProminent) }
        else if plan.canStart {
            Button("Start \(plan.endWords)") { goals.start(); if goals.run != nil { AccessibilityNotification.Announcement("Goal started").post() } }
                .buttonStyle(.borderedProminent).disabled(goals.blocked != nil)
        }
        Button(plan.canStart || goals.outOfDate != nil ? "Leave unchanged" : "Close") { goals.dropPreview() }
    }
}

struct GoalEditor: View {
    @ObservedObject var goals: GoalsModel
    let goal: Goal
    @FocusState private var naming: Bool

    /// Of the group it opens in.
    static func title(_ g: Goal) -> some View { Text("Change").accessibilityLabel("Change \(g.title)") }

    var body: some View {
        if goals.run?.goal.id == goal.id { Note("This goal is on as you approved it. What you change here counts from its next start; only the name changes at once.").wide() }
        TextField("Name", text: field(\.name)).focused($naming)
            .onSubmit { goals.nameTyped(goal.id) }
            .onChange(of: naming) { _, on in if !on { goals.nameTyped(goal.id) } }
            .onDisappear { goals.nameTyped(goal.id) }
        rules("Must hold", "These come first. If one cannot be met, the goal does not start.", \.must, ordered: false)
        rules("Wishes, the most important first", "A wish that contradicts one above it, or something that must hold, is left out. The preview says so.", \.prefers, ordered: true)
        Toggle("It may change the CPU limit", isOn: may(.cpuLimit))
        Toggle("It may change the GPU limit (experimental)", isOn: may(.gpuLimit))
        Toggle("Keep the Mac awake until it ends", isOn: Binding(get: { goal.stayAwake }, set: { on in goals.change(goal.id) { $0.stayAwake = on; if on { $0.allowed.insert(.keepAwake) } } }))
        LabeledContent("Never pause") {
            VStack(alignment: .trailing, spacing: 4) {
                ForEach(goal.neverPause, id: \.self) { a in
                    HStack(spacing: 4) {
                        Text(a).foregroundStyle(.primary)
                        Button { goals.change(goal.id) { $0.neverPause.removeAll { $0 == a } } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Remove \(a)")
                    }
                }
                Menu("Add an app") {
                    let open = ProfilesPage.apps(including: nil).map(\.name).filter { !goal.neverPause.contains($0) }
                    if open.isEmpty { Text("No other app is open").foregroundStyle(Ink.muted) }
                    ForEach(open, id: \.self) { a in Button(a) { goals.change(goal.id) { $0.neverPause.append(a); $0.allowed.insert(.neverPause) } } }
                }
                .fixedSize().disabled(goal.neverPause.count >= Goal.mostApps)
            }
        }
        Picker("Ends", selection: Binding(get: { kind }, set: { setKind($0) })) {
            if goal.task != .batteryDeadline { Text("When I stop it").tag(Kind.stopped) }
            Text("After a while").tag(Kind.after)
            Text("At a time").tag(Kind.at)
        }
        switch goal.end {
        case .whenStopped: EmptyView()
        case .after(let m):
            Stepper("After \(m / 60) h \(m % 60) min", value: Binding(get: { m }, set: { v in goals.change(goal.id) { $0.end = .after(minutes: v) } }), in: 15...GoalEnd.longest, step: 15)
        case .at(let m):
            DatePicker("At", selection: Binding(get: { Self.time(m) }, set: { d in goals.change(goal.id) { $0.end = .at(minute: Self.minute(d)) } }), displayedComponents: .hourAndMinute)
                .padding(.trailing, 2)                  // its frame is cut off at the edge otherwise
        }
        if goal.task == .batteryDeadline {
            Stepper("Leave \(goal.reservePercent) % in the battery", value: field(\.reservePercent), in: 0...50, step: 5)
        }
        if let c = goal.consent { Note("Last started \(c.at.formatted(date: .abbreviated, time: .shortened)), with your approval to change: \(c.controls.map(\.title).joined(separator: ", ")).").wide() }
        else { Note("Not started yet as it is now.").wide() }
        HStack {
            Button("Duplicate") { goals.duplicate(goal) }.disabled(goals.goals.count >= GoalStore.mostGoals)
            Button("Delete", role: .destructive) { goals.delete(goal); AccessibilityNotification.Announcement("Goal deleted. Undo stands in its place.").post() }
        }
        .wide()
        .accessibilityElement(children: .contain)
    }

    private func field<T>(_ path: WritableKeyPath<Goal, T>) -> Binding<T> {
        Binding(get: { goal[keyPath: path] }, set: { v in goals.change(goal.id) { $0[keyPath: path] = v } })
    }
    private func may(_ c: GoalControl) -> Binding<Bool> {
        Binding(get: { goal.allowed.contains(c) }, set: { on in goals.change(goal.id) { if on { $0.allowed.insert(c) } else { $0.allowed.remove(c) } } })
    }

    // MARK: when it ends

    private enum Kind: Hashable { case stopped, after, at }
    private var kind: Kind { switch goal.end { case .whenStopped: return .stopped; case .after: return .after; case .at: return .at } }
    private func setKind(_ k: Kind) {
        guard k != kind else { return }
        goals.change(goal.id) { $0.end = k == .stopped ? .whenStopped : k == .after ? .after(minutes: 120) : .at(minute: 17 * 60) }
    }
    private static func time(_ minute: Int) -> Date { Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date() }
    private static func minute(_ d: Date) -> Int { let c = Calendar.current.dateComponents([.hour, .minute], from: d); return (c.hour ?? 0) * 60 + (c.minute ?? 0) }

    // MARK: rules

    @ViewBuilder private func rules(_ title: String, _ about: String, _ path: WritableKeyPath<Goal, [GoalRule]>, ordered: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).scaledFont(.callout.weight(.medium)).accessibilityAddTraits(.isHeader)
            Note(about)
            ForEach(Array(goal[keyPath: path].enumerated()), id: \.offset) { i, r in
                ViewThatFits(in: .horizontal) {
                    HStack { choices(r, i, path); Spacer(minLength: 8); order(r, i, path, ordered) }
                    VStack(alignment: .leading) { choices(r, i, path); HStack { order(r, i, path, ordered) } }
                }
                .accessibilityElement(children: .contain).accessibilityLabel(r.words)
            }
            Button("Add") { goals.change(goal.id) { $0[keyPath: path].append(GoalRule(.cpu, ordered ? .atMost : .atLeast, ordered ? 60 : 100)) } }
                .controlSize(.small).disabled(goal[keyPath: path].count >= Goal.mostRules)
                .accessibilityLabel(ordered ? "Add a wish" : "Add something that must hold")
        }
        .wide().padding(.vertical, 4)
    }
    private func set(_ i: Int, _ path: WritableKeyPath<Goal, [GoalRule]>, _ edit: @escaping (inout GoalRule) -> Void) {
        goals.change(goal.id) { if $0[keyPath: path].indices.contains(i) { edit(&$0[keyPath: path][i]) } }
    }
    @ViewBuilder private func choices(_ r: GoalRule, _ i: Int, _ path: WritableKeyPath<Goal, [GoalRule]>) -> some View {
        HStack(spacing: 6) {
            Picker("Which limit", selection: Binding(get: { r.part }, set: { v in set(i, path) { $0.part = v } })) { ForEach(GoalRule.Part.allCases, id: \.self) { Text($0.title).tag($0) } }
            Picker("Bound", selection: Binding(get: { r.bound }, set: { v in set(i, path) { $0.bound = v; $0.level = v == .atLeast ? max($0.level, 10) : min($0.level, 90) } })) {
                Text("at least").tag(GoalRule.Bound.atLeast); Text("at most").tag(GoalRule.Bound.atMost)
            }
            Picker("Level", selection: Binding(get: { r.level }, set: { v in set(i, path) { $0.level = v } })) {
                ForEach(Array(stride(from: r.bound == .atLeast ? 100 : 90, through: r.bound == .atLeast ? 10 : 0, by: -10)), id: \.self) { Text($0 == 100 ? "100 % (no limit)" : "\($0) %").tag($0) }
            }
        }
        .labelsHidden().fixedSize()
    }
    @ViewBuilder private func order(_ r: GoalRule, _ i: Int, _ path: WritableKeyPath<Goal, [GoalRule]>, _ ordered: Bool) -> some View {
        HStack(spacing: 8) {
            if ordered {
                Button { move(i, -1, path) } label: { Image(systemName: "arrow.up") }.disabled(i == 0).accessibilityLabel("More important").help("More important")
                Button { move(i, 1, path) } label: { Image(systemName: "arrow.down") }.disabled(i == goal[keyPath: path].count - 1).accessibilityLabel("Less important").help("Less important")
            }
            Button { goals.change(goal.id) { if $0[keyPath: path].indices.contains(i) { $0[keyPath: path].remove(at: i) } } } label: { Image(systemName: "minus.circle") }
                .accessibilityLabel("Remove").help("Remove")
        }
        .buttonStyle(.borderless)
    }
    private func move(_ i: Int, _ by: Int, _ path: WritableKeyPath<Goal, [GoalRule]>) {
        goals.change(goal.id) { let list = $0[keyPath: path]; if list.indices.contains(i), list.indices.contains(i + by) { $0[keyPath: path].swapAt(i, i + by) } }
    }
}

/// The panel's line: which goal is on, until when, and its own Stop. Nothing is there without a goal.
struct GoalPanelRow: View {
    @ObservedObject var goals: GoalsModel
    /// The limits it set, and what is known about them.
    var levels: String?
    var body: some View {
        if let r = goals.run {
            ActiveRow(symbol: r.goal.task.symbol, title: "Goal: \(r.goal.name) \(goals.ending == nil ? goals.endWords : "is ending")",
                      note: goals.ending.map { "\($0.words) Its changes go back as soon as that is possible." } ?? levels, warns: goals.ending != nil,
                      end: goals.ending == nil ? "Stop" : nil, spoken: "Stop the goal \(r.goal.name)", help: "Puts back only what this goal changed.", action: goals.stop)
        }
    }
}
