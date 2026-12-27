// LimitsNowViews.swift: the switch and the levels of the menu-bar panel, first on the Limits page as well.
// The panel cannot be opened from here, so a search for a limit, or a click on a reading, has a real control
// to go to. The parts are the panel's own and call the same functions: there is one setting, shown twice.
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared

struct LimitsNowSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let ready = model.helperReachable, on = model.config.enabled
        Section {
            Toggle(isOn: Binding(get: { on || model.activationAsking }, set: { model.switchLimits($0) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Limit performance")
                    Text(on ? StopPreview.switchLine(model.recoveryFacts) : "Off. The levels below wait until this is on.").scaledFont(.caption).foregroundStyle(Ink.muted)
                }
            }
            .disabled(!ready && !on).spot(.limitSwitch)            // Off works without an answer, too
            if model.activationAsking {
                ActivationCard(changes: ActivationPreview.changes(config: model.config, preview: model.cpuPreview, hasGPUCap: model.chip.hasGPUPowerCap),
                               cancel: { model.activationAsking = false }, proceed: model.acceptActivation)
            }
            Toggle("Link CPU and GPU", isOn: Binding(get: { model.config.linked }, set: { model.setLinked($0) })).disabled(!ready).spot(.link)
            LevelSlider(title: model.config.linked ? "All compute" : "CPU", symbol: model.config.linked ? "link" : "cpu", color: model.config.linked ? Palette.limited : Palette.cpu,
                        ink: model.config.linked ? Ink.limited : Ink.cpu, value: model.config.cpuLevel, subtitle: model.cpuPreview.budget + (model.config.linked ? " · " + gpuLine : ""), enabled: ready, onChange: model.setCPU)
                .labelsHidden().help(CPULevelPreview.budgetExplanation).spot(.cpuLevel)
            if !model.config.linked {
                if model.chip.hasGPUPowerCap {
                    LevelSlider(title: "GPU", symbol: "square.stack.3d.up.fill", color: Palette.gpu, ink: Ink.gpu, value: model.config.gpuLevel, subtitle: gpuLine, enabled: ready, onChange: model.setGPU).labelsHidden().spot(.gpuLevel)
                } else { without("GPU", "This Mac’s GPU takes no power limit").spot(.gpuLevel) }
            }
        } header: { Text("Limits now") } footer: { Text("The same switch and levels as in the panel.").scaledFont(.caption).foregroundStyle(Ink.muted) }

        Section {
            if model.overclockAvailable || model.overclockOn { OverclockRow().spot(.sustained) }
            else { without("Sustained performance", ready ? "The installed helper does not offer it" : "Needs the helper").spot(.sustained) }
            if ExtraBrightness.supported { ExtraBrightnessRow(boost: model.extraBrightness).spot(.extraBrightness) }
            else { without("Extra brightness", "Needs an XDR screen").spot(.extraBrightness) }
        } header: { Text("Extra performance and brightness") }
    }

    private var gpuLine: String { GPUWords.subtitle(config: model.config, hasCap: model.chip.hasGPUPowerCap, readBackW: model.helperReachable ? model.helperStatus?.gpuCapW : nil) }
    private func without(_ title: String, _ why: String) -> some View { LabeledContent(title) { Text(why).foregroundStyle(Ink.muted) } }
}
