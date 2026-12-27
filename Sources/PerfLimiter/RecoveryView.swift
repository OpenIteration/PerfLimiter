// RecoveryView.swift — "How to undo?": every active change, with the way back for each.
// The view is given plain data, so a picture or a test needs no Mac state. The rules are in
// Recovery.swift (core).
import SwiftUI
import PerfLimiterShared

struct RecoveryList: View {
    let recovery: Recovery
    var note: String? = nil
    var busy = false
    var restore: () -> Void = {}
    var retry: () -> Void = {}
    var leave: (FieldKey) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(recovery.headline).scaledFont(.headline).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Restore everything", action: restore).disabled(busy)
            }
            if let note { line(note) }
            ForEach(recovery.notes, id: \.self) { Text($0).scaledFont(.caption).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true) }
            ForEach(recovery.items) { item in
                Divider()
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.title).scaledFont(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Text(item.stage.word).scaledFont(.caption).foregroundStyle(item.stage.needsAttention ? Ink.warning : Ink.muted)
                    }
                    if !item.detail.isEmpty { line(item.detail) }
                    Text("How to undo: \(item.undo)").scaledFont(.caption).fixedSize(horizontal: false, vertical: true)
                    if let by = item.byHand { line("By hand: \(by)") }
                    if let t = item.lastCheck, [.restorePending, .unknown, .applied].contains(item.stage) {
                        line("Last checked \(t.formatted(date: .omitted, time: .standard))")
                    }
                }
                .accessibilityElement(children: .combine)
                if let key = item.field {
                    HStack {
                        Button("Retry", action: retry).accessibilityLabel("Retry \(item.title)")
                        Button("Leave it as it is") { leave(key) }.accessibilityLabel("Leave \(item.title) as it is")
                    }.controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ text: String) -> some View {
        Text(text).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
    }
}

extension AppModel {
    /// The same reading and the same journals the rest of the window shows.
    var recoveryFacts: RecoveryFacts {
        var f = RecoveryFacts(status: helperStatus, config: config, installed: helperInstalled, answering: helperReachable && helperStatus != nil, asking: askingFirst)
        f.statusAt = stops.heard
        f.userFields = userFields
        f.appBudgets = max(apps.budgetCount, helperStatus?.appBudgetCount ?? 0)
        f.optimizeOn = optimizeOn
        f.extraBrightness = extraBrightness.on
        f.keepAwake = keepAwakeEnds != nil
        f.applying = applying
        f.goal = goalInForce
        f.profilesChooseThemselves = profiles.settings.automatic
        f.measuring = checking || calibrating || trials.underWay
        f.fanRPM = sample.fanRPM
        f.gpuPowerW = sample.gpuPowerW > 0 ? sample.gpuPowerW : nil
        return f
    }
}

private final class SheetShown: ObservableObject { @Published var on = false }

/// Opens the recovery view from the "Give the Mac back" section.
struct RecoveryButton: View {
    @EnvironmentObject var model: AppModel
    var body: some View { Button("How to undo?") { model.stops.list = true } }
}

/// The recovery view over the General page: from the button there, or from the card in the panel, which
/// may be what opens the window in the first place.
struct RecoverySheetHost: ViewModifier {
    @EnvironmentObject var model: AppModel
    @ObservedObject var state: StopState
    @StateObject private var sheet = SheetShown()
    func body(content: Content) -> some View {
        content
            // One turn later, so that a window that is just opening is there to carry the sheet.
            .onAppear { DispatchQueue.main.async { sheet.on = state.list } }
            .onDisappear { state.list = false }
            .onChange(of: state.list) { sheet.on = state.list }
            .sheet(isPresented: Binding(get: { sheet.on }, set: { sheet.on = $0; state.list = $0 })) {
                RecoverySheet(done: { state.list = false }).environmentObject(model).appAccessibility(model.textSize)
            }
    }
}

private struct RecoverySheet: View {
    @EnvironmentObject var model: AppModel
    let done: () -> Void
    var body: some View {
        PageSheet(done: done) {
            RecoveryList(recovery: .plan(model.recoveryFacts), note: model.restoreNote ?? model.stops.retryNote, busy: model.removalBusy,
                         restore: { model.restoreEverything() }, retry: { model.retryRestore() }, leave: { model.giveUpRestore($0) })
        }
    }
}
