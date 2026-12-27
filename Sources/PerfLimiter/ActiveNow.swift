// ActiveNow.swift: what is on right now, until when, and the button that ends it, right under the panel's header.
// The switch, the sliders and the profiles stand further down, where a small screen has to scroll. Nothing is here while nothing is on.
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared

/// One thing that is on: its name and end, what is known about it, and its own way out.
struct ActiveRow: View {
    let symbol: String, title: String
    var note: String?
    var warns = false
    var end: String?                 // the button's word; none while it is already ending
    var spoken = "", help = ""
    var action: () -> Void = {}
    @Environment(\.textScale) private var textScale

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).scaledFont(.system(size: 11)).foregroundStyle(Ink.limited).frame(width: 16 * textScale).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).scaledFont(.system(size: 12, weight: .medium).monospacedDigit())
                if let note { Text(note).scaledFont(.system(size: 10.5)).foregroundStyle(warns ? Ink.warning : Ink.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            // The way out grows with the text. A system button keeps its small letters unless its label brings its own.
            if let end { Button(action: action) { Text(end).scaledFont(.system(size: 11)) }.controlSize(textScale > 1.6 ? .extraLarge : textScale > 1.2 ? .large : .small).fixedSize().accessibilityLabel(spoken).help(help) }
        }
    }
}

/// What can stand in the card, in this order.
enum ActiveThing: CaseIterable { case limits, goal, sustained, fans, gpuMemory, brightness, awake }

/// Keeps the card still while the panel is open. The switches that turn these things on and off stand below it: a card that came
/// or went at that moment would move the switch away from under the pointer. So the rows are settled when the panel opens. What is
/// switched on after that stands here the next time, and what ends keeps its place until then.
@MainActor final class ActiveNowPlace: ObservableObject {
    private var settled: Set<ActiveThing>?
    private(set) var height: CGFloat = 0
    /// `known` is false until the helper's first answer: what is on is not known before it.
    func rows(on: Set<ActiveThing>, known: Bool) -> Set<ActiveThing> {
        if let settled { return settled }
        if known { settled = on }
        return on
    }
    func drawn(_ h: CGFloat) { height = max(height, h) }
    func closed() { settled = nil; height = 0 }
}

struct ActiveNowCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var goals: GoalsModel
    @ObservedObject var boost: ExtraBrightness
    /// Without one the card shows what is on at once.
    var place: ActiveNowPlace?

    private var levels: String { PanelWords.levels(cpu: model.config.effectiveCPU, gpu: gpuLevel) }
    private var gpuLevel: Int? { model.chip.hasGPUPowerCap ? model.config.effectiveGPU : nil }
    private var known: Bool { model.helperReachable && model.helperStatus != nil }
    /// Only what ends with the limits. Fans and GPU memory have rows and buttons of their own.
    private var inForce: String { PanelWords.inForce(known ? model.heldByLimits : nil, sending: model.applying) }
    private var limitsTitle: String {
        model.optimizeOn ? PanelWords.optimize(level: model.optimizeDecision?.band.rawValue, pause: model.optimizePause, cpu: model.config.effectiveCPU, gpu: gpuLevel) : levels
    }

    private func isOn(_ t: ActiveThing) -> Bool {
        switch t {
        case .limits: return model.config.enabled && !(goals.run != nil && goals.setsLevels)     // limits that a goal set belong to its row: its Stop gives them back
        case .goal: return goals.run != nil
        case .sustained: return model.overclockOn
        case .fans: return model.ownFans
        case .gpuMemory: return model.ownGPUMemory
        case .brightness: return boost.on
        case .awake: return model.keepAwakeEnds != nil
        }
    }
    private var rows: [ActiveThing] {
        let on = Set(ActiveThing.allCases.filter(isOn))
        var shown = place?.rows(on: on, known: model.helperStatus != nil || !model.helperInstalled) ?? on
        if on.contains(.goal) { shown.insert(.goal) }                                 // never started from the panel, and the limits' row may have become its own
        if model.config.enabled, !on.contains(.limits) { shown.remove(.limits) }
        return ActiveThing.allCases.filter(shown.contains)
    }

    var body: some View {
        let rows = rows
        if !rows.isEmpty {
            WideCard {
                VStack(alignment: .leading, spacing: 8) { ForEach(rows, id: \.self) { t in if isOn(t) { row(t) } else { ended(t) } } }
            }
            .background(GeometryReader { g in Color.clear.onAppear { place?.drawn(g.size.height) }.onChange(of: g.size.height) { _, h in place?.drawn(h) } })
            .frame(minHeight: place?.height ?? 0, alignment: .top)
            .accessibilityElement(children: .contain).accessibilityLabel("On now")
        }
    }

    /// What Stop of the goal puts back, when limits were on before it.
    private var goesBackTo: String {
        guard goals.beneath?.on == true else { return "" }
        guard let p = model.profiles.current else { return " Stop goes back to your own limits." }
        return " Stop goes back to the profile “\(p.name)”."
    }
    /// Switched off, but no answer has confirmed it. Without a helper nothing is left that could still be on.
    private var offUnconfirmed: Bool { model.helperInstalled && (!known || model.stops.owed != nil) }

    @ViewBuilder private func row(_ t: ActiveThing) -> some View {
        switch t {
        case .limits:
            ActiveRow(symbol: "gauge.with.dots.needle.33percent", title: limitsTitle, note: inForce, warns: !known, end: "Turn off",
                      spoken: model.optimizeOn ? "Turn Optimize and its limits off" : "Turn limits off", help: "The same as the switch below. What goes back is listed there.", action: { model.switchLimits(false) })
        case .goal:
            GoalPanelRow(goals: goals, levels: goals.setsLevels && goals.ending == nil ? levels + ". " + inForce + goesBackTo : nil)
        case .sustained:
            ActiveRow(symbol: "flame.fill", title: "Sustained performance", note: model.overclockStateLine, end: "Turn off", spoken: "Turn Sustained performance off", action: model.stopOverclock)
        case .fans:
            ActiveRow(symbol: "fanblades.fill", title: "Custom fans: " + model.fanSpeedWords, note: model.fanStateLine, warns: model.fanStateNeedsAttention,
                      end: model.helperReachable ? "Auto" : nil, spoken: "Set the fans to Auto", help: "macOS runs the fans again.", action: { model.setFanCustom(false) })
        case .gpuMemory:
            ActiveRow(symbol: "memorychip", title: "Custom GPU memory: \((model.config.gpuMemoryMB ?? 0) / 1024) GB", note: model.helperReachable ? model.gpuMemoryLine.text : "The helper does not answer, so it is not known whether this is set.",
                      warns: !model.helperReachable || model.gpuMemoryLine.warn, end: model.helperReachable ? "Auto" : nil, spoken: "Set GPU memory to Auto", help: "macOS decides again how much memory the GPU may use.", action: { model.setGPUMemoryCustom(false) })
        case .brightness:
            ActiveRow(symbol: "sun.max.fill", title: "Extra brightness", end: "Turn off", spoken: "Turn Extra brightness off", action: { boost.switched(false) })
        case .awake:
            ActiveRow(symbol: "cup.and.saucer.fill", title: "Awake until \((model.keepAwakeEnds ?? Date()).formatted(date: .omitted, time: .shortened))", end: "End", spoken: "End Keep awake",
                      help: "The Mac may sleep again when it is idle.", action: { model.endKeepAwake(.cancelled) })
        }
    }
    /// It was on when the panel opened and is not any more. The row stays, without a button, so that nothing below moves.
    private func ended(_ t: ActiveThing) -> some View {
        switch t {
        case .limits:
            if offUnconfirmed { return ActiveRow(symbol: "questionmark.circle", title: "Limits: not known", note: OffWords.answer(stillOn: nil), warns: true) }
            return ActiveRow(symbol: "checkmark", title: "Limits are switched off")
        case .goal: return ActiveRow(symbol: "checkmark", title: "The goal has ended")
        case .sustained:
            if offUnconfirmed { return ActiveRow(symbol: "questionmark.circle", title: "Sustained performance: not known", note: "The helper did not answer, so it may still be on.", warns: true) }
            return ActiveRow(symbol: "checkmark", title: "Sustained performance is switched off")
        case .fans:
            // Sustained performance has put its own speed in place of the person's.
            if model.overclockOn, model.fanCustom { return ActiveRow(symbol: "fanblades.fill", title: "Fans: set by Sustained performance", note: model.fanStateLine, warns: model.fanStateNeedsAttention) }
            return ActiveRow(symbol: "checkmark", title: "Fans: Auto", note: model.fanStateLine)
        case .gpuMemory: return ActiveRow(symbol: "checkmark", title: "GPU memory: Auto", note: model.gpuMemoryLine.text)
        case .brightness: return ActiveRow(symbol: "checkmark", title: "Extra brightness is switched off")
        case .awake: return ActiveRow(symbol: "checkmark", title: "Keep awake has ended")
        }
    }
}

extension AppModel {
    /// Something could not be given back, or the record of it cannot be read. Neither "Auto" nor "Limited" says that.
    var restoreWaits: Bool { helperStatus.map { !$0.restorePending.isEmpty || $0.recordUnreadable == true } == true || userFields.contains { $0.state == .restorePending } }
    /// What the helper and the app hold and "Turn off" gives back, by the same rules as the preview at the switch.
    var heldByLimits: [String] {
        let back = Set(stopPreview(.limits).givesBack.map(\.id))
        var stays: Set<String> = []
        if !back.contains("fans") { stays.insert("fan.speed") }
        if !back.contains("gpu.memory") { stays.insert("gpu.memory") }
        return (helperStatus?.holds(without: stays) ?? []) + userFields.filter { $0.state == .applied }.map(\.title)
    }
    /// The person's own fixed speed is asked for now. A speed that Sustained performance set ends with it and is not one.
    var ownFans: Bool {
        guard fanCustom, config.enabled || overclockOn || fansAloneAvailable else { return false }
        return !overclockOn || config.fanRPM == fansBeforeOverclock.one && config.fanRPMs == fansBeforeOverclock.each
    }
    var ownGPUMemory: Bool { gpuMemoryCustom && (!overclockOn || config.gpuMemoryMB == gpuMemoryBeforeOverclock) }
    /// "3,000 rpm", or one speed for each fan in the order of the sliders.
    var fanSpeedWords: String {
        let each = fansInDisplayOrder.compactMap { fanRequested($0.index) }, all = Set(each).count > 1 ? each : [config.fanRPM ?? each.first ?? 0]
        return all.map { $0.formatted() }.joined(separator: " and ") + " rpm"
    }
    /// The header's line. What is held is listed in the card right below, so it is not listed twice.
    var headerLine: String {
        guard helperReachable, helperStatus != nil, !restoreWaits else { return managerLine }
        if optimizeOn { return optimizePause == nil ? "Optimize is on" : "Optimize is paused" }
        if overclockOn { return "Sustained performance is on" }
        if config.enabled { return limitingNow ? "Limits are on" : managerLine }
        return ownFans || ownGPUMemory ? "CPU and GPU are managed by macOS" : managerLine
    }
}
