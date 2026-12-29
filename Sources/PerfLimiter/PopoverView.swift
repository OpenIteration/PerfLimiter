// PopoverView.swift — the menu-bar window.
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared

struct PopoverView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openSettings) private var openSettings
    @StateObject private var onNow = ActiveNowPlace()
    @ObservedObject private var feel = FeelState.shared
    @Environment(\.colorSchemeContrast) private var contrast
    /// This view sets the look for what is inside it, so for its own choice it asks the same gate.
    private var lively: Bool {
        FeelGate.lively(look: FeelGate.look(wanted: feel.wanted, strongContrast: contrast == .increased || SystemLook.forcedContrast), chosen: feel.lively)
    }

    var body: some View {
        Group {
            if model.panelVisible || model.alwaysDraw {
                if model.panelHeight + bar > room && !model.alwaysDraw {
                    // A small screen: the middle scrolls, Settings and Quit & restore stay in reach.
                    VStack(spacing: 0) { ScrollView(.vertical) { measured }; Divider(); bottom.padding(.horizontal, 14).padding(.vertical, 10) }.frame(width: width, height: room)
                } else { VStack(spacing: 0) { measured; Divider().padding(.horizontal, 14); bottom.padding(.horizontal, 14).padding(.vertical, 12) } }
            } else {
                Color.clear.frame(width: width, height: min(model.panelHeight + bar, room))
            }
        }
        .background(GeometryReader { g in Color.clear.onAppear { model.panelDrawn = g.size }.onChange(of: g.size) { _, s in model.panelDrawn = s } })
        .background(PanelFit { r in if abs(model.panelRoom - r) > 0.5 { model.panelRoom = r } })
        .background(WindowVisibilityReader { v in if model.panelVisible != v { model.panelVisible = v } })
        .onChange(of: model.panelVisible) { _, open in if !open { onNow.closed() } }
        .background(RestoreShortcut())
        .background(PaletteShortcut())
        .appAccessibility(model.textSize, shown: model.panelVisible || model.alwaysDraw)
    }

    private var room: CGFloat { model.panelRoom }
    // This view sets the text scale for what is inside it, so its own sizes come from the model.
    private var width: CGFloat { 360 * model.textSize.scale }
    private var bar: CGFloat { 42 * model.textSize.scale }

    /// The height isn't published, because it changes with every step of an animation. Only when the
    /// panel must start or stop scrolling is it drawn again at once, not with the next reading.
    private func measured(_ h: CGFloat) {
        let scrolled = model.panelHeight + bar > room
        model.panelHeight = h
        if (h + bar > room) != scrolled { DispatchQueue.main.async { model.objectWillChange.send() } }
    }

    private var measured: some View {
        content.background(GeometryReader { g in
            Color.clear
                .onAppear { measured(g.size.height) }
                .onChange(of: g.size.height) { _, h in measured(h) }
        })
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            PendingRestoreSlot()                       // above everything else, never only in Settings
            // Status and power source.
            VStack(alignment: .leading, spacing: 4) {
                header
                Text(PanelWords.powerSource(onAC: model.sample.onAC, batteryFraction: model.sample.batteryPercent))
                    .scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted)
            }
            ActiveNowCard(goals: model.goals, boost: model.extraBrightness, place: onNow)          // what is on, until when, and how to end it: never below the fold
            OnboardingCard()
            if let n = model.shownRestoreNote {
                Label(n, systemImage: "arrow.uturn.backward").scaledFont(.system(size: 11)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
            // The first questions explain the helper and offer it themselves: one card at a time.
            if !model.helperInstalled && (model.onboarding == nil || model.onboarding == .optimize) || model.helperOutdated && !(model.helperUpdateLater && model.helperAccess.canWait) {
                installCard.arrives(from: .top, before: .move(edge: .top).combined(with: .opacity))
            }
            if let t = model.reminderText { ReminderBanner(text: t) }
            if model.checking { Label("Checking this Mac… (Settings → Check)", systemImage: "checkmark.seal").scaledFont(.system(size: 11)).foregroundStyle(Ink.muted) }
            // Readouts. A warning below takes the graphs' place, so the panel still fits a small screen.
            if lively && !model.overclockAsking && !model.extraBrightness.asking {
                Honeycomb(cells: HoneyCell.all(model))
                belowGraphs
            } else {
                if !model.overclockAsking && !model.extraBrightness.asking { graphs }
                smallReadings
            }
            Divider()
            // The apps, each budget with its time left and Release now.
            AppsSection(apps: model.apps)
            Divider()
            Group {
                controls
                boosts
            }
            .disabled(model.checking)
            details
            ExpertRow(expert: model.expert)
            if UserDefaults.standard.bool(forKey: "assistant.on") { AssistantRow(desk: model.assistant) }
        }
        .padding(14)
        .frame(width: width)
        .animation(.spring(duration: 0.2, bounce: 0.1), value: model.config)
        .animation(.spring(duration: 0.2, bounce: 0.1), value: model.helperInstalled)
        .animation(.spring(duration: 0.2, bounce: 0.1), value: model.helperOutdated)
        .animation(.easeInOut(duration: 0.2), value: model.showDetails)
        .animation(.easeInOut(duration: 0.2), value: model.overclockAsking)
        .animation(.easeInOut(duration: 0.2), value: model.activationAsking)
        .animation(.easeInOut(duration: 0.2), value: model.extraBrightness.asking)
    }

    private var bottom: some View {
            HStack {
                Button { model.settingsTab = "general"; NSApp.activate(ignoringOtherApps: true); openSettings() } label: {
                    Label { Text("Settings…") } icon: { Image(systemName: "gearshape").givesWay() }
                }
                if model.showSupportButton {
                    Button { model.donation.page = .home; model.settingsTab = "support"; NSApp.activate(ignoringOtherApps: true); openSettings() } label: {
                        Label { Text("Buy me a beer") } icon: { Image(systemName: "mug.fill").givesWay() }.labelStyle(.iconOnly)
                    }
                    .accessibilityLabel("Buy me a beer")
                    .help("PerfLimiter is free. Tips are welcome, never required. You can hide this in Settings.")
                }
                Spacer()
                Button("Restore everything") { model.restoreEverything() }
                    .help("Hands everything back to macOS and keeps PerfLimiter running (⇧⌘R).")
                Button("Quit & restore") { NSApp.terminate(nil) }
                    .help("Restores everything PerfLimiter changed, then quits.")
            }
            .quietBubble()
            .scaledFont(.system(size: 12))
    }

    /// Overclock and Extra brightness, each only where this Mac can do it.
    @ViewBuilder private var boosts: some View {
        let overclock = model.overclockAvailable || model.overclockOn, bright = ExtraBrightness.supported
        if overclock || bright {
            Card {
                VStack(alignment: .leading, spacing: 9) {
                    if overclock { OverclockRow() }
                    if overclock && bright { Divider() }
                    if bright { ExtraBrightnessRow(boost: model.extraBrightness) }
                }
            }
        }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 8) {
            MarkTile()
            AppsAwareHeader(apps: model.apps, line: model.headerLine, limiting: model.limitingNow,
                            overclock: model.overclockOn && model.helperReachable, macLimited: model.isLimiting, unknown: model.stateUnknown, pending: model.restoreWaits)
        }
    }

    private var installCard: some View {
        WideCard {
            VStack(alignment: .leading, spacing: 6) {
                Label(model.helperOutdated ? model.updateCard.title : "Install the helper to set limits",
                      systemImage: "lock.shield").scaledFont(.system(size: 12, weight: .semibold))
                Text(model.helperOutdated ? model.updateCard.reason
                     : "A small background service with administrator (root) rights sets GPU power, Low Power Mode and fan speed. macOS asks for your administrator password once. It changes nothing until you switch limits on, and gives everything back when you switch them off or quit. Readings work without it.")
                    .scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                if let n = model.helperUpdateNote { Text(n).scaledFont(.system(size: 10.5)).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Button(model.helperOutdated ? "Update Helper…" : "Install Helper…") { model.installHelper() }
                        .controlSize(.small).buttonStyle(.borderedProminent).disabled(model.installing)
                    if model.helperAccess.canWait { Button("Not now") { model.helperUpdateLater = true }.controlSize(.small).disabled(model.installing) }
                    if model.installing { ProgressView().controlSize(.small) }
                    Text(model.installMessage).scaledFont(.system(size: 10)).foregroundStyle(Ink.muted)
                }
            }
        }
    }

    // MARK: controls

    private var controls: some View {
        let ready = model.helperReachable
        let on = model.config.enabled
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: Binding(get: { on || model.activationAsking }, set: { model.switchLimits($0) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Limit performance").scaledFont(.system(size: 12.5, weight: .semibold))
                        Text(StopPreview.switchLine(model.recoveryFacts))
                            .scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)        // the switch keeps its place whatever the line says
                }
                .toggleStyle(.switch).tint(Palette.limited).disabled(!ready && !on)            // Off works without an answer, too
                StopPreviewSlot(state: model.stops)

                ProfileMenu(profiles: model.profiles)

                if model.activationAsking {
                    ActivationCard(changes: ActivationPreview.changes(config: model.config, preview: model.cpuPreview, hasGPUCap: model.chip.hasGPUPowerCap),
                                   cancel: { model.activationAsking = false }, proceed: model.acceptActivation)
                }

                Toggle(isOn: Binding(get: { model.config.linked }, set: { model.setLinked($0) })) {
                    Text("Link CPU and GPU").scaledFont(.system(size: 11.5))
                }
                .toggleStyle(.checkbox).disabled(!ready)

                if model.config.linked {
                    VStack(alignment: .leading, spacing: 5) {
                        LevelSlider(title: "All compute", symbol: "link", color: Palette.limited, ink: Ink.limited, value: model.config.cpuLevel,
                                    subtitle: model.cpuPreview.budget + " · " + gpuSubtitle, enabled: ready, onChange: model.setCPU)
                            .help(CPULevelPreview.budgetExplanation)
                        cpuPreviewRow(gpu: model.gpuPreview)
                    }
                    .arrives(from: .top, before: .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)), removal: .opacity))
                } else {
                    Group {
                        VStack(alignment: .leading, spacing: 5) {
                            LevelSlider(title: "CPU", symbol: "cpu", color: Palette.cpu, ink: Ink.cpu, value: model.config.cpuLevel,
                                        subtitle: model.cpuPreview.budget, enabled: ready, onChange: model.setCPU)
                                .help(CPULevelPreview.budgetExplanation)
                            cpuPreviewRow(gpu: nil)              // the GPU says its own under its slider
                        }
                        if model.chip.hasGPUPowerCap {
                            LevelSlider(title: "GPU", symbol: "square.stack.3d.up.fill", color: Palette.gpu, ink: Ink.gpu, value: model.config.gpuLevel,
                                        subtitle: gpuSubtitle, enabled: ready, onChange: model.setGPU)
                                .help(GPULevelPreview.explanation)
                        } else {
                            readOnlyRow("square.stack.3d.up.fill", Ink.gpu, Palette.gpu, "GPU", "No power cap on this Mac",
                                        "This Mac's GPU driver (\(model.chip.gpuDriver)) has no power-target control, so the GPU is shown read-only.")
                        }
                    }
                    .arrives(from: .top, before: .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)), removal: .opacity))
                }
                ConsentRows()
                if model.config.cpuLevel <= 20 {
                    Label(model.config.enabled ? "At this CPU level the whole Mac feels very slow. Raise it, or switch Limit performance off."
                                               : "A CPU level this low makes the whole Mac feel very slow once limits are on.",
                          systemImage: "tortoise.fill")
                        .scaledFont(.system(size: 10.5)).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true)
                }
                if model.chip.fanCount > 0, !model.fans.isEmpty {
                    Divider().opacity(0.5)
                    FanPanelRow()
                }
                if model.gpuMemoryRange != nil {
                    Divider().opacity(0.5)
                    GPUMemoryPanelRow()
                }
                if model.chip.hasNeuralEngine {
                    Divider().opacity(0.5)
                    readOnlyRow("brain", Ink.ane, Palette.ane, "Neural Engine", ReadingText.neuralEngine(model.sample, now: Date()) + " · no limit possible",
                                "macOS offers no way to limit the Neural Engine. Its activity is estimated from its power. Its graph is in Settings → Now.")
                }
            }
        }
    }

    private func readOnlyRow(_ symbol: String, _ ink: Color, _ color: Color, _ title: String, _ note: String, _ help: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(ink).signColumn().signBubble(color)
            Text(title).scaledFont(.system(size: 12, weight: .medium))
            Spacer()
            Text(note).scaledFont(.system(size: 11)).foregroundStyle(Ink.muted)
        }
        .help(help)
    }

    @ViewBuilder private func cpuPreviewRow(gpu: GPULevelPreview?) -> some View {
        let preview = model.cpuPreview
        if preview.hasEffects || gpu?.hasEffects == true { CPUPreviewRows(preview: preview, limitsOn: model.config.enabled, gpu: gpu) }
    }
    private var gpuSubtitle: String {
        GPUWords.subtitle(config: model.config, hasCap: model.chip.hasGPUPowerCap,
                          readBackW: model.helperReachable ? model.helperStatus?.gpuCapW : nil)
    }

    // MARK: graphs

    private var graphs: some View {
        let s = model.sample
        return VStack(spacing: 8) {
            ForEach(model.panelChoice.pinned, id: \.self) { m in
                switch m {
                case .cpu: cpuMeter(s).opensControl(.meter(m))
                case .gpu: gpuMeter(s).opensControl(.meter(m))
                case .ane: aneMeter(s).opensControl(.meter(m))
                case .memory: memoryMeter(s).opensControl(.meter(m))
                }
            }
            belowGraphs
        }
    }
    private var belowGraphs: some View {
        HStack {
            if let why = model.optimizeOn ? model.optimizeDecision?.why : nil {
                Text(why).scaledFont(.system(size: 10)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button { model.openSettings(tab: "monitor") } label: { HStack(spacing: 2) { Text("All Readings"); Image(systemName: "chevron.right").scaledFont(.system(size: 9, weight: .semibold)) } }
                .quietBubble().scaledFont(.system(size: 11.5)).accessibilityLabel("Show all readings")
                .help("Every reading with its graph, in Settings → Now.")
        }
    }
    private func aneMeter(_ s: TelemetrySample) -> some View {
        MetricCard(title: "Neural Engine", symbol: "brain", color: Palette.ane, ink: Ink.ane, usage: s.aneActivity, history: model.aneHistory.values,
                   power: ReadingText.watts(s.anePowerW, s.quality(of: .ane, now: Date())), footnote: "Activity is estimated from power", estimated: true)
    }
    private func memoryMeter(_ s: TelemetrySample) -> some View {
        MetricCard(title: "Memory", symbol: "memorychip", color: .teal, ink: FanInk.fan, usage: s.memTotalGB > 0 ? s.memUsedGB / s.memTotalGB : 0,
                   history: model.memHistory.values, power: String.localizedStringWithFormat("%.0f / %.0f GB", s.memUsedGB, s.memTotalGB),
                   footnote: s.swapUsedGB > 0.05 ? String.localizedStringWithFormat("swap %.1f GB", s.swapUsedGB) : "no swap in use")
    }
    private func cpuMeter(_ s: TelemetrySample) -> some View {
        MetricCard(title: "CPU", symbol: "cpu", color: Palette.cpu, ink: Ink.cpu, usage: s.cpuUsage, history: model.cpuHistory.values,
                   power: ReadingText.watts(s.cpuPowerW, s.quality(of: .cpu, now: Date())),
                   footnote: "\(model.chip.fastCoreLetter) \(s.pClusterMHz.mhz) · \(model.chip.slowCoreLetter) \(s.eClusterMHz.mhz) · \(s.totalCores) cores")
    }
    private func gpuMeter(_ s: TelemetrySample) -> some View {
        MetricCard(title: "GPU", symbol: "square.stack.3d.up.fill", color: Palette.gpu, ink: Ink.gpu, usage: s.gpuUsage,
                   history: model.gpuHistory.values,
                   power: ReadingText.watts(s.gpuPowerW, s.quality(of: .gpu, now: Date())) + (s.gpuCapW.map { " / cap \($0.watts)" } ?? ""),
                   footnote: "\(s.gpuMHz.mhz)")
    }

    /// Temperature, power, memory, fans and battery: those this Mac has, in the chosen order, three in a row.
    private var smallReadings: some View {
        let s = model.sample
        return ForEach(model.panelChoice.rows(having: model.reportedReadings), id: \.self) { row in
            // Any three can stand together now: where they are too wide, the least important words go first, then the row turns
            // into two. A figure is never cut off.
            ViewThatFits(in: .horizontal) {
                smallRow(row, s, .full); smallRow(row, s, .short); smallRow(row, s, .shortest)
                VStack(alignment: .leading, spacing: 8) { smallRow(Array(row.prefix(2)), s, .shortest); smallRow(Array(row.dropFirst(2)), s, .shortest) }
            }
        }
    }
    enum SmallWords: CGFloat { case full = 12, short = 10, shortest = 8 }
    func smallRow(_ row: [PanelSensor], _ s: TelemetrySample, _ words: SmallWords) -> some View {
        HStack(spacing: words.rawValue) {
            ForEach(row, id: \.self) { smallReading($0, s, words).opensControl(.small($0)) }
            Spacer(minLength: 0)
        }
    }
    @ViewBuilder private func smallReading(_ r: PanelSensor, _ s: TelemetrySample, _ words: SmallWords) -> some View {
        let short = words != .full, name = r.title
        switch r {
        case .temperature: stat("thermometer.medium", Ink.temp, s.socTempC > 0 ? String.localizedStringWithFormat("%.0f °C", s.socTempC) : "—", "Chip", name)
        // Power the chip is using. Not a bolt: a bolt reads as "charging".
        case .chipPower:
            stat("cpu.fill", .yellow, ReadingText.watts(s.watts(.chip), s.quality(of: .chip, now: Date())), words == .shortest ? "Chip" : "Chip use", name)
                .help("Power the chip is using right now (CPU, GPU and Neural Engine together). \(s.quality(of: .chip, now: Date()).word). This is power used, not charging.")
        // Power the whole Mac is using. Not a plug: a plug reads as "plugged in" on battery.
        case .macPower:
            stat("laptopcomputer", .secondary, s.systemPowerW.watts, words == .shortest ? "Mac" : "Mac use", name)
                .help("Power the whole Mac is using right now, \(s.onAC ? "from the power adapter" : "from the battery"). \(s.quality(of: .system, now: Date()).word). This is power used, not charging.")
        case .memory:
            HStack(spacing: 4) {
                PressureMark(level: s.memPressure)
                stat("memorychip.fill", .secondary, String.localizedStringWithFormat("%.0f/%.0f GB", s.memUsedGB, s.memTotalGB) + (short ? "" : " · " + s.dramPowerW.watts), words == .shortest ? "" : "RAM", name, more: short ? "using \(s.dramPowerW.watts)" : "")
                    .help("Memory in use. The memory itself is using \(s.dramPowerW.watts) right now.")
            }
        case .fans:
            FanNow(sample: s) { f in stat("fanblades.fill", .secondary, f.words, f.turns > 0 ? "" : "Fan", name, fan: f, read: s.date) }
        case .battery:
            stat(s.batteryCharging ? "battery.100percent.bolt" : "battery.75percent", .secondary,
                 String.localizedStringWithFormat("%.0f %%", s.batteryPercent * 100), s.batteryCharging ? "charging" : s.onAC && !short ? "plugged in" : "", name, more: s.batteryCharging ? "charging" : s.onAC ? "plugged in" : "")
                .help(s.batteryCharging ? "Battery level; charging." : s.onAC ? "Battery level; on the power adapter, not charging." : "Battery level; running on the battery.")
        }
    }
    /// `name` and `more` are for VoiceOver, which is told what the short row leaves out.
    private func stat(_ symbol: String, _ color: Color, _ value: String, _ label: String, _ name: String, more: String = "", fan: FanTurning? = nil, read: Date? = nil) -> some View {
        HStack(spacing: 4) {
            if let fan { FanRotor(turning: fan, side: 11, ink: color, read: read) } else { Image(systemName: symbol).foregroundStyle(color).scaledFont(.system(size: 10)) }
            Text(value).scaledFont(.system(size: 11, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.75)
            if !label.isEmpty { Text(label).scaledFont(.system(size: 10)).foregroundStyle(Ink.muted).lineLimit(1).fixedSize() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(fan == .unknown ? "no reading" : more.isEmpty ? value : value + ", " + more)
    }

    private var details: some View {
        DisclosureGroup(isExpanded: $model.showDetails) {
            VStack(alignment: .leading, spacing: 7) {
                if let st = model.helperStatus, model.helperReachable {
                    ForEach(st.mechanisms) { MechanismRow(m: $0) }
                    if !st.lastEvent.isEmpty {
                        Text(st.lastEvent).scaledFont(.system(size: 10)).foregroundStyle(Ink.muted).padding(.top, 2)
                    }
                    if !st.restorePending.isEmpty {
                        Button("Retry restore") { model.retryRestore() }.controlSize(.small)
                    }
                } else {
                    Text("Helper not connected.").scaledFont(.system(size: 11)).foregroundStyle(Ink.muted)
                }
            }
            .padding(.top, 6)
        } label: {
            Text("What's being applied").scaledFont(.system(size: 11.5, weight: .medium))
        }
    }
}

struct StatusPill: View {
    var limiting: Bool
    var overclock = false
    var unknown = false
    var pending = false        // something is not given back yet
    @StateObject private var swells = PillSwells()
    private var color: Color { unknown ? .gray : pending ? .orange : overclock ? .red : limiting ? Palette.limited : Palette.free }
    var word: String { unknown ? "Unknown" : pending ? "Pending" : overclock ? "Sustained" : limiting ? "Limited" : "Auto" }
    var body: some View {
        // Only a limit that starts or ends is worth a movement. A lost helper is not, and neither is the way back from it.
        let turn = swells.turn(limiting: unknown || pending || overclock ? nil : limiting)
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(word).scaledFont(.system(size: 10.5, weight: .semibold))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background { Capsule().fill(color.opacity(0.15)).rimmed(Capsule()).modifier(SwellsOnce(event: turn)) }
        .animation(.easeInOut(duration: 0.2), value: turn)
    }
}

/// Counts how often a limit started or ended while the state was known both before and after. Kept by one pill.
@MainActor final class PillSwells: ObservableObject {
    private var last: Bool?, count = 0
    /// `limiting` is nil while the pill says Unknown or Sustained. The same state again changes nothing.
    func turn(limiting: Bool?) -> Int {
        if let before = last, let limiting, before != limiting { count += 1 }
        last = limiting
        return count
    }
}
