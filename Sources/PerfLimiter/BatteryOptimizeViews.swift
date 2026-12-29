// BatteryOptimizeViews.swift — the Battery page (read-only) and the Optimize page.
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared

struct BatteryTab: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var chargeLimit = ChargeLimitModel()
    var body: some View {
        let b = model.battery
        var f = b.facts
        f.age = b.hasArrived && !b.simulated ? b.age(now: Date()) : 0
        let advice = BatteryAdvisor.advise(f)
        return Form {
            if !b.hasArrived {
                Section { Text("Reading the battery…").foregroundStyle(Ink.muted) }
            } else if !f.hasBattery {
                Section { Text(advice.headline); Text(advice.detail).scaledFont(.caption).foregroundStyle(Ink.muted) }
            } else {
                if b.simulated {
                    Section { Label("TEST MODE — the charge level and power source below are simulated.", systemImage: "exclamationmark.triangle").foregroundStyle(Ink.warning) }
                }
                Section {
                    row("Charge now", pct(f.chargePercent), "How full the battery is at this moment.")
                    row("Maximum capacity", pct(f.maxCapacityPercent).map { $0 + " of new" }, "How much charge it can hold compared with new. Source: \(b.capacitySource.isEmpty ? "not reported" : b.capacitySource).")
                    row("Cycle count", f.cycleCount.map(String.init), advice.cycleLine ?? "One cycle is use that adds up to a full battery. It is not a percentage of battery life.")
                    row("Condition (macOS)", f.condition == .normal ? "Normal" : f.condition == .serviceRecommended ? "Service Recommended" : nil,
                        "macOS's own verdict. It always takes precedence over any figure above.")
                } header: { Text("The battery itself") }
                Section {
                    row("Power source", b.onAC ? "Power adapter" + (b.adapterWatts.map { " · rated \($0) W" } ?? "") : "Battery",
                        b.onAC ? (b.isCharging ? "Charging." : "Not charging right now — normal when a charge limit holds the level or the battery is full.") + " The rating is the adapter's maximum, not what it is delivering." : "Running on battery.")
                    row("Battery power", b.batteryWatts.map { abs($0) < 0.05 ? "0 W" : String.localizedStringWithFormat("%.1f W %@", abs($0), $0 > 0 ? "in" : "out") },
                        (b.batteryWatts == nil ? ReadingQuality.unavailable : ReadingQuality.derived.aged(Date().timeIntervalSince(b.takenAt))).word + ". Power flowing into (charging) or out of (discharging) the battery, from its voltage and current.")
                    row("Time estimate", b.minutesRemaining.map { "\($0 / 60) h \($0 % 60) min " + (b.onAC ? "to full" : "remaining") }, "From macOS. Shown only when macOS provides one.")
                    Text(b.isStale(now: Date()) ? "Old reading, from \(b.takenAt.formatted(date: .omitted, time: .standard)): no newer one has arrived."
                                                : "Read \(b.takenAt.formatted(date: .omitted, time: .standard))")
                        .scaledFont(.caption2).foregroundStyle(b.isStale(now: Date()) ? Ink.warning : Ink.muted)
                } header: { Text("Right now") }
                Section {
                    Text(advice.headline).scaledFont(.callout.weight(.medium))
                    if !advice.detail.isEmpty { Text(advice.detail).scaledFont(.caption).foregroundStyle(Ink.muted) }
                    HStack {
                        Button("Open Battery Settings") { model.openBatterySettings() }
                        if advice.showServiceLink, let u = URL(string: BatteryAdvice.serviceURL) { Link("Apple service", destination: u) }
                        if let u = URL(string: BatteryAdvice.cycleLookupURL) { Link("Apple's cycle counts", destination: u) }
                    }.controlSize(.small)
                    Text("These are readings. PerfLimiter does not guess replacement dates, cost or remaining life.")
                        .scaledFont(.caption).foregroundStyle(Ink.muted)
                } header: { Text("What this means") }
                MaximumChargeSection(limit: chargeLimit, charge: f.chargePercent, status: b.chargingWords, simulated: b.simulated, openBatterySettings: model.openBatterySettings)
                ChargingFeaturesSection(features: ChargingFeature.all(major: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                                                                      minor: ProcessInfo.processInfo.operatingSystemVersion.minorVersion),
                                        openBatterySettings: model.openBatterySettings)
                ChargeReminderSection()
                PowerAlertSection()
                TravelSection()
                Section {
                    let days = model.history.batteryDays
                    if let note = model.batteryNote { Text(note).scaledFont(.caption) }
                    BatteryTrendRows(days: days, hover: $model.historyHover)
                } header: { Text("Health trend") }
            }
            ForEach(Array(b.ups.enumerated()), id: \.offset) { _, u in
                Section {
                    row("Charge", pct(u.chargePercent), "The UPS’s own battery, not the Mac’s. Nothing is decided from it.")
                    row("State", u.onItsBattery ? "Running on its battery" : u.isCharging ? "Charging" : "On mains power",
                        u.minutesRemaining.map { "About \($0 / 60) h \($0 % 60) min left, as the UPS reports it." } ?? "")
                } header: { Text("UPS — \(u.name)") }
            }
        }
        .formStyle(.grouped)
    }
    private func pct(_ v: Double?) -> String? { v.map { "\(Int($0.rounded())) %" } }
    private func row(_ title: String, _ value: String?, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(title); Spacer(); Text(value ?? "Not reported").monospacedDigit().foregroundStyle(value == nil ? Ink.muted : Color.primary) }
            Text(note).scaledFont(.caption).foregroundStyle(Ink.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

struct OptimizeTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let settings = model.optimizeSettings, disabled = settings.activation == .disabled
        Form {
            if !model.consentAsked.isEmpty { Section { ConsentRows() } }
            Section {
                Picker("Mode", selection: Binding(get: { model.optimizeOn ? .on : settings.activation }, set: { model.setOptimizeActivation($0) })) {
                    Text("Disabled").tag(OptimizeActivation.disabled)
                    Text("Preview").tag(OptimizeActivation.preview)
                    Text("On").tag(OptimizeActivation.on)
                }
                .pickerStyle(.segmented)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusTitle).scaledFont(.callout.weight(.medium))
                        Text(statusDetail).scaledFont(.caption).foregroundStyle(Ink.muted)
                    }
                    Spacer()
                    if model.optimizeOn {
                        Button("Turn off & restore") { model.setEnabled(false) }
                    } else {
                        Button("Start Optimize") { model.startOptimize() }
                            .disabled(disabled || model.optimizeAllowed.isEmpty || !model.helperReachable || model.config.enabled)
                    }
                }
                if let p = model.optimizeProblem { Text(p).scaledFont(.caption).foregroundStyle(Ink.warning) }
                if model.optimizeOn {
                    HStack {
                        if model.optimizePause == nil {
                            Text("Pause:").scaledFont(.caption)
                            Button("15 minutes") { model.pauseOptimize(.fifteenMinutes) }
                            Button("Until unplugged") { model.pauseOptimize(.untilUnplugged) }.disabled(!model.battery.onAC)
                            Button("Until I resume") { model.pauseOptimize(.untilResumed) }
                        } else {
                            Button("Resume now") { model.resumeOptimize() }
                        }
                    }.controlSize(.small)
                    if model.optimizePause == nil, let idle = model.optimizeDecision?.idleExplanation {
                        Text(idle).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                    }
                } else if model.config.enabled {
                    Text(model.goals.setsLevels ? "The goal “\(model.goals.run?.goal.name ?? "")” has set limits. Stop it first; Optimize and a goal with limits do not run together."
                         : "Manual limits are on. Turn them off first; Optimize and Manual do not run together.").scaledFont(.caption).foregroundStyle(Ink.muted)
                } else if model.optimizeAllowed.isEmpty, !disabled {
                    Text("Switch on at least one control below. At first none is.").scaledFont(.caption).foregroundStyle(Ink.muted)
                }
                Toggle("Resume Optimize after a normal restart", isOn: $model.resumeOptimizeAfterRestart).spot(.resumeOptimize)
                Text("Off by default. It resumes only after a restart or logout macOS announced, with the helper ready and nothing left to restore. Turning Optimize off or quitting yourself ends it.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
            } header: { Text("Optimize").spot(.optimize) }

            // Paused, its changes are released.
            if model.optimizeOn, model.optimizePause == nil, let d = model.optimizeDecision {
                DecisionSection(decision: d, ends: model.optimizeEnds, undo: model.undoOptimizeDecision)
            }

            Section {
                ForEach(OptimizeControl.allCases, id: \.self) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Toggle(AppModel.name(c), isOn: Binding(get: { model.optimizeAllowed.contains(c) }, set: { model.setOptimizeAllowed(c, $0) }))
                            if model.optimizeDropped.contains(c) {
                                Button("Resume") { model.resumeControl(c) }.controlSize(.small)
                            }
                        }
                        Text(model.optimizeDropped.contains(c) ? "You changed this yourself — Optimize has let go of it." : explain(c))
                            .scaledFont(.caption).foregroundStyle(Ink.muted)
                        if c == .gpuCap, model.gpuLimitHeldBack {
                            Text(OSGate.reason).scaledFont(.caption).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } header: { Text("What Optimize may change").spot(.optimizeControls) }

            if !disabled {
                Section {
                    let p = model.optimizePreview
                    Text(p.why).scaledFont(.callout)
                    let changes = p.actions.filter { $0.value != nil }
                    if changes.isEmpty {
                        Text("Nothing would be changed right now. " + (p.idleExplanation ?? "")).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(changes, id: \.control) { a in
                            Text("• \(AppModel.name(a.control)) → \(DecisionSection.valueText(a)) — \(a.tradeoff)").scaledFont(.caption)
                        }
                    }
                    ForEach(DecisionSection.skippedLines(p), id: \.self) { Text($0).scaledFont(.caption).foregroundStyle(Ink.muted) }
                } header: { Text("Preview — what would happen now") }
            }

            ThresholdSections(thresholds: Binding(get: { model.optimizeSettings.thresholds },
                                                  set: { t in model.changeOptimizeSettings { $0.thresholds = t } }))

            Section {
                if model.optimizeLog.isEmpty { Text("Nothing yet. While Optimize is on, each change is listed here with its reason.").scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
                ForEach(Array(model.optimizeLog.suffix(8).reversed().enumerated()), id: \.offset) { _, e in
                    HStack(alignment: .top) {
                        Text(e.time.formatted(date: .omitted, time: .shortened)).scaledFont(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
                        Text(e.text).scaledFont(.caption)
                    }
                }
            } header: { Text("Why now?") }
        }
        .formStyle(.grouped)
    }
    private var statusTitle: String {
        if !model.optimizeOn { return model.optimizeSettings.activation == .disabled ? "Optimize is disabled" : "Optimize is off: preview only" }
        if let p = model.optimizePause { return p }
        return "Optimize is on — " + (model.optimizeDecision?.band.rawValue.capitalized ?? "starting")
    }
    private var statusDetail: String {
        if model.battery.simulated { return "TEST MODE — simulated battery level. " + (model.optimizeDecision?.why ?? "") }
        if !model.optimizeOn {
            return model.optimizeSettings.activation == .disabled ? "Nothing is worked out and nothing is changed."
                                                                  : "It starts only when you choose On or press Start Optimize, and never by itself unless you choose resuming below."
        }
        return model.optimizeDecision?.why ?? ""
    }
    private func explain(_ c: OptimizeControl) -> String {
        switch c {
        case .gpuCap: return "Experimental. Limits GPU power for every app. Graphics and local AI run slower while it applies."
        case .brightness: return "Experimental. Only ever dims the built-in display; change brightness yourself and it lets go."
        case .lowPowerMode: return "macOS Low Power Mode, at the Saver level and below. Slows the whole Mac and may lower the display refresh rate."
        }
    }
}
