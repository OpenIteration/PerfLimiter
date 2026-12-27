// HistoryViews.swift — the History page: one metric over a chosen time range, what changed in
// that time, and what is stored.
import SwiftUI
import PerfLimiterShared
import PerfLimiterCore

private func number(_ v: Double, _ unit: String) -> String {
    (abs(v) < 10 ? String.localizedStringWithFormat("%.1f", v) : String.localizedStringWithFormat("%.0f", v)) + " " + unit
}

struct HistoryTab: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.textScale) private var textScale

    var body: some View {
        let v = model.history.view(model.historyMetric, model.historyRange, now: Date())
        let scale = self.scale(v)
        Form {
            Section {
                Picker("Show", selection: $model.historyMetric) {
                    ForEach(HistoryMetric.allCases.filter { !$0.isLevel }, id: \.self) { Text("\($0.title) (\($0.unit))").tag($0) }
                }
                Picker("Time range", selection: $model.historyRange) {
                    ForEach(HistoryRange.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 6) {
                        VStack(alignment: .trailing) {
                            Text(number(scale.hi, v.metric.unit)); Spacer(); Text(scale.lo == 0 ? "0" : number(scale.lo, v.metric.unit))
                        }
                        .scaledFont(.caption2.monospacedDigit()).foregroundStyle(Ink.muted).frame(width: 52 * textScale, alignment: .trailing)
                        .accessibilityHidden(true)
                        HistoryChart(view: v, lo: scale.lo, hi: scale.hi, color: color(v.metric), hover: $model.historyHover,
                                     spoken: hoverLine(v) ?? summary(v))
                    }
                    .frame(height: 130)
                    HStack {
                        Text(time(v.points.first?.start ?? Date(), v.range)); Spacer(); Text("now")
                    }
                    .scaledFont(.caption2).foregroundStyle(Ink.muted).padding(.leading, 52 * textScale + 6)
                    .accessibilityHidden(true)
                }

                Text(hoverLine(v) ?? summary(v)).scaledFont(.callout.monospacedDigit()).copyable(hoverLine(v) ?? summary(v))
                Text("Point at the chart, or click it and use the left and right arrow keys, to read one point.")
                    .scaledFont(.caption2).foregroundStyle(Ink.muted)
                if v.estimated { Text("Dashed: estimated CPU power, not measured.").scaledFont(.caption).foregroundStyle(Ink.muted) }
                HStack {
                    Button(model.frozenHistory == nil ? "Freeze to compare" : "Freeze again") { model.frozenHistory = v }
                        .disabled(v.mean == nil)
                    if model.frozenHistory != nil { Button("Stop comparing") { model.frozenHistory = nil } }
                }
                .controlSize(.small)
                if let frozen = model.frozenHistory {
                    FrozenComparison(now: v, frozen: frozen, lo: scale.lo, hi: scale.hi, color: color(frozen.metric))
                }
                // What the figures rest on, together: separate rows made each line look like a setting.
                VStack(alignment: .leading, spacing: 4) {
                    if let wh = v.wattHours {
                        Text("Energy over the observed time: \(wh < 10 ? String.localizedStringWithFormat("%.2f", wh) : String.localizedStringWithFormat("%.0f", wh)) Wh. Watts are a rate; watt-hours are what was used.")
                    }
                    Text(v.coverageText)
                    Text(model.history.previousPeriodText(v.metric, v.range, now: Date()))
                }
                .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                if v.metric == .gpuPower { GPUAskedAndSeen(seen: v, held: model.history.view(.gpuCap, v.range, now: Date()), asked: model.history.view(.gpuAsked, v.range, now: Date())) }
                if v.range == .month && model.historyRetentionDays < 30 {
                    Text("Only \(model.historyRetentionDays == 1 ? "1 day is" : "\(model.historyRetentionDays) days are") kept. Choose 30 days under Storage to fill this range.")
                        .scaledFont(.caption).foregroundStyle(Ink.muted)
                }
                MoreWords(title: "Why there can be gaps", parts: ["With nothing on screen PerfLimiter reads every 30 seconds, or every 5 while the menu bar shows a reading or a limit is held, instead of every second. With the helper installed, CPU power is not measured then, so its history has gaps: measuring it would cost more than all the rest."])
                ReplayLink { model.settingsTab = SettingsPage.replay.rawValue }
            } header: { Text("History") }

            if model.consentAsked.contains(.gpuPower) { Section { ConsentRows() } }

            TrialSection(trials: model.trials, unavailable: model.trialUnavailable,
                         unfit: { $0.unavailable(config: model.config, hasGPUCap: model.chip.hasGPUPowerCap, status: model.helperStatus) }) { model.beginTrial($0) }

            Section {
                HistoryEventList(events: v.events) { time($0, v.range) }
            } header: { Text("Notes") }

            Section {
                TrialButton()
                Text("Enter how long an export or a build took, or how much charge light use cost, at two settings.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            } header: { Text("Compare your own numbers") }

            Section {
                DisclosureGroup("Readings as a table") {
                    HistoryTable(view: v)
                }
            }

            Section {
                Picker("Keep history for", selection: Binding(get: { model.historyRetentionDays }, set: { model.setHistoryRetention($0) })) {
                    Text("1 day").tag(1); Text("7 days").tag(7); Text("30 days").tag(30)
                }
                .spot(.historyLength)
                Text(model.historyStorageLine + ". Kept on this Mac only. It holds measurements and PerfLimiter's own notes — no app names, window titles, addresses or identifiers.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
                HStack {
                    HStack { Button("Export CSV…") { model.exportHistory() }; Button("Export JSON…") { model.exportHistoryJSON() } }.spot(.historyExport)
                    Button("Delete history…", role: .destructive) { model.confirmPurgeHistory = true }.spot(.historyDelete)
                    if let n = model.exportNote { Text(n).scaledFont(.caption).foregroundStyle(Ink.muted) }
                }
                .controlSize(.small)
                .confirmationDialog("Delete all recorded history?", isPresented: $model.confirmPurgeHistory) {
                    Button("Delete history", role: .destructive) { model.purgeHistory() }
                } message: { Text("This removes the recorded measurements, notes and the battery-health trend from this Mac. It cannot be undone. Your settings stay.") }
            } header: { Text("Storage") }
        }
        .formStyle(.grouped)
        .id(model.historyRevision)
    }

    private func scale(_ v: HistoryView) -> (lo: Double, hi: Double) {
        switch v.metric {
        case .cpuUsage, .gpuUsage, .batteryCharge, .gpuAsked, .cpuAsked: return (0, 100)
        case .fanSpeed, .appBudgets, .memoryPressure: return (0, ReplayScale.top(v.peak ?? 1))
        case .memoryUsed: return (0, max(model.sample.memTotalGB, v.peak ?? 1))
        case .temperature: return (floor((v.min ?? 30) - 3), ceil((v.peak ?? 60) + 3))
        case .systemPower, .cpuPower, .gpuPower, .gpuCap:
            let p = max(v.peak ?? 1, 1)
            let stepSize: Double = p <= 10 ? 2 : p <= 50 ? 10 : 25
            return (0, ceil(p / stepSize) * stepSize)
        }
    }
    private func color(_ m: HistoryMetric) -> Color {
        switch m {
        case .cpuPower, .cpuUsage, .cpuAsked: return Palette.cpu
        case .gpuPower, .gpuUsage, .gpuAsked, .gpuCap: return Palette.gpu
        case .temperature: return Palette.temp
        case .batteryCharge: return Palette.free
        case .memoryUsed, .memoryPressure, .fanSpeed: return Palette.ane
        case .systemPower, .appBudgets: return Palette.limited
        }
    }
    private func time(_ d: Date, _ r: HistoryRange) -> String {
        switch r {
        case .minute, .quarter: return d.formatted(date: .omitted, time: .standard)
        case .hour, .day: return d.formatted(date: .omitted, time: .shortened)
        case .week: return d.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        case .month: return d.formatted(.dateTime.month(.abbreviated).day().hour())
        }
    }
    private func summary(_ v: HistoryView) -> String {
        guard let lo = v.min, let mean = v.mean, let peak = v.peak else { return "No readings in this time." }
        return "Min \(number(lo, v.metric.unit)) · Mean \(number(mean, v.metric.unit)) · Peak \(number(peak, v.metric.unit))"
    }
    private func hoverLine(_ v: HistoryView) -> String? {
        guard let h = model.historyHover, h >= 0, h < v.points.count else { return nil }
        let p = v.points[h]
        guard let s = p.stat else { return "\(time(p.start, v.range)) — no reading (gap)" }
        if s.n == 1 { return "\(time(p.start, v.range)) — \(number(s.mean, v.metric.unit))" }
        return "\(time(p.start, v.range)) — min \(number(s.min, v.metric.unit)) · mean \(number(s.mean, v.metric.unit)) · peak \(number(s.max, v.metric.unit))"
    }
}

/// Mean as a line, minimum-to-maximum as a band. Where nothing was observed, nothing is drawn.
struct HistoryChart: View {
    let view: HistoryView
    let lo: Double, hi: Double
    let color: Color
    @Binding var hover: Int?
    /// What VoiceOver reads as the chart's value.
    var spoken = ""

    /// The point the arrow keys go to. From nowhere, left starts at the newest and right at the oldest.
    static func step(_ from: Int?, by: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let from else { return by < 0 ? count - 1 : 0 }
        return min(count - 1, max(0, from + by))
    }

    var body: some View {
        chart
            .focusable()
            .onMoveCommand { direction in
                if direction == .left { hover = Self.step(hover, by: -1, count: view.points.count) }
                if direction == .right { hover = Self.step(hover, by: 1, count: view.points.count) }
            }
            .onExitCommand { hover = nil }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Chart of \(view.metric.title) over the last \(view.range.rawValue)")
            .accessibilityValue(spoken)
            .accessibilityAdjustableAction { direction in
                hover = Self.step(hover, by: direction == .decrement ? -1 : 1, count: view.points.count)
            }
    }

    private var chart: some View {
        GeometryReader { geo in
            let n = view.points.count
            let d = drawing(geo.size)
            ZStack {
                d.grid.stroke(.secondary.opacity(0.2), lineWidth: 0.5)
                d.events.stroke(Palette.limited.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                d.ticks.stroke(color.opacity(0.5), lineWidth: max(geo.size.width / CGFloat(max(n, 1)), 1.5))
                d.dots.fill(color)
                d.band.fill(color.opacity(0.22))
                d.band.stroke(color.opacity(0.35), lineWidth: 0.5)
                d.line.stroke(color, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: view.estimated ? [4, 3] : []))
                if let h = hover, h >= 0, h < n {
                    let hx = (CGFloat(h) + 0.5) * geo.size.width / CGFloat(max(n, 1))
                    Path { $0.move(to: CGPoint(x: hx, y: 0)); $0.addLine(to: CGPoint(x: hx, y: geo.size.height)) }
                        .stroke(.primary.opacity(0.6), lineWidth: 1)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hover = min(n - 1, max(0, Int(p.x / max(geo.size.width, 1) * CGFloat(n))))
                case .ended: hover = nil
                }
            }
        }
    }

    // Plain shapes, not a Canvas: one Canvas anywhere in the app costs about 260 MB of graphics
    // memory for as long as it is on screen (measured on an M4 Max, macOS 27.3).
    private struct Drawing { var grid = Path(), events = Path(), ticks = Path(), dots = Path(), band = Path(), line = Path() }

    private func drawing(_ size: CGSize) -> Drawing {
        var d = Drawing()
        let n = view.points.count
        let w = size.width / CGFloat(max(n, 1))
        func y(_ v: Double) -> CGFloat { size.height * (1 - CGFloat((min(max(v, lo), hi) - lo) / max(hi - lo, 0.0001))) }
        func x(_ k: Int) -> CGFloat { (CGFloat(k) + 0.5) * w }
        for f in [0.0, 0.5, 1.0] { d.grid.move(to: CGPoint(x: 0, y: size.height * f)); d.grid.addLine(to: CGPoint(x: size.width, y: size.height * f)) }
        if let first = view.points.first?.start {
            for e in view.events {
                let ex = CGFloat(e.time.timeIntervalSince(first) / view.range.seconds) * size.width
                d.events.move(to: CGPoint(x: ex, y: 0)); d.events.addLine(to: CGPoint(x: ex, y: size.height))
            }
        }
        var i = 0
        while i < n {
            guard view.points[i].stat != nil else { i += 1; continue }
            var j = i
            while j + 1 < n, view.points[j + 1].stat != nil { j += 1 }
            if i == j {
                let s = view.points[i].stat!
                d.ticks.move(to: CGPoint(x: x(i), y: y(s.max))); d.ticks.addLine(to: CGPoint(x: x(i), y: y(s.min)))
                d.dots.addEllipse(in: CGRect(x: x(i) - 1.5, y: y(s.mean) - 1.5, width: 3, height: 3))
            } else {
                for k in i...j {
                    let s = view.points[k].stat!
                    if k == i { d.band.move(to: CGPoint(x: x(k), y: y(s.max))); d.line.move(to: CGPoint(x: x(k), y: y(s.mean))) }
                    else { d.band.addLine(to: CGPoint(x: x(k), y: y(s.max))); d.line.addLine(to: CGPoint(x: x(k), y: y(s.mean))) }
                }
                for k in stride(from: j, through: i, by: -1) { d.band.addLine(to: CGPoint(x: x(k), y: y(view.points[k].stat!.min))) }
                d.band.closeSubpath()
            }
            i = j + 1
        }
        return d
    }
}

/// The charge-reminder controls on the Battery page.
struct ChargeReminderSection: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let cfg = model.reminderConfig
        Section {
            Toggle("Remind me when the battery reaches \(Int(model.chargeReminderTarget)) %",
                   isOn: Binding(get: { model.chargeReminderOn }, set: { model.setChargeReminder($0) }))
            Stepper("Reminder level: \(Int(model.chargeReminderTarget)) %", value: $model.chargeReminderTarget, in: 50...95, step: 5)
            if model.chargeReminderOn {
                VStack(alignment: .leading, spacing: 2) {
                    Text(cfg.label).scaledFont(.callout.weight(.medium))
                    Text(model.reminderStatusLine).scaledFont(.caption).foregroundStyle(Ink.muted)
                    Text(notificationLine).scaledFont(.caption).foregroundStyle(model.notificationStatus == "allowed" ? Ink.muted : Ink.warning)
                }
            }
            if let t = model.reminderText { ReminderBanner(text: t) }
            Text("This is a reminder, not a charge limit: PerfLimiter does not stop charging and never drains the battery. You are reminded once, and again only after the charge has dropped to \(Int(cfg.rearmAt)) % or lower. While the Mac sleeps or the lid is closed no reminder is sent — PerfLimiter does not keep the Mac awake for it — so you get it at the next wake if the level was passed. To have macOS itself hold the charge, use Apple's Charge Limit (80–100 %) in System Settings → Battery → Charging, if your macOS offers it.")
                .scaledFont(.caption).foregroundStyle(Ink.muted)
        } header: { Text("Charge reminder").spot(.chargeReminder) }
    }
    private var notificationLine: String {
        switch model.notificationStatus {
        case "allowed": return "macOS notifications are allowed for PerfLimiter."
        case "off": return "Notifications are off for PerfLimiter, so the reminder shows only in the panel. Turn them on in System Settings → Notifications → PerfLimiter."
        case "unavailable": return "Notifications are not available in this build; the reminder shows in the panel."
        default: return "macOS has not been asked for notification permission yet; until you allow it the reminder shows only in the panel."
        }
    }
}

struct ReminderBanner: View {
    @EnvironmentObject var model: AppModel
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(text, systemImage: "bell.badge").scaledFont(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Snooze 30 min") { model.snoozeReminder() }
                Button("Dismiss") { model.dismissReminder() }
            }
            .controlSize(.small)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.free.opacity(0.15)))
    }
}

/// Every point that has a reading, newest first.
struct HistoryTable: View {
    let view: HistoryView

    static func rows(_ view: HistoryView) -> [HistoryPoint] { view.points.filter { $0.stat != nil }.reversed() }
    static func line(_ p: HistoryPoint, _ view: HistoryView) -> String {
        guard let s = p.stat else { return "" }
        let unit = view.metric.unit
        return "min \(number(s.min, unit)) · mean \(number(s.mean, unit)) · peak \(number(s.max, unit))"
    }
    /// The whole table as tab-separated text, for the clipboard.
    static func text(_ view: HistoryView) -> String {
        (["time\tmin \(view.metric.unit)\tmean \(view.metric.unit)\tpeak \(view.metric.unit)"] + rows(view).map { p in
            String(format: "%@\t%.2f\t%.2f\t%.2f", p.start.formatted(date: .abbreviated, time: .standard), p.stat!.min, p.stat!.mean, p.stat!.max)
        }).joined(separator: "\n")
    }

    var body: some View {
        let rows = Self.rows(view)
        if rows.isEmpty { Text("No readings.").scaledFont(.caption).foregroundStyle(Ink.muted) } else {
            Button("Copy the table (\(rows.count) rows)") { Clipboard.write(Self.text(view)) }.controlSize(.small)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(rows, id: \.start) { p in
                        let when = view.range == .week ? p.start.formatted(.dateTime.weekday(.abbreviated).hour().minute())
                            : view.range == .month ? p.start.formatted(.dateTime.month(.abbreviated).day().hour())
                            : p.start.formatted(date: .omitted, time: view.range == .hour || view.range == .day ? .shortened : .standard)
                        HStack { Text(when); Spacer(); Text(Self.line(p, view)) }
                            .scaledFont(.caption.monospacedDigit())
                            .copyable(when + ": " + Self.line(p, view))
                            .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(height: 200)
        }
    }
}

/// The frozen chart under the live one, on the same scale, with the differences in words.
struct FrozenComparison: View {
    let now: HistoryView, frozen: HistoryView
    let lo: Double, hi: Double
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Frozen: \(frozen.metric.title), \(frozen.range.rawValue) ending \((frozen.points.last?.start ?? Date()).formatted(date: .omitted, time: .standard))")
                .scaledFont(.caption).foregroundStyle(Ink.muted)
            if frozen.metric == now.metric {
                HistoryChart(view: frozen, lo: lo, hi: hi, color: color.opacity(0.7), hover: .constant(nil), spoken: "Frozen chart")
                    .frame(height: 70).padding(.leading, 58)
            }
            ForEach(now.comparison(with: frozen), id: \.self) { Text($0).scaledFont(.caption.monospacedDigit()).copyable($0) }
            if frozen.range != now.range { Text("The two cover different lengths of time.").scaledFont(.caption).foregroundStyle(Ink.muted) }
        }
    }
}
