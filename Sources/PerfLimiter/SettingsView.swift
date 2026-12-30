// SettingsView.swift — the settings window.
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    /// Only for pictures: a window as high as this, so that a whole page can be looked at.
    var tall: CGFloat?
    var body: some View {
        Group {
            if model.settingsVisible || model.alwaysDraw { pages } else { Color.clear }
        }
        .frame(width: 900 * min(model.textSize.scale, 1.4), height: tall ?? 560 * min(model.textSize.scale, 1.25))
        .background(WindowVisibilityReader(closed: { model.expert.leave() }) { v in if model.settingsVisible != v { model.settingsVisible = v } })
        .background(RestoreShortcut())
        .background(PaletteShortcut())
        .overlay { ReadingFlight(link: model.inside) }
        .overlay { PaletteLayer(workspace: model.workspace) }
        .modifier(NotesSettings())
        .appAccessibility(model.textSize, shown: model.settingsVisible || model.alwaysDraw)
    }

    private var pages: some View {
        NavigationSplitView {
            SettledSidebar(model: model, tab: model.settingsTab, words: model.settingsSearch).equatable()
                .toolbar(removing: .sidebarToggle)
        } detail: {
            let page = SettingsPage.from(model.settingsTab)
            VStack(spacing: 0) {
                PageHead(page: page)
                content(page).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
                .landsOnSpots(model.workspace, page: page)
                .modifier(QuietUnderPalette(workspace: model.workspace))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(page.title)
        }
        .environmentObject(model)
    }

    @ViewBuilder private func content(_ page: SettingsPage) -> some View {
        switch page {
        case .general: GeneralTab().disabled(model.checking)
        case .limits: LimitsTab().disabled(model.checking)
        case .profiles:
            VStack(spacing: 0) {
                if !model.consentAsked.isEmpty { ConsentRows().padding([.horizontal, .top]) }
                ProfilesPage(profiles: model.profiles).disabled(model.checking)
            }
        case .goals:
            VStack(spacing: 0) {
                if !model.consentAsked.isEmpty { ConsentRows().padding([.horizontal, .top]) }
                GoalsPage(goals: model.goals).disabled(model.checking)
            }
        case .ai: AITab(page: model.aiPage).disabled(model.checking)
        case .optimize: OptimizeTab().disabled(model.checking)
        case .battery: BatteryTab()
        case .history: HistoryTab()
        case .replay: ReplayPage(desk: model.replay, newest: model.sample.date, inside: model.showMomentInside)
        case .hardware: HardwareTab()
        case .monitor: MonitorTab()
        case .check: CheckTab(check: model.deviceCheck)
        case .helper: HelperTab()
        case .about: AboutTab()
        case .support: SupportView(donation: model.donation)
        case .assistant: AssistantPage(desk: model.assistant)
        }
    }
}

/// The list is drawn again for another page or another search word, and not for every new reading.
struct SettledSidebar: View, Equatable {
    let model: AppModel, tab: String, words: String
    nonisolated static func == (a: Self, b: Self) -> Bool { a.tab == b.tab && a.words == b.words && a.model === b.model }
    var body: some View {
        SettingsSidebar(selection: Binding(get: { model.settingsTab }, set: { model.settingsTab = $0 }), search: Binding(get: { model.settingsSearch }, set: { model.settingsSearch = $0 }),
                        openApps: { model.apps.openWindow() })
            .environment(\.sidebarFoot, SidebarActions(workspace: model.workspace, find: model.togglePalette, undo: model.undoLastSetting))
    }
}

struct GeneralTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            // While a Disable or Uninstall is being confirmed it is the first thing on the page.
            if model.removal != nil { RemovalSection() }
            HelperNotice()
            Section {
                LoginRows()
                Picker("Menu bar shows", selection: $model.menuBarStyle) {
                    Text("Icon only").tag("icon")
                    Text("CPU %").tag("cpu")
                    Text("CPU % and GPU %").tag("cpugpu")
                    Text("CPU over GPU, two lines").tag("stacked")
                }
                .spot(.menuBar)
                Picker("Which comes first", selection: Binding(get: { model.panelChoice.gpuFirst }, set: { model.panelChoice.putFirst(gpu: $0) })) {
                    Text("CPU").tag(false)
                    Text("GPU").tag(true)
                }
                .help("The order in the menu bar and of the two meters in the panel.").spot(.menuBarOrder)
                LabeledContent("Also in the menu bar") {
                    HStack {
                        ForEach(MenuBarReading.allCases, id: \.self) { e in
                            Toggle(e.title, isOn: Binding(get: { model.menuBarExtras.contains(e) },
                                                          set: { if $0 { model.menuBarExtras.insert(e) } else { model.menuBarExtras.remove(e) } }))
                        }
                    }
                    .toggleStyle(.checkbox)
                }
                .spot(.menuBarExtras)
                Toggle("Play a sound when the power adapter is connected", isOn: $model.chargingSound).spot(.adapterSound)
                Toggle("Read less often on battery", isOn: $model.slowOnBattery)
                    .help("Takes readings half as often while the Mac runs on its battery, also with a window open.").spot(.slowReadings)
                Toggle("Show “Buy me a beer” in the panel", isOn: $model.showSupportButton).spot(.supportButton)
                Text("While limits are on, the menu bar always shows the active levels. Closing this window keeps PerfLimiter running; Quit & restore gives the Mac back to macOS.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
            }
            PanelChoiceSection(choice: $model.panelChoice)
            RestoreSection()
            KeepAwakeSection(endsAt: model.keepAwakeEnds, lastEnd: model.keepAwakeEnded, start: model.startKeepAwake, cancel: { model.endKeepAwake(.cancelled) })
            Section {
                Picker("Text size", selection: $model.textSize) { ForEach(TextSize.allCases, id: \.self) { Text($0.title).tag($0) } }.spot(.looks)
                Picker("Appearance", selection: $model.appearance) { ForEach(AppAppearance.allCases, id: \.self) { Text($0.title).tag($0) } }
                DepthToggle()
                LivelyToggle()
                Text("These change PerfLimiter’s own windows, not macOS. Reduce Motion and Increase Contrast from System Settings are followed. The menu bar, window tabs and some system controls keep their usual size.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            } header: { Text("How PerfLimiter looks") }
            Section {
                Toggle("Resume limits after a normal restart", isOn: Binding(get: { model.config.resumeAfterRestart == true }, set: { v in model.update { $0.resumeAfterRestart = v } })).spot(.restart)
                    .disabled(!model.helperReachable)
                if !model.helperReachable { Text("This one is kept by the helper, so it can only be changed while the helper runs.").scaledFont(.caption).foregroundStyle(Ink.muted) }
                Text("Off by default. Turning limits off, quitting PerfLimiter, a crash, or a setting that could not be restored always blocks resuming. Quitting the app restores everything it changed; paused apps are resumed even if the helper itself dies.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
            } header: { Text("Safety") }
            ShortcutSection()
            Section {
                Toggle("Dim the built-in display while limits are on", isOn: $model.brightnessCeilingOn).spot(.brightnessCeiling)
                if model.brightnessCeilingOn {
                    CeilingRow(title: "On the adapter", onAC: true, value: $model.brightnessCeilingAdapter)
                    CeilingRow(title: "On battery", onAC: false, value: $model.brightnessCeiling)
                }
                if model.ceilingPreview.value != nil {
                    HStack {
                        Text("Previewing for \(Int(CeilingPreview.seconds)) seconds; it goes back unless you keep it.").scaledFont(.caption)
                        Spacer()
                        Button("Keep for this power source") { model.keepPreview() }
                        Button("Revert") { model.revertPreview() }.keyboardShortcut(.cancelAction)
                    }.controlSize(.small)
                }
                if let n = model.ceilingPreviewNote { Text(n).scaledFont(.caption).foregroundStyle(Ink.muted) }
                Text("A ceiling only lowers brightness, never raises it. Change brightness yourself and PerfLimiter lets go of it; turning limits off puts back the brightness you had, unless you changed it in between. Experimental: uses the same undocumented system path as the brightness keys.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
            } header: { Text("Display") }
            ScreenLinksSection(refreshRate: RefreshRate.line)
            EverydaySettingsSection(rows: model.everydaySettings)
            ChangesSection()
            if model.removal == nil { RemovalSection() }
        }
        .formStyle(.grouped)
        .task { model.everydaySettings = await EverydaySettingsSection.read() }
        .modifier(RecoverySheetHost(state: model.stops))
    }
}

/// Why controls are switched off, in place, with the way to change that. Nothing here asks for a password.
struct HelperNotice: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let access = model.helperAccess
        if access != .ready, !(access.canWait && model.helperUpdateLater) {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label(access.title, systemImage: "lock.shield").scaledFont(.callout.weight(.semibold))
                    Text(access.reason).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                    if let n = model.helperUpdateNote { Text(n).scaledFont(.caption).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true) }
                    HStack {
                        Button("Open Helper settings") { model.settingsTab = "helper" }
                        if access.canWait { Button("Not now") { model.helperUpdateLater = true } }
                    }.controlSize(.small)
                }
            }
        }
    }
}

/// Control by control: what it was, what was asked, what is really applied, and how.
struct ChangesSection: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Section {
            Text(model.managerLine).scaledFont(.callout.weight(.medium))
            ForEach((model.helperReachable ? model.helperStatus?.fields ?? [] : []) + model.userFields, id: \.key) { f in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(f.title)
                        Text(f.capability.rawValue).scaledFont(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                        Spacer()
                        Text(ControlStage.of(f, now: Date(), answering: true)?.word ?? "Managed by macOS").scaledFont(.caption).foregroundStyle(f.state == .restorePending ? Ink.warning : Ink.muted)
                    }
                    Text("Original \(text(f.original, f))  ·  Requested \(text(f.requested, f))  ·  Applied \(text(f.applied, f))")
                        .scaledFont(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
                    Text(f.note.isEmpty ? f.method : f.note).scaledFont(.caption2).faintText()
                    if f.state == .restorePending {
                        Text(f.lastCheck.map { "Last checked \($0.formatted(date: .abbreviated, time: .standard))." } ?? "Not checked yet.")
                            .scaledFont(.caption).foregroundStyle(Ink.muted)
                        Text(RestoreHelp.manualStep(f.key)).scaledFont(.caption).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Retry") { model.retryRestore() }
                            Button("Leave it as it is") { model.giveUpRestore(f.key) }
                        }.controlSize(.small)
                    }
                    ControlRowSwitch(field: f)
                }
                .accessibilityElement(children: .combine)
            }
        } header: { Text("What PerfLimiter has changed").spot(.changes) }
    }
    private func text(_ v: ControlValue?, _ f: FieldStatus) -> String {
        guard let v else { return "—" }
        if f.key.field == "gpu.cap", let n = v.number { return String.localizedStringWithFormat("%.1f W", n / 1000) }
        if f.key.field == "power.mode", let n = v.number { return ["Automatic", "Low Power", "High Power"][min(max(Int(n), 0), 2)] }
        return v.description
    }
}

/// One power source's ceiling, with a short preview of it.
private struct CeilingRow: View {
    @EnvironmentObject var model: AppModel
    let title: String, onAC: Bool
    @Binding var value: Double
    var body: some View {
        LabeledContent("\(title): at most \(Int(value)) %") {
            HStack {
                Slider(value: $value, in: 10...100, step: 5).frame(width: 150)
                    .accessibilityLabel("Brightness ceiling \(title.lowercased())").accessibilityValue("\(Int(value)) percent")
                Button("Preview") { model.previewCeiling(value) }.controlSize(.small).disabled(!model.mayPreviewCeiling(onAC: onAC))
                    .help(model.ceilingPreviewHelp(onAC: onAC))
            }
        }
    }
}

private struct LimitsTab: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.textScale) private var textScale
    var body: some View {
        Form {
            HelperNotice()
            if !model.consentAsked.isEmpty { Section { ConsentRows() } }
            LimitsNowSection()
            Group {
            Section {
                LabeledContent("GPU 100 % equals") {
                    HStack(alignment: .firstTextBaseline) {
                        TextField("", value: Binding(get: { model.config.gpuReferenceWatts }, set: { model.setGPUReference($0) }),
                                  format: .number.precision(.fractionLength(0)))
                            .frame(width: 60 * textScale).multilineTextAlignment(.trailing)
                        Text("W").foregroundStyle(Ink.muted)
                        Button(model.calibrating ? "Measuring…" : "Calibrate") { model.calibrateGPU() }
                            .disabled(model.calibrating || !model.helperReachable)
                        if model.calibrating { Button("Cancel") { model.cancelCalibration() } }
                    }
                }
                .spot(.gpuReference)
                Text(GPUCalibration.note(model.calibrationRecord, figure: model.config.gpuReferenceWatts, system: ProcessInfo.processInfo.operatingSystemVersionString,
                                         date: { $0.formatted(date: .abbreviated, time: .omitted) }))
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
                if !model.calibrationMessage.isEmpty {
                    Text(model.calibrationMessage).scaledFont(.caption).foregroundStyle(Ink.muted)
                }
                LabeledContent("GPU 0 % floor") {
                    HStack(alignment: .firstTextBaseline) {
                        TextField("", value: Binding(get: { model.config.gpuFloorWatts }, set: { v in model.update { $0.gpuFloorWatts = v } }),
                                  format: .number.precision(.fractionLength(1)))
                            .frame(width: 60 * textScale).multilineTextAlignment(.trailing)
                        Text("W").foregroundStyle(Ink.muted)
                    }
                }
                Text("The GPU limit is a firmware power target: at 50 % with 70 W as 100 %, the GPU is held at 35 W. Calibrate runs a 6-second full GPU load to measure your Mac's real maximum.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
            } header: { Text("GPU") }

            Section {
                Picker("Low Power Mode at CPU", selection: Binding(get: { model.lowPowerThreshold ?? -1 },
                                                                    set: { model.setLowPowerThreshold($0 < 0 ? nil : $0) })) {
                    Text("Never").tag(-1)
                    ForEach([90, 80, 70, 60, 50, 40, 30, 20, 10, 0], id: \.self) { Text("≤ \($0) %").tag($0) }
                }
                .spot(.cpuRules)
                Toggle("Pause and resume heavy apps to hold the CPU budget", isOn: Binding(get: { model.config.dutyCycleEnabled }, set: { v in model.update { $0.dutyCycleEnabled = v } })).spot(.pausing)
                Picker("Background priority (efficiency cores) at CPU", selection: Binding(get: { model.config.efficiencyCoresAtOrBelow },
                                                                                           set: { v in model.update { $0.efficiencyCoresAtOrBelow = v } })) {
                    Text("Never").tag(-1)
                    ForEach([90, 70, 50, 30, 20, 10, 0], id: \.self) { Text("≤ \($0) %").tag($0) }
                }
                .disabled(!model.config.dutyCycleEnabled).spot(.background)
                LabeledContent("Never pause") {
                    TextField("App names, comma separated", text: Binding(
                        get: { model.config.excludedApps.joined(separator: ", ") },
                        set: { v in model.update { $0.excludedApps = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } } }))
                        .help("Names of apps or programs, capitals don’t matter. An app’s own helpers and the programs it starts are included.")
                }
                .spot(.neverPause)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Preview at the CPU slider’s \(model.config.effectiveCPU) %").scaledFont(.callout.weight(.medium))
                    Text(model.cpuPreview.budget).scaledFont(.system(size: 10)).foregroundStyle(Ink.muted)
                    if !model.config.wantsOverclock { CPUPreviewRows(preview: model.cpuPreview, limitsOn: model.config.enabled) }
                }
                Text("Apple Silicon has no CPU clock or power cap that third-party apps can set, so the CPU level uses these three ways.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                MoreWords(title: "How each one works", parts: [CPULevelPreview.budgetExplanation, CPULevelPreview.lowPowerExplanation, CPULevelPreview.backgroundExplanation])
            } header: { Text("CPU") }

            FanSettingsSection()
            }
            .disabled(!model.helperReachable)
        }
        .formStyle(.grouped)
    }
}

struct MonitorTab: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.livelyLook) private var lively
    var body: some View {
        let s = model.sample
        ScrollView {
            VStack(spacing: 10) {
                chipCard
                if lively { Honeycomb(cells: HoneyCell.all(model), wide: true).padding(.vertical, 4) }
                chart("CPU usage", Palette.cpu, model.cpuHistory.values, 1, String.localizedStringWithFormat("%.0f %%", s.cpuUsage * 100), inside: .cpuUse)
                chart("GPU usage", Palette.gpu, model.gpuHistory.values, 1, String.localizedStringWithFormat("%.0f %%", s.gpuUsage * 100), inside: .gpuUse)
                chart(s.cpuPowerEstimated ? "CPU power (≈ chip − GPU − Neural Engine)" : "CPU power", Palette.cpu, model.cpuPowerHistory.values, nil, power(.cpu), quality: s.quality(of: .cpu, now: Date()), estimated: s.cpuPowerEstimated, inside: .cpuPower)
                chart("GPU power", Palette.gpu, model.gpuPowerHistory.values, nil, power(.gpu), guide: s.gpuCapW, quality: s.quality(of: .gpu, now: Date()), inside: .gpuPower)
                chart("Neural Engine activity (estimate)", Palette.ane, model.aneHistory.values, 1, ReadingText.neuralEngine(s, now: Date()), estimated: true, inside: .neural).spot(.neuralEngine)
                chart("Chip temperature", Palette.temp, model.tempHistory.values, nil, Self.temperature(s.socTempC), inside: .temperature)
                if s.memTotalGB > 0 {
                    chart("Memory used" + (s.swapUsedGB > 0.05 ? String.localizedStringWithFormat(" · swap %.1f GB", s.swapUsedGB) : ""), .teal,
                          model.memHistory.values, 1, String.localizedStringWithFormat("%.1f / %.0f GB", s.memUsedGB, s.memTotalGB) + (s.dramPowerW > 0 ? " · " + s.dramPowerW.watts : ""), inside: .memory)
                    if let m = model.memory { MemoryCard(breakdown: m, swapGB: s.swapUsedGB, peakGB: model.memoryPeakGB, rates: model.pageRates,
                                                         top: MemoryBreakdown.top(model.apps.items.map { (name: $0.name, bytes: $0.footprint) })) }
                    SystemMemorySection().spot(.memoryWarning)
                }
                if s.systemPowerW > 0 {
                    chart("Whole Mac power", .yellow, model.systemPowerHistory.values, nil, power(.system), quality: s.quality(of: .system, now: Date()), inside: .macPower)
                }
                if !s.fanRPM.isEmpty {
                    Card(depth: true) {
                        HStack {
                            Text("Fans").scaledFont(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.muted)
                            Spacer()
                            Text(s.fanRPM.map { $0 < 1 ? "off" : String.localizedStringWithFormat("%.0f rpm", $0) }.joined(separator: " · "))
                                .scaledFont(.system(size: 12, weight: .semibold).monospacedDigit())
                            InsideButton(reading: .fans, value: String.localizedStringWithFormat("%.0f rpm", s.fanRPM.max() ?? 0))
                        }
                    }
                }
                if s.totalCores > 0 {
                    Card(depth: true) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Per core").scaledFont(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.muted)
                            HStack(alignment: .bottom, spacing: 3) {
                                ForEach(Array(s.perCoreUsage.enumerated()), id: \.offset) { _, u in
                                    CoreBar(use: u)
                                }
                            }
                            .frame(height: 40, alignment: .bottom)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Use of each core, percent")
                            .accessibilityValue(s.perCoreUsage.map { "\(Int(($0 * 100).rounded()))" }.joined(separator: ", "))
                            ClusterRows(load: ClusterLoad(perCore: s.perCoreUsage, performanceCores: model.chip.performanceCores,
                                                          efficiencyCores: model.chip.efficiencyCores),
                                        fast: model.chip.fastCoreLetter, slow: model.chip.slowCoreLetter, thermal: model.thermal)
                        }
                    }
                }
            }
            .padding()
        }
        .environment(\.plateSurface, .grouped)
        // The apps holding the most memory are read only while this page is open.
        .onAppear { model.apps.monitoring = true; model.readMemory() }
        .onDisappear { model.apps.monitoring = false; model.memory = nil; model.pageRates = nil }
    }
    private var chipCard: some View {
        let c = model.chip
        return Card(depth: true) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(systemName: "cpu.fill").foregroundStyle(Ink.cpu).signBubble(Palette.cpu)
                    Text(c.name).scaledFont(.system(size: 13, weight: .semibold))
                    Text(c.modelID).scaledFont(.caption).foregroundStyle(Ink.muted)
                    Spacer()
                    Text(String.localizedStringWithFormat("%.0f GB", c.memoryGB)).scaledFont(.caption).foregroundStyle(Ink.muted)
                }
                Text("\(c.performanceCores) performance + \(c.efficiencyCores) efficiency cores · \(c.gpuCores)-core GPU (\(c.gpuDriver.isEmpty ? "unknown driver" : c.gpuDriver))")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
                HStack(spacing: 6) {
                    Badge(text: c.hasGPUPowerCap ? "GPU CAP" : "GPU READ-ONLY", color: c.hasGPUPowerCap ? Palette.free : .gray)
                    Badge(text: c.hasNeuralEngine ? "NEURAL ENGINE READ-ONLY" : "NO NEURAL ENGINE", color: .gray)
                    Badge(text: c.hasSMCPower ? "WHOLE-MAC POWER" : "NO WHOLE-MAC POWER", color: c.hasSMCPower ? Palette.free : .gray)
                    if c.fanCount > 0 { Badge(text: "\(c.fanCount) FAN\(c.fanCount > 1 ? "S" : "")", color: .gray) }
                }
            }
        }
    }

    /// Zero is what a failed reading leaves behind.
    static func temperature(_ celsius: Double) -> String {
        celsius > 0 ? String.localizedStringWithFormat("%.1f °C", celsius) : ReadingQuality.unavailable.word
    }
    private func unit(of now: String) -> String { now.hasSuffix("°C") ? "°C" : now.hasSuffix("W") ? "W" : "" }
    private func power(_ r: PowerReading) -> String {
        ReadingText.watts(model.sample.watts(r), model.sample.quality(of: r, now: Date()))
    }
    private func chart(_ title: String, _ color: Color, _ v: [Double], _ max: Double?, _ now: String, guide: Double? = nil, quality: ReadingQuality? = nil, estimated: Bool = false, inside: MachineReading? = nil) -> some View {
        Card(depth: true) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).scaledFont(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.muted)
                    Spacer()
                    if let quality, quality != .unavailable { Text(quality.word).scaledFont(.system(size: 9.5)).foregroundStyle(Ink.muted) }
                    // No number-roll animation: it re-rendered the page many times a second (profiled).
                    Text(now).scaledFont(.system(size: 12, weight: .semibold).monospacedDigit())
                    if inside != nil { InsideButton.room }
                }
                Sparkline(values: v, color: color, maxValue: max ?? Swift.max((v.max() ?? 1) * 1.15, guide ?? 0, 1), guide: guide, dashed: estimated, bead: true).frame(height: 46).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(ChartSummary.text(now: now, values: v, scale: max == 1 ? 100 : 1, unit: max == 1 ? "%" : unit(of: now), estimated: estimated))
        .copyable("\(title): \(now)", inside: inside) { model.showInside($0, from: .now) }
        .overlay(alignment: .topTrailing) { if let inside { InsideButton(reading: inside, value: now).inCorner } }
    }
}

struct HelperTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            Section {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        Circle().fill(model.helperReachable ? Ink.free : (model.helperInstalled ? Ink.limited : .gray)).frame(width: 8, height: 8)
                        Text(model.helperReachable ? "Running (v\(model.helperStatus?.version ?? "?"))\(model.helperOutdated ? ", update available" : "")" : model.helperAccess == .unreadable ? "Running, but it doesn’t fit this app" : model.helperInstalled ? "Installed, not responding" : "Not installed").foregroundStyle(Ink.muted)
                    }
                }
                LabeledContent("Location") { Text(PL.helperPath).scaledFont(.caption).foregroundStyle(Ink.muted).textSelection(.enabled) }
                HStack {
                    Button(model.helperInstalled ? (model.helperOutdated ? "Update Helper…" : "Reinstall Helper…") : "Install Helper…") { model.installHelper() }
                    Button("Uninstall Helper…", role: .destructive) { model.uninstallHelper() }.disabled(!model.helperInstalled)
                    Button("Uninstall PerfLimiter…") { model.removalNote = nil; model.removal = RemovalChoices(uninstall: true); model.settingsTab = "general" }
                    if model.installing { ProgressView().controlSize(.small) }
                }
                .disabled(model.installing)
                if let n = model.helperUpdateNote { Text(n).scaledFont(.caption).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true) }
                if !model.installMessage.isEmpty { Text(model.installMessage).scaledFont(.caption).foregroundStyle(Ink.muted) }
            } header: { Text("Privileged helper").spot(.helperInstall) } footer: {
                Text("The helper is a LaunchDaemon. It keeps your CPU and GPU limits through sleep. After a restart they come back only if you chose that under General; a fixed fan speed never does. Paused apps are resumed if it stops for any reason, and everything is given back when it is uninstalled.").foregroundStyle(Ink.muted)
            }
            Section {
                Button(model.loadingPM ? "Sampling…" : "Take a powermetrics sample") {
                    model.loadingPM = true
                    model.helper.powermetrics { out in
                        model.pm = out.split(separator: "\n").filter {
                            $0.contains("Power") || $0.contains("frequency") || $0.contains("active residency")
                        }.joined(separator: "\n")
                        model.loadingPM = false
                    }
                }
                .disabled(!model.helperReachable || model.loadingPM)
                if !model.pm.isEmpty { Text(model.pm).scaledFont(.system(size: 10, design: .monospaced)).textSelection(.enabled) }
            } header: { Text("Diagnostics").spot(.diagnostics) }
        }
        .formStyle(.grouped)
    }
}

private struct AboutTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("What is real, what is approximate").pageHeading(.title3.weight(.semibold))
                TextField("Search the controls", text: $model.controlSearch).textFieldStyle(.roundedBorder)
                let found = ControlCatalog.search(model.controlSearch)
                let known: Bool = !model.helperInstalled || model.helperStatus?.fields != nil && model.helperStatus?.recordUnreadable != true
                if found.isEmpty { Text("No control matches.").foregroundStyle(Ink.muted) }
                let silent = model.helperInstalled && model.stateUnknown
                let held: [FieldStatus] = (model.helperReachable ? model.helperStatus?.fields ?? [] : []) + model.userFields
                ForEach(found) { ControlEntryRow(entry: $0, fields: held, helperSilent: silent, known: known) }
                Text("“Active, checked” under General → What PerfLimiter has changed means PerfLimiter read the value back from the Mac within the last half minute. “≈” marks an estimate. “—” means this Mac does not report the value.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                Text("Tested and not possible: CPU core offlining (cpuctl, refused by the kernel), the CLPC power-target API (needs an Apple-only entitlement).")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
                Divider().padding(.vertical, 4)
                Text("PerfLimiter \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · MIT License")
                    .scaledFont(.callout.weight(.medium))
                Text("PerfLimiter is free and open source. If it makes your Mac experience better, consider supporting its development.")
                    .scaledFont(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Link("Website", destination: URL(string: "https://openiteration.github.io/PerfLimiter/")!)
                    Link("Source code", destination: URL(string: "https://github.com/OpenIteration/PerfLimiter")!)
                    Button("Buy me a beer") { model.donation.page = .home; model.settingsTab = "support" }
                }
                .controlSize(.small)
            }
            .padding(20)
        }
    }
}

/// One control of the catalog.
struct ControlEntryRow: View {
    var entry: CatalogEntry
    var fields: [FieldStatus]
    /// The helper is installed and does not answer: what it holds is not known.
    var helperSilent = false
    /// False too when it answers, but cannot read its own record.
    var known = true

    /// What is held of this control now. The display is the app's own and is always known.
    static func now(_ entry: CatalogEntry, fields: [FieldStatus], helperSilent: Bool, known: Bool = true) -> [String] {
        let ofHelper = entry.fields.contains { $0 != BuiltinBrightnessAdapter.key.field }
        if helperSilent, ofHelper { return ["Not known until the helper answers."] }
        return ControlCatalog.values(entry, fields: fields, known: known) ?? []
    }

    private var color: Color {
        switch entry.badge { case "REAL": Palette.free; case "APPROX", "EXPERIMENTAL": Palette.limited; default: .gray }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text(entry.name).scaledFont(.headline); Badge(text: entry.badge, color: color) }
            Text(entry.how).scaledFont(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            Group {
                Text("Reaches: \(entry.scope)")
                Text("Switched on by: \(entry.activation)")
                Text("Taken back by: \(entry.reset)")
                Text("Costs: \(entry.tradeoff)")
                ForEach(Self.now(entry, fields: fields, helperSilent: helperSilent, known: known), id: \.self) { Text($0).monospacedDigit() }
            }
            .scaledFont(.caption).fixedSize(horizontal: false, vertical: true)
            if let s = entry.settings, let page = s == "battery" ? SystemPage.battery : s == "displays" ? .displays : nil {
                Button("Open macOS \(s) settings") { page.open() }.controlSize(.small)
            }
        }
    }
}

/// Monitor: the load of each kind of core, and what macOS says about heat.
struct ClusterRows: View {
    var load: ClusterLoad?
    var fast: String, slow: String
    var thermal: Thermal
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let v = load?.performance { row("\(fast)-cores", "\(Int((v * 100).rounded())) %") }
            if let v = load?.efficiency { row("\(slow)-cores", "\(Int((v * 100).rounded())) %") }
            row("Thermal state (macOS)", thermal.rawValue.capitalized)
        }
    }
    private func row(_ name: String, _ value: String) -> some View {
        HStack { Text(name); Spacer(); Text(value).monospacedDigit() }
            .scaledFont(.system(size: 11)).foregroundStyle(Ink.muted).accessibilityElement(children: .combine)
    }
}
