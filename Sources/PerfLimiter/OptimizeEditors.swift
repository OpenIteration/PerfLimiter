// OptimizeEditors.swift: the decision in force, and the editable thresholds and Desk profile.
import SwiftUI
import PerfLimiterCore

/// What Optimize is doing now, what it left alone, when it ends and how to take it back.
struct DecisionSection: View {
    var decision: Decision
    var ends: Date?
    var undo: () -> Void

    static func valueText(_ a: ProposedAction) -> String {
        guard let v = a.value else { return "released" }
        switch a.control {
        case .gpuCap: return "\(Int(v)) %"
        case .brightness: return "at most \(Int(v)) %"
        case .lowPowerMode: return "on"
        }
    }
    /// "brightness: not approved, left alone" in words.
    static func skippedLines(_ d: Decision) -> [String] {
        d.skipped.compactMap { line in
            OptimizeControl(rawValue: String(line.prefix { $0 != ":" })).map { "Skipped: \(AppModel.name($0)), which is not switched on, is held back, or which you took back." }
        }
    }

    var body: some View {
        let changes = decision.actions.filter { $0.value != nil }
        Section {
            Text(decision.why).scaledFont(.callout)
            if changes.isEmpty { Text("Nothing is changed by this decision.").scaledFont(.caption).foregroundStyle(Ink.muted) }
            ForEach(changes, id: \.control) { a in
                Text("• \(AppModel.name(a.control)) → \(Self.valueText(a)) — \(a.reason)").scaledFont(.caption)
            }
            ForEach(Self.skippedLines(decision), id: \.self) { Text($0).scaledFont(.caption).foregroundStyle(Ink.muted) }
            if !changes.isEmpty {
                Text(ends.map { "Ends at \($0.formatted(date: .omitted, time: .shortened)), or sooner when the level or power source changes." }
                     ?? "Stays until the level or power source changes.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
                Button("Undo this decision", action: undo).controlSize(.small)
            }
        } header: { Text("Current decision") }
    }
}

/// The battery levels, what each applies, and the Desk profile for the power adapter. Every value
/// is brought into order before it is saved (PolicyConfig.validated).
struct ThresholdSections: View {
    @Binding var thresholds: PolicyConfig

    var body: some View {
        Section {
            level("Balanced", \.balancedAt, exit: \.balancedExit, gpu: \.gpuBalanced, brightness: \.brightnessBalanced)
            level("Saver (adds Low Power Mode)", \.saverAt, exit: \.saverExit, gpu: \.gpuSaver, brightness: \.brightnessSaver)
            level("Reserve", \.reserveAt, exit: \.reserveExit, gpu: \.gpuReserve, brightness: \.brightnessReserve)
            Stepper(thresholds.expiresAfterMinutes > 0 ? "Changes end after \(Int(thresholds.expiresAfterMinutes / 60)) h \(Int(thresholds.expiresAfterMinutes) % 60) min" : "Changes end only when the level changes",
                    value: $thresholds.expiresAfterMinutes, in: 0...1440, step: 30)
            Button("Back to the starting values") { thresholds = PolicyConfig() }.controlSize(.small).disabled(thresholds == PolicyConfig())
            Text("These are PerfLimiter's starting values, not Apple recommendations or promised savings. Only the controls switched on above are used.")
                .scaledFont(.caption).foregroundStyle(Ink.muted)
        } header: { Text("On battery") }

        Section {
            Stepper(thresholds.gpuDesk < 100 ? "GPU limit \(thresholds.gpuDesk) %" : "GPU: released", value: $thresholds.gpuDesk, in: 10...100, step: 10)
            Stepper(thresholds.brightnessDesk < 100 ? "Brightness at most \(Int(thresholds.brightnessDesk)) %" : "Brightness: released",
                    value: $thresholds.brightnessDesk, in: 25...100, step: 5)
            Text("What applies on the power adapter while Optimize is on. As shipped, everything is released.")
                .scaledFont(.caption).foregroundStyle(Ink.muted)
        } header: { Text("Desk profile (on the power adapter)") }
    }

    private func level(_ name: String, _ at: WritableKeyPath<PolicyConfig, Double>, exit: WritableKeyPath<PolicyConfig, Double>, gpu: WritableKeyPath<PolicyConfig, Int>, brightness: WritableKeyPath<PolicyConfig, Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).scaledFont(.callout.weight(.medium))
            HStack(spacing: 14) {
                Stepper("At \(Int(thresholds[keyPath: at])) % and below", value: $thresholds[dynamicMember: at], in: 1...90, step: 5)
                Stepper("left at \(Int(thresholds[keyPath: exit])) %", value: $thresholds[dynamicMember: exit], in: 2...95, step: 1)
                Stepper("GPU \(thresholds[keyPath: gpu]) %", value: $thresholds[dynamicMember: gpu], in: 10...100, step: 10)
                Stepper("Brightness \(Int(thresholds[keyPath: brightness])) %", value: $thresholds[dynamicMember: brightness], in: 25...100, step: 5)
            }
            .scaledFont(.caption.monospacedDigit())
        }
    }
}
