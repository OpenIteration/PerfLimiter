// Activation.swift: before "Limit performance" is switched on for the first time, what it will
// change is listed, with Cancel and Continue.
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared

/// Whether the list has been seen and accepted.
struct FirstActivation {
    static let key = "activationExplained"
    let defaults: UserDefaults
    var needed: Bool { !defaults.bool(forKey: Self.key) }
    func accept() { defaults.set(true, forKey: Self.key) }
}

extension AppModel {
    var firstActivation: FirstActivation { FirstActivation(defaults: .standard) }

    /// The switch in the panel. Off is never held up.
    func switchLimits(_ on: Bool) {
        if on, firstActivation.needed { activationAsking = true; return }
        activationAsking = false
        byHand()
        setEnabled(on)
    }
    /// The menu command. It works from any window, and the question before the first use is drawn only in the panel
    /// and on the Limits page: without the panel, that page is opened.
    func switchLimitsFromMenu() {
        switchLimits(!config.enabled)
        if activationAsking, !panelVisible { go(to: "limits", .limitSwitch) }
    }
    func acceptActivation() {
        guard activationAsking else { return }
        if !HelperClient.readOnly { firstActivation.accept() }
        activationAsking = false
        byHand()
        setEnabled(true)
    }
}

struct ActivationCard: View {
    var changes: [String]
    var cancel: () -> Void
    var proceed: () -> Void
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Label("What will change", systemImage: "list.bullet").scaledFont(.system(size: 12, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                ForEach(changes, id: \.self) { c in
                    Text("• " + c).scaledFont(.system(size: 10.5)).fixedSize(horizontal: false, vertical: true)
                }
                Text("Turning the switch off, or Restore everything, hands it all back.")
                    .scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Continue", action: proceed).buttonStyle(.borderedProminent)
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
