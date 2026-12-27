// PanelChoiceViews.swift: choosing what the panel shows, and in which order.
import SwiftUI
import PerfLimiterCore

struct PanelChoiceSection: View {
    @Binding var choice: PanelChoice
    var body: some View {
        Section {
            ForEach(choice.pinned + PanelMetric.allCases.filter { !choice.pinned.contains($0) }, id: \.self) { m in
                let at = choice.pinned.firstIndex(of: m)
                HStack {
                    Toggle(m.title, isOn: Binding(get: { choice.pinned.contains(m) }, set: { choice.pin(m, $0) }))
                        .disabled(!choice.canPin(m))
                    Spacer()
                    // The arrows keep their room in every row, so that the switches stand in one line.
                    MoveButtons(name: m.title, up: at.map { $0 > 0 } ?? false, down: at.map { $0 < choice.pinned.count - 1 } ?? false) { if $0 < 0 { choice.moveUp(m) } else { choice.moveDown(m) } }
                        .opacity(at == nil ? 0 : 1).accessibilityHidden(at == nil)
                }
            }
            Text(choice.pinned.count < PanelChoice.mostPinned ? "The panel is what opens from the menu bar. Up to \(PanelChoice.mostPinned) meters, in this order." : "The panel is what opens from the menu bar. Up to \(PanelChoice.mostPinned) meters, in this order. Take one out to choose another.")
                .scaledFont(.caption).foregroundStyle(Ink.muted)
        } header: { Text("Panel: meters").spot(.panelReadings) }
        Section {
            ForEach(choice.order, id: \.self) { s in
                HStack {
                    Toggle(s.title, isOn: Binding(get: { choice.shows(s) }, set: { choice.hide(s, !$0) }))
                    Spacer()
                    MoveButtons(name: s.title, up: choice.canMove(s, by: -1), down: choice.canMove(s, by: 1)) { choice.move(s, by: $0) }
                }
            }
            Text("Three stand in a row. One that this Mac does not report is left out. In the panel, a click on a reading opens its control, and a right click moves or hides it.")
                .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        } header: { Text("Panel: small readings") }
    }
}

/// Up and down, always in the same place, so that a row can be moved several steps without looking for the button.
private struct MoveButtons: View {
    let name: String, up: Bool, down: Bool
    let move: (Int) -> Void
    var body: some View {
        HStack(spacing: 10) {
            Button { move(-1) } label: { Image(systemName: "arrow.up") }.disabled(!up).accessibilityLabel("Move \(name) up").help("Move \(name) up")
            Button { move(1) } label: { Image(systemName: "arrow.down") }.disabled(!down).accessibilityLabel("Move \(name) down").help("Move \(name) down")
        }
        .buttonStyle(.borderless)
    }
}
