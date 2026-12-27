// PowerAlertViews.swift: the optional battery notes and the travel checklist on the Battery page.
import SwiftUI
import PerfLimiterCore

extension AppModel {
    static func loadPowerAlerts() -> PowerAlertConfig {
        UserDefaults.standard.data(forKey: "powerAlerts").flatMap { try? JSONDecoder().decode(PowerAlertConfig.self, from: $0) } ?? PowerAlertConfig()
    }

    func setPowerAlerts(_ change: (inout PowerAlertConfig) -> Void) {
        var c = powerAlerts
        change(&c)
        guard c != powerAlerts else { return }
        let first = c.anyOn && !powerAlerts.anyOn
        powerAlerts = c
        UserDefaults.standard.set(try? JSONEncoder().encode(c), forKey: "powerAlerts")
        if !c.anyOn { powerAlertText = nil }
        if first { ReminderNotifier.shared.request { [weak self] s in self?.notificationStatus = s } }
        evaluatePowerAlerts()
    }

    /// After each battery reading. A simulated reading is shown in the window but never sent out.
    func evaluatePowerAlerts() {
        let b = battery
        guard b.facts.hasBattery, !b.isStale(now: Date()) else { return }
        let due = PowerAlerts.evaluate(percent: b.facts.chargePercent, onAC: b.onAC, isCharging: b.isCharging, fullyCharged: b.fullyCharged,
                                       time: Date().timeIntervalSince1970, config: powerAlerts, state: &powerAlertState)
        if let said = powerAlertSaid, !said.stillHolds(percent: b.facts.chargePercent, onAC: b.onAC, isCharging: b.isCharging, fullyCharged: b.fullyCharged, config: powerAlerts) {
            powerAlertText = nil; powerAlertSaid = nil
        }
        for a in due {
            powerAlertText = a.text; powerAlertSaid = a.alert
            logEvent(.reminder, a.text)
            if !b.simulated { ReminderNotifier.shared.post(note: a.text, title: "Battery", id: a.alert.rawValue) }
        }
    }
}

struct PowerAlertSection: View {
    @EnvironmentObject var model: AppModel

    private func toggle(_ title: String, _ key: WritableKeyPath<PowerAlertConfig, Bool>) -> some View {
        Toggle(title, isOn: Binding(get: { model.powerAlerts[keyPath: key] }, set: { on in model.setPowerAlerts { $0[keyPath: key] = on } }))
    }

    var body: some View {
        Section {
            toggle("When the battery is low (\(Int(model.powerAlerts.lowAt)) %)", \.low)
            if model.powerAlerts.low {
                Stepper("Low level: \(Int(model.powerAlerts.lowAt)) %", value: Binding(get: { model.powerAlerts.lowAt }, set: { v in model.setPowerAlerts { $0.lowAt = v } }), in: 5...50, step: 5)
            }
            toggle("When the power adapter is disconnected", \.unplugged)
            toggle("When the charge falls while plugged in", \.fallingOnAdapter)
            toggle("When charging pauses for ten minutes", \.chargingPaused)
            if let t = model.powerAlertText {
                HStack(alignment: .top) {
                    Label(t, systemImage: "bell").scaledFont(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Dismiss") { model.powerAlertText = nil }.controlSize(.small)
                }
            }
            Text("Each is said once per occasion, as a macOS notification if you allow it. Nothing on the Mac is changed, and none is sent while it sleeps.")
                .scaledFont(.caption).foregroundStyle(Ink.muted)
        } header: { Text("Battery notes").spot(.batteryNotes) }
    }
}

struct TravelSection: View {
    @EnvironmentObject var model: AppModel
    /// Open until put away once; the button brings it back.
    @AppStorage("travelGuide.put-away") private var putAway = false

    var body: some View {
        Section {
            if putAway {
                Button("Ready for travel?") { putAway = false }.controlSize(.small)
            } else {
                let b = model.battery
                ForEach(TravelGuide.steps(percent: b.facts.chargePercent, onAC: b.onAC, lowPowerModeOn: ProcessInfo.processInfo.isLowPowerModeEnabled), id: \.self) {
                    Label($0, systemImage: "checkmark.circle").scaledFont(.caption).fixedSize(horizontal: false, vertical: true)
                }
                Button("Put away") { putAway = true }.controlSize(.small)
            }
        } header: { Text("Ready for travel") }
    }
}
