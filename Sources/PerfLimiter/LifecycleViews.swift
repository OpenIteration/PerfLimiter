// LifecycleViews.swift — the first-run login question, "Restore everything", and Disable or Uninstall.
import SwiftUI
import PerfLimiterShared

/// The first question, shown in the panel until it is answered. Nothing is added to Login Items before "Continue".
struct LoginChoiceCard: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Label("Open PerfLimiter when you log in?", systemImage: "power").scaledFont(.system(size: 12, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(OnboardingWords.monitoring + " Nothing is added to your Login Items until you press Continue. You can change this later in Settings.")
                    .scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                Toggle("Open PerfLimiter at login", isOn: $model.loginWanted).toggleStyle(.checkbox).scaledFont(.system(size: 11.5))
                if !model.inApplications {
                    Text("PerfLimiter is not in your Applications folder. Move it there first, or the login item stops working when the app moves.")
                        .scaledFont(.system(size: 10.5)).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true)
                }
                if let n = model.loginNote { Text(n).scaledFont(.system(size: 10.5)).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Button("Continue") { model.answerLogin(open: model.loginWanted) }
                        .buttonStyle(.borderedProminent)
                    Button("Not now") { model.answerLogin(open: false) }
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The switch in Settings, with what macOS really says.
struct LoginRows: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Toggle("Open PerfLimiter at login", isOn: Binding(get: { model.loginStatus.registered }, set: { model.setLaunchAtLogin($0) })).spot(.login)
        HStack(alignment: .firstTextBaseline) {
            Label(model.loginStatus.line, systemImage: model.loginStatus == .needsApproval ? "exclamationmark.triangle.fill" : "info.circle")
                .scaledFont(.caption).foregroundStyle(model.loginStatus == .needsApproval ? Ink.warning : Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Open Login Items") { SystemLoginService.openSettings() }.controlSize(.small)
        }
        if let n = model.loginNote { Text(n).scaledFont(.caption).foregroundStyle(Ink.warning) }
    }
}

struct RestoreSection: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Section {
            HStack(alignment: .firstTextBaseline) {
                Text(model.managerLine).scaledFont(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Restore everything") { model.restoreEverything() }
                    .help("Hands everything back to macOS and keeps PerfLimiter running (⇧⌘R).")
                    .disabled(model.removalBusy)
            }
            if let n = model.restoreNote { Text(n).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
            Text("Limits, fans, GPU memory, brightness and app budgets go back to macOS. PerfLimiter keeps running; alerts and settings stay. Shortcut: ⇧⌘R.")
                .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            StopPreviewSection(state: model.stops)
            RecoveryButton()
        } header: { Text("Give the Mac back").spot(.restore) }
    }
}

/// Disable and Uninstall: asked in place, with every step named before anything happens.
struct RemovalSection: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Section {
            if let choices = model.removal { confirmation(choices) } else {
                HStack {
                    Button("Disable PerfLimiter…") { model.removalNote = nil; model.removal = RemovalChoices() }
                    Button("Uninstall PerfLimiter…") { model.removalNote = nil; model.removal = RemovalChoices(uninstall: true) }
                }
                Text("Disable restores everything, takes PerfLimiter out of the background and quits. Uninstall also shows the app in the Finder so you can put it in the Trash. You see the steps first.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
        } header: { Text(model.removal.map { $0.uninstall ? "Uninstall PerfLimiter" : "Disable PerfLimiter" } ?? "Turn PerfLimiter off").spot(.removal) }
    }

    @ViewBuilder private func confirmation(_ choices: RemovalChoices) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            step("arrow.uturn.backward", "Restore everything PerfLimiter changed. If something cannot be restored, nothing is removed.")
            if choices.uninstall, model.helperInstalled { step("lock.shield", "Remove the helper. macOS asks for your administrator password.") }
            step("power", "Remove PerfLimiter from your Login Items.")
            step("xmark.circle", "Quit: readings, app budgets, alerts and reminders stop.")
            if choices.uninstall { step("trash", "Show PerfLimiter in the Finder, so that you can drag it to the Trash.") }
            step("gearshape", choices.removeSettings ? "Remove the settings PerfLimiter saved for you on this Mac, with the comparison results and local AI figures you entered." : "Your settings are kept on this Mac.")
        }
        if !choices.uninstall, model.helperInstalled {
            Toggle("Also remove the helper, the part that runs in the background (asks for your password)",
                   isOn: Binding(get: { choices.removeHelper }, set: { model.removal?.removeHelper = $0 }))
        }
        Toggle("Also delete the recorded history and battery trend (this cannot be undone)",
               isOn: Binding(get: { choices.deleteHistory }, set: { model.removal?.deleteHistory = $0 }))
        Toggle("Also remove my settings (this cannot be undone)",
               isOn: Binding(get: { choices.removeSettings }, set: { model.removal?.removeSettings = $0 }))
        if let n = model.removalNote { Text(n).scaledFont(.caption).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true) }
        HStack {
            Button("Cancel") { model.removal = nil; model.removalNote = nil }.keyboardShortcut(.cancelAction)
            Spacer()
            if model.removalBusy { ProgressView().controlSize(.small) }
            Button(choices.uninstall ? "Uninstall and quit" : "Disable and quit", role: .destructive) { model.performRemoval() }
        }
        .disabled(model.removalBusy)
    }

    private func step(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// ⇧⌘R in a window that has no Restore button on show.
struct RestoreShortcut: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button("Restore everything") { model.restoreEverything() }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .opacity(0).accessibilityHidden(true)
    }
}
