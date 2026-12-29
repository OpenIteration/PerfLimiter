// PanelReadings.swift: the readings of the menu-bar panel as buttons. A click opens the control behind a
// reading; its menu (right click, or VoiceOver's actions) moves it or takes it out.
import SwiftUI
import PerfLimiterCore

extension AppModel {
    func open(_ r: PanelReading) {
        if expert.on {
            if settingsTab == "hardware", settingsVisible || alwaysDraw { expert.open(MachineReading(r)) } else { showInside(MachineReading(r), from: .panel) }
            return
        }
        let place = r.place(hasFan: chip.fanCount > 0)
        go(to: place.page, place.spot)
    }
    /// The small readings this Mac reports.
    var reportedReadings: Set<PanelSensor> {
        let s = sample
        var has: Set<PanelSensor> = [.temperature, .chipPower]
        if s.systemPowerW > 0 { has.insert(.macPower) }
        if s.memTotalGB > 0 { has.insert(.memory) }
        if !s.fanRPM.isEmpty { has.insert(.fans) }
        if s.batteryPercent >= 0 { has.insert(.battery) }
        return has
    }
}

/// The plate comes up behind a reading for the pointer, the keyboard and a press. The reading keeps its place and size.
private struct ReadingButtonStyle: ButtonStyle {
    let small: Bool
    func makeBody(configuration: Configuration) -> some View { Reading(configuration: configuration, small: small) }
    private struct Reading: View {
        let configuration: Configuration, small: Bool
        @StateObject private var hover = Hover()
        @Environment(\.isFocused) private var focused
        var body: some View {
            let lit = hover.on || focused || configuration.isPressed
            let shape = RoundedRectangle(cornerRadius: small ? LookSize.small : LookSize.card, style: .continuous)
            configuration.label
                .contentShape(Rectangle())
                .background { if small { shape.fill(.primary.opacity(configuration.isPressed ? 0.16 : lit ? 0.08 : 0)).padding(.horizontal, -4).padding(.vertical, -2) } }
                .overlay {
                    if !small { shape.strokeBorder(.primary.opacity(lit ? 0.22 : 0), lineWidth: 1).allowsHitTesting(false) }
                    if focused { shape.strokeBorder(Color.accentColor, lineWidth: 1.5).padding(small ? -4 : 0).allowsHitTesting(false) }
                }
                .opacity(configuration.isPressed && !small ? 0.8 : 1)
                .onHover { [hover] in hover.on = $0 }
        }
    }
    @MainActor private final class Hover: ObservableObject { @Published var on = false }
}

private struct OpensControl: ViewModifier {
    @EnvironmentObject var model: AppModel
    let reading: PanelReading
    func body(content: Content) -> some View {
        let small: Bool = { if case .small = reading { return true }; return false }()
        let opens = reading.opens(hasFan: model.chip.fanCount > 0, hasGPUCap: model.chip.hasGPUPowerCap)
        Button { model.open(reading) } label: { content }
            .buttonStyle(ReadingButtonStyle(small: small))
            .help(opens).accessibilityHint(opens)
            .contextMenu { ReadingMenu(reading: reading) }
    }
}
extension View {
    func opensControl(_ r: PanelReading) -> some View { modifier(OpensControl(reading: r)) }
}

/// The same choices as Settings → General → Menu-bar window, where the reading is.
struct ReadingMenu: View {
    @EnvironmentObject var model: AppModel
    let reading: PanelReading
    var body: some View {
        let c = model.panelChoice
        Button(InsideButton.title) { model.showInside(MachineReading(reading), from: .panel) }
        Divider()
        switch reading {
        case .meter(let m):
            Button("Move up") { model.arrangePanel { $0.moveUp(m) } }.disabled(c.pinned.first == m)
            Button("Move down") { model.arrangePanel { $0.moveDown(m) } }.disabled(c.pinned.last == m)
            Button("Unpin \(m.title)") { model.arrangePanel { $0.pin(m, false) } }
        case .small(let s):
            let has = model.reportedReadings
            Button("Move left") { model.arrangePanel { $0.move(s, by: -1, having: has) } }.disabled(!c.canMove(s, by: -1, having: has))
            Button("Move right") { model.arrangePanel { $0.move(s, by: 1, having: has) } }.disabled(!c.canMove(s, by: 1, having: has))
            Button("Hide \(s.title.lowercased())") { model.arrangePanel { $0.hide(s, true) } }
        }
        Divider()
        Button("Choose the readings…") { model.go(to: "general", .panelReadings) }
    }
}
