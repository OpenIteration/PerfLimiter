// StopPreviewViews.swift: what is not back yet, above everything else in the panel, and what each
// way to stop would give back. Looking is one click and never a condition: the switch, Restore
// everything and the shortcuts act at once as before.
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared

/// A stop the helper has not confirmed.
struct OwedStop: Equatable {
    /// The session that was switched off.
    var session: UInt64?
    /// Restore everything was pressed: app budgets go as well.
    var everything = false
    /// A profile or a comparison did it, so what the person switched off stays that way.
    var byItself = false
}

/// What the app remembers about stopping. Only in memory.
@MainActor final class StopState: ObservableObject {
    /// The preview that is open in the panel.
    @Published var shown: StopAction?
    /// The "What can I do?" steps are open.
    @Published var steps = false
    /// The helper was asked at least once and did not answer.
    var tried = false
    /// What the last Restore everything came to.
    var result: RestoreResult?
    var owed: OwedStop?
    /// When the helper last said what it does.
    var heard: Date?
    /// Retry is under way, and what the last one came to.
    @Published var retrying = false
    @Published var retryNote: String?
    /// "How to undo?" is open, or is to be when the General page appears.
    @Published var list = false
}

extension AppModel {
    /// Installed, and its first answer is still on the way. Two answers that cannot be read are an answer too.
    var askingFirst: Bool { helperInstalled && helperStatus == nil && helperUnreadable < 2 && (helperReachable || !stops.tried) }
    var pendingNotice: PendingNotice? { PendingNotice.of(recoveryFacts) }
    func stopPreview(_ action: StopAction) -> StopPreview { .of(action, recoveryFacts) }
    /// What to say before Sustained performance or Optimize takes the limits over from a goal; nil when none has set them.
    var goalEndsWithTakeOver: String? {
        guard goals.setsLevels, let r = goals.run else { return nil }
        return "The goal “\(r.goal.name)” ends too" + (r.awakeUntil == nil ? "." : ", and its Keep awake with it.")
    }
    /// The goal first, where there is one.
    var stopChoices: [StopAction] { goalInForce == nil ? [.limits, .everything] : [.goal, .limits, .everything] }
    var goalInForce: GoalInForce? {
        if optimizeOn { return GoalInForce(name: "Optimize") }
        var g: GoalInForce
        if let r = goals.run, goals.ending == nil {
            g = GoalInForce(kind: "Goal", name: r.goal.name, returnsTo: goals.setsLevels ? r.before : nil)
            g.setsLevels = goals.setsLevels; g.neverPause = r.addedNeverPause
            g.keepsAwake = r.awakeUntil != nil && r.awakeUntil == keepAwakeEnds
            g.over = profiles.current.map { "Profile “\($0.name)”" }
        } else if let p = profiles.inForce { g = p } else { return nil }
        if let own = g.returnsTo { g.hold = config.hold(at: own) }
        if !chip.hasGPUPowerCap { g.hold.gpuWatts = nil }
        return g
    }

    /// Settings, with the list of every change already open.
    func showRecoveryList() { stops.list = true; openSettings(tab: "general") }

    func perform(stop action: StopAction) {
        stops.shown = nil
        switch action {
        case .goal: if optimizeOn { setEnabled(false) } else if goals.run != nil { goals.stop() } else { profiles.leave() }
        case .limits: switchLimits(false)
        case .everything, .commandLine: restoreEverything()
        }
    }

    /// A heartbeat was missed: from now on silence is silence, not a slow start.
    func helperMissed() {
        guard !stops.tried else { return }
        stops.tried = true
        objectWillChange.send()
    }

    /// Something was switched off and the helper did not confirm it. As soon as it answers and still holds
    /// that session, it is told again, before the app takes over what it says. True when that was done.
    func settleOwedStop(_ s: HelperStatus) -> Bool {
        guard let owed = stops.owed, !applying else { return false }
        stops.owed = nil
        // A newer choice, here or with plctl, is not undone by an older Off.
        guard !config.enabled, !overclockOn else { return false }
        // The helper started again in between and took the limits up by itself: a new number, and nobody's new choice.
        let mine = s.resumed == true || owed.session != nil && s.config.session == owed.session
        guard mine || !s.config.wantsManaging else { return false }
        let budgets = owed.everything && (s.appBudgetCount ?? 0) > 0
        let holds = s.config.enabled || s.config.wantsOverclock || s.config.wantsManaging && !heldAlone
        guard holds || budgets else {
            // It did arrive, and only the answer was lost. The person's sliders may not have.
            guard !s.config.wantsManaging, config.session == nil else { return false }
            if !restoreManualSlidersIfNeeded() { pushConfigQuietly() }
            return true
        }
        logEvent(.mode, "The helper answers again, and is told once more to give back what was switched off.")
        // A helper that started again has a new number and has let go of the fans and the GPU memory by itself.
        // A request with the old number would be refused, so there everything goes back.
        if s.config.session != config.session { config.session = nil }
        if heldAlone, config.session != nil, !owed.everything { applyNow(stopping: true); return true }
        if config.session == nil { config.clearHeldRequests() }         // they go back with the rest
        applying = true
        let asked = switchings
        let done: (HelperStatus?) -> Void = { [weak self] s in
            // Switched on again meanwhile: the newer choice does its own work.
            guard let self, self.switchings == asked else { return }
            self.applying = false
            guard let s else { self.stops.owed = owed; return }
            self.helperStatus = s
            if self.config.session == nil, !self.restoreManualSlidersIfNeeded() { self.pushConfigQuietly() }
            self.followRestore(s)
        }
        // Everything means the app budgets too, unless the person has set new ones since.
        if owed.everything, apps.budgetCount == 0 { helper.releaseAll(done) } else { releaseMacControls(byItself: owed.byItself, done) }
        return true
    }

    /// The note of the last Restore everything follows what the helper finished by itself since.
    func followRestore(_ s: HelperStatus) {
        if stops.retryNote != nil, pendingNotice == nil { stops.retryNote = nil }
        // "Switch limits off" got no answer then, and the helper says now that they are off.
        if !s.config.enabled, restoreNote == OffWords.answer(stillOn: nil) { restoreNote = nil }
        guard restoreNote != nil, s.restorePending.isEmpty, !userFields.contains(where: { $0.state == .restorePending }) else { return }
        switch stops.result {
        case .pending, .helperSilent:
            guard !s.config.wantsManaging, (s.appBudgetCount ?? 0) == 0 else { return }
            let now: RestoreResult = s.recordUnreadable == true ? .recordUnreadable : .restored
            stops.result = now; restoreNote = now.line
        default: break
        }
    }

    /// Retry was answered, or nil when no answer came. What is still not back stays in the card, which
    /// then says that it was tried; otherwise a click that changed nothing would look like no click.
    func retryAnswered(_ s: HelperStatus?) {
        stops.retrying = false; stops.retryNote = nil
        let time = Date().formatted(date: .omitted, time: .shortened)
        if pendingNotice != nil {
            stops.retryNote = s == nil && helperInstalled ? "The helper did not answer at \(time)." : "Tried again at \(time), still not back."
        } else if s != nil || !helperInstalled { restoreNote = "Nothing is waiting to be given back any more. A setting you changed yourself stays as you set it." }
        if let said = pendingNotice == nil ? restoreNote : stops.retryNote { AccessibilityNotification.Announcement(said).post() }
    }

    /// The same as `restoreNote`, without repeating what the card above already says.
    var shownRestoreNote: String? {
        if case .pending = stops.result, pendingNotice?.items.isEmpty == false { return nil }
        return restoreNote
    }
}

// MARK: not given back yet

struct PendingRestoreCard: View {
    let notice: PendingNotice
    @ObservedObject var state: StopState
    var retry: () -> Void = {}
    var leave: (FieldKey) -> Void = { _ in }
    var more: () -> Void = {}
    /// Longer lists go on in Settings, so that the panel still fits.
    static let most = 3
    @Environment(\.textScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").scaledFont(.system(size: 12.5)).foregroundStyle(Ink.warning).accessibilityHidden(true)
                Text(notice.title).scaledFont(.system(size: 12.5, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            if let n = notice.note { small(n) }
            let shown = Array(notice.items.prefix(Self.most))
            ForEach(shown) { item in
                VStack(alignment: .leading, spacing: 3) {
                    if notice.items.count > 1 { Text(item.title).scaledFont(.system(size: 11.5, weight: .medium)).fixedSize(horizontal: false, vertical: true) }
                    small(item.reason)
                    if state.steps, shown.first(where: { $0.byHand == item.byHand })?.id == item.id { Text(item.byHand).scaledFont(.system(size: 10.5)).fixedSize(horizontal: false, vertical: true) }
                    if state.steps, item.reachable {
                        Button("Leave it as it is") { leave(item.key) }.accessibilityLabel("Leave \(item.title) as it is")
                            .help("Stops trying and keeps this setting as it is now.")
                    }
                }
                .accessibilityElement(children: .contain)
            }
            if let n = state.retryNote { Text(n).scaledFont(.system(size: 10.5, weight: .medium)).fixedSize(horizontal: false, vertical: true) }
            if notice.items.count > Self.most { small("And \(notice.items.count - Self.most) more, in Settings.") }
            FlowRow {
                if !notice.items.isEmpty {
                    Button(state.retrying ? "Trying…" : "Retry", action: retry).disabled(!notice.canRetry || state.retrying).accessibilityLabel("Retry giving it back")
                    Button(state.steps ? "Hide the steps" : "What can I do?") { state.steps.toggle() }
                }
                Button("Details…", action: more).help("Every change and its state, in Settings.")
            }
        }
        .controlSize(ControlSize.fitting(scale))
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Ink.warning.opacity(SystemLook.strongContrast ? 1 : 0.45)))
        .accessibilityElement(children: .contain)
    }
    private func small(_ t: String) -> some View {
        Text(t).scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
    }
}

extension ControlSize {
    /// The system's buttons do not follow the text size, so a larger kind is taken for larger text.
    static func fitting(_ scale: CGFloat) -> ControlSize { scale >= 1.8 ? .extraLarge : scale > 1.2 ? .regular : .small }
}

/// Buttons side by side, or one under the other when the text is too large for that.
struct FlowRow<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content() }
            VStack(alignment: .leading, spacing: 6) { content() }
        }
    }
}

/// The card with the model behind it: the first thing in the panel.
struct PendingRestoreSlot: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let n = model.pendingNotice {
            PendingRestoreCard(notice: n, state: model.stops, retry: { model.retryRestore() }, leave: { model.giveUpRestore($0) },
                               more: { model.showRecoveryList() })
                .arrives(from: .top, before: .move(edge: .top).combined(with: .opacity))
        }
    }
}

// MARK: what goes back, what stays

struct StopPreviewList: View {
    let preview: StopPreview
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            group("Goes back", "arrow.uturn.backward", Ink.free, preview.givesBack, none: preview.emptyBack)
            group("Stays", "pin.fill", Ink.limited, preview.stays, none: preview.emptyStays)
            ForEach(preview.notes, id: \.self) { small($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func group(_ head: String, _ sign: String, _ ink: Color, _ rows: [StopPreview.Row], none: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(head, systemImage: sign).scaledFont(.system(size: 11, weight: .semibold)).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            if rows.isEmpty { small(none) }
            ForEach(rows) { r in
                VStack(alignment: .leading, spacing: 0) {
                    Text(r.title).scaledFont(.system(size: 11.5, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    small(r.detail)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
    private func small(_ t: String) -> some View {
        Text(t).scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// The three ways to stop, one at a time, each with its own button.
struct StopPreviewCard: View {
    let choices: [StopAction]
    let chosen: StopAction
    let preview: StopPreview
    var choose: (StopAction) -> Void = { _ in }
    var act: (StopAction) -> Void = { _ in }
    var close: (() -> Void)? = nil
    @Environment(\.textScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if close != nil {                               // in Settings the row above says it
                Text("What goes back, and what stays").scaledFont(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            // Three words side by side do not fit at the largest sizes.
            if scale > 1.3 { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
            StopPreviewList(preview: preview)
            FlowRow {
                Button(preview.title) { act(chosen) }.disabled(preview.nothingToDo && chosen != .everything)
                if let close { Button("Close", action: close).keyboardShortcut(.cancelAction) }
            }
            .controlSize(ControlSize.fitting(scale))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var picker: some View {
        Picker("Way to stop", selection: Binding(get: { chosen }, set: choose)) {
            ForEach(choices, id: \.self) { Text(Self.word($0)).tag($0) }
        }
        .labelsHidden().accessibilityLabel("Way to stop")
    }
    static func word(_ a: StopAction) -> String {
        switch a { case .goal: return "Goal"; case .limits: return "Limits"; case .everything, .commandLine: return "Everything" }
    }
}

/// Under the "Limit performance" switch: the link, and the card it opens.
struct StopPreviewSlot: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var state: StopState
    var body: some View {
        if let shown = state.shown {
            // A goal that ended meanwhile is no longer offered.
            let choices = model.stopChoices, chosen = choices.contains(shown) ? shown : .limits
            Card {
                StopPreviewCard(choices: choices, chosen: chosen, preview: model.stopPreview(chosen), choose: { state.shown = $0 },
                                act: { model.perform(stop: $0) }, close: { state.shown = nil })
            }
            .arrives(from: .top, before: .opacity)
        } else {
            Button("What goes back, what stays?") { state.shown = model.stopChoices[0] }
                .quietBubble().scaledFont(.system(size: 10.5))
                .help("Shows what each way to stop gives back. It changes nothing.")
        }
    }
}

/// Settings → General → Give the Mac back.
struct StopPreviewSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var state: StopState
    var body: some View {
        DisclosureGroup("What goes back, and what stays", isExpanded: Binding(get: { state.shown != nil }, set: { state.shown = $0 ? .everything : nil })) {
            if let shown = state.shown {
                let choices = model.stopChoices, chosen = choices.contains(shown) ? shown : .limits
                StopPreviewCard(choices: choices, chosen: chosen, preview: model.stopPreview(chosen), choose: { state.shown = $0 }, act: { model.perform(stop: $0) })
                    .padding(.top, 4)
            }
        }
    }
}
