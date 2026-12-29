// FanViews.swift — the fan control: Auto (macOS) or Custom (a fixed speed), in the menu-bar
// panel next to the CPU and GPU limits and on the Limits page of Settings. One speed for every
// fan by default; one speed per fan under "More settings".
//
// The fans are their own control: Custom holds the speed with or without "Limit performance".
// The helper decides whether a fixed speed may start (chip temperature, thermal
// pressure) and hands the fans back by itself; these views only ask and show what was read back.
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared

func rpmText(_ v: Double) -> String { v < 1 ? "off" : "\(Int(v.rounded()).formatted()) rpm" }

/// Auto | Custom.
private struct FanModePicker: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Picker("Fan speed", selection: Binding(get: { model.fanCustom }, set: { model.setFanCustom($0) })) {
            Text("Auto").tag(false)
            Text("Custom").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .disabled(!model.helperReachable || model.fanCommonRange == nil)
        .help("Auto: macOS runs the fans. Custom: PerfLimiter holds the speed you set, with or without Limit performance.")
    }
}

/// Scrolling over a fan slider changes the speed, through the same path as dragging it.
@MainActor private final class FanScroller: ObservableObject {
    private var scroll = FanScroll(), gate = ScrollGate(), monitor: Any?
    var current = 0, range = 0.0...0.0
    var send: (Int) -> Void = { _ in }

    func pointer(inside: Bool) {
        gate.pointer(inside: inside, at: ProcessInfo.processInfo.systemUptime)
        guard inside else { stop(); return }
        guard monitor == nil else { return }
        // Watched only while the pointer is on the slider.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            let taken = MainActor.assumeIsolated { self?.take(e) == true }
            return taken ? nil : e
        }
    }
    func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }

    /// True when the event was for the slider, so the page does not move as well.
    private func take(_ e: NSEvent) -> Bool {
        let momentum = !e.momentumPhase.isEmpty
        guard gate.accepts(began: e.phase.contains(.began), phased: !e.phase.isEmpty || momentum, at: e.timestamp) else { return false }
        if momentum { return true }                              // the fingers have left: no coasting fans
        let dy = e.isDirectionInvertedFromDevice ? -e.scrollingDeltaY : e.scrollingDeltaY
        if let rpm = scroll.speed(from: current, delta: dy, precise: e.hasPreciseScrollingDeltas, range: range) { current = rpm; send(rpm) }
        return true
    }
}

/// One slider in RPM, in steps of 50, that sends the speed as it moves.
struct FanSlider: View {
    var label: String
    var value: Int
    var range: ClosedRange<Double>
    var tint: Color = .teal
    var onChange: (Int) -> Void
    @StateObject private var scroller = FanScroller()
    @Environment(\.livelyLook) private var lively
    var body: some View {
        scroller.current = value; scroller.range = range; scroller.send = onChange
        return Group { if lively { stars } else { plain } }
            .onHover { scroller.pointer(inside: $0) }
            .onDisappear { scroller.stop() }
    }
    private var stars: some View {
        StarSlider(label: label, spoken: "\(value) rpm", value: Double(value), range: range, step: nil, keyStep: 50, tint: .fan) { onChange(Int(($0 / 50).rounded() * 50)) }
    }
    private var plain: some View {
        Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, Double(value))) },
                              set: { onChange(Int(($0 / 50).rounded() * 50)) }), in: range)
            .tint(tint)
            .accessibilityLabel(label)
            .accessibilityValue("\(value) rpm")
    }
}

/// The fan row in the menu-bar panel, under the CPU and GPU sliders.
struct FanPanelRow: View {
    @Environment(\.textScale) private var textScale
    @EnvironmentObject var model: AppModel
    var body: some View {
        let live = model.sample.fanRPM
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                FanRotor(turning: model.fanTurning, side: 14, ink: FanInk.fan, read: model.sample.date).signColumn().signBubble(FanInk.fan)
                Text(model.fans.count == 1 ? "Fan" : "Fans").scaledFont(.system(size: 12, weight: .medium))
                Spacer()
                FanModePicker().controlSize(.small)
            }
            if model.fanCustom, let range = model.fanCommonRange {
                if model.fanPerFan {
                    ForEach(model.fansInDisplayOrder, id: \.index) { f in
                        HStack(spacing: 6) {
                            Text(model.fanName(f.index)).scaledFont(.system(size: 10.5)).frame(width: 58 * textScale, alignment: .leading)
                            FanSlider(label: "\(model.fanName(f.index)) fan speed", value: model.fanRequested(f.index) ?? 0, range: f.minRPM.rounded(.up)...f.maxRPM.rounded(.down)) {
                                model.setFanSpeed(f.index, $0)
                            }
                            .controlSize(.small)
                            Text("\((model.fanRequested(f.index) ?? 0).formatted())")
                                .scaledFont(.system(size: 11, weight: .semibold).monospacedDigit()).frame(width: 40 * textScale, alignment: .trailing)
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        FanSlider(label: "Fan speed", value: model.config.fanRPM ?? 0, range: range) { model.setFanRPM($0) }.controlSize(.small)
                        Text("\((model.config.fanRPM ?? 0).formatted()) rpm")
                            .scaledFont(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(FanInk.fan)
                            .frame(width: 70 * textScale, alignment: .trailing)
                    }
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(model.fanStateLine)
                    .scaledFont(.system(size: 10)).foregroundStyle(model.fanStateNeedsAttention ? Ink.warning : Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if !live.isEmpty {
                    Text("Now " + live.map(rpmText).joined(separator: " · "))
                        .scaledFont(.system(size: 10).monospacedDigit()).foregroundStyle(Ink.muted).lineLimit(1)
                }
            }
        }
        .opacity(model.helperReachable ? 1 : 0.55)
    }
}

/// The Fans section of Settings → Limits, with the per-fan controls under "More settings".
struct FanSettingsSection: View {
    @Environment(\.textScale) private var textScale
    @Environment(\.feelLook) private var look
    @EnvironmentObject var model: AppModel
    var body: some View {
        let fans = model.fans
        Section {
            if fans.isEmpty {
                Text("macOS looks after the temperature of this Mac by itself: it reports no fan that PerfLimiter could control.").foregroundStyle(Ink.muted)
            } else {
                LabeledContent("Fan speed") { FanModePicker() }
                if model.fanCustom, !model.fanPerFan, let range = model.fanCommonRange {
                    HStack {
                        FanSlider(label: "Fan speed", value: model.config.fanRPM ?? 0, range: range) { model.setFanRPM($0) }
                        Text("\((model.config.fanRPM ?? 0).formatted()) rpm").monospacedDigit().frame(width: 90 * textScale, alignment: .trailing)
                    }
                    HStack {
                        preset("Lowest (\(Int(range.lowerBound).formatted()))", Int(range.lowerBound))
                        preset("Middle", Int((range.lowerBound + range.upperBound) / 2))
                        preset("Full (\(Int(range.upperBound).formatted()))", Int(range.upperBound))
                    }.controlSize(.small)
                }
                ForEach(model.fansInDisplayOrder, id: \.index) { f in
                    LabeledContent(model.fanName(f.index)) {
                        FanReading(fan: f)
                    }
                }
                Text(model.fanStateLine).scaledFont(.caption).foregroundStyle(model.fanStateNeedsAttention ? Ink.warning : Ink.muted)
                DisclosureGroup("More settings", isExpanded: $model.fanMoreShown) { more }
                Text("Custom does not need “Limit performance”, and it stays when you switch the limits off. Choose Auto to give the fans back. While a speed is held macOS no longer adjusts it, so a low speed makes the Mac run hotter and slower under load.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                MoreWords(title: "When a speed is taken, and when it ends", parts: ["A fixed speed starts only while the chip is below \(Int(Fans.safety.engageBelowCelsius)) °C and its temperature can be read. Switching to Custom takes about 10 seconds: macOS needs that long to let go of the fans. After that the slider changes the speed within a second or two.", "PerfLimiter keeps the speed inside each fan's own range and hands the fans back to macOS at \(Int(Fans.guardCelsius)) °C, under thermal pressure, before sleep, and on Quit or a crash; after any of those the fans stay on Auto until you choose Custom again. They also go back when the temperature cannot be read. With every fan at full speed, only critical thermal pressure or a missing temperature does that, besides sleep, Quit or a crash.", "Tested on a MacBook Pro with M4 Max; on other Macs PerfLimiter checks that each fan really took the speed and gives the fans back if not."])
            }
        } header: { FanHeading().spot(.fans) }
    }

    /// Tinted and outlined while it is the chosen speed; VoiceOver hears "selected".
    private func preset(_ title: String, _ rpm: Int) -> some View {
        let chosen = abs((model.config.fanRPM ?? -1000) - rpm) <= 25          // speeds are set in steps of 50
        return Button(title) { model.setFanRPM(rpm) }
            .bubbleButton(tint: chosen ? FanInk.fan : nil, before: .automatic)
            .overlay { ChosenLine(chosen: chosen) }
            .padding(.vertical, look ? -1 : 0)                  // the new plate is 2 points higher: the rows below stay in place
            .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder private var more: some View {
        let naming = model.fanNaming
        if model.fans.count < 2 {
            Text("This Mac has one fan, so there is nothing to set separately.").scaledFont(.caption).foregroundStyle(Ink.muted)
        } else {
            Toggle("Set each fan separately", isOn: Binding(get: { model.fanPerFan }, set: { model.setFanPerFan($0) }))
                .disabled(!model.fanCustom || !model.fanPerFanAvailable)
            if !model.fanPerFanAvailable {
                Text(model.helperReachable ? "The installed helper holds one speed for all fans. Update the helper to set each fan separately."
                                           : "Needs the helper.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
            } else if !model.fanCustom {
                Text("Choose Custom above first.").scaledFont(.caption).foregroundStyle(Ink.muted)
            }
            if model.fanPerFan {
                ForEach(model.fansInDisplayOrder, id: \.index) { f in
                    LabeledContent(model.fanName(f.index)) {
                        HStack {
                            FanSlider(label: "\(model.fanName(f.index)) fan speed", value: model.fanRequested(f.index) ?? 0, range: f.minRPM.rounded(.up)...f.maxRPM.rounded(.down)) {
                                model.setFanSpeed(f.index, $0)
                            }
                            Text("\((model.fanRequested(f.index) ?? 0).formatted()) rpm").monospacedDigit().foregroundStyle(Ink.muted).frame(width: 90 * textScale, alignment: .trailing)
                        }
                    }
                }
            }
            Text("Both fans are always held together: on this kind of Mac one fan cannot be given back to macOS while the other stays fixed. Each can have its own speed. The fans are not called “CPU fan” and “GPU fan” because on Apple Silicon both cool the same chip.")
                .scaledFont(.caption).foregroundStyle(Ink.muted)
            if !naming.confirmed {
                Toggle("Swap left and right", isOn: $model.fanSidesSwapped)
                Text("This Mac does not say which fan is on which side. The names follow the usual MacBook Pro order (the first fan is the left one) and have not been checked on this Mac. If moving the “\(naming.names.first ?? "Left fan")” slider changes the fan on the other side, switch this on.")
                    .scaledFont(.caption).foregroundStyle(Ink.muted)
            }
        }
    }
}
