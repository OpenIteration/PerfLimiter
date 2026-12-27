// ControlRowSwitch.swift: one control's own switch and Reset under "What PerfLimiter has changed".
import SwiftUI
import PerfLimiterShared
import PerfLimiterCore

struct ControlRowSwitch: View {
    @EnvironmentObject var model: AppModel
    let field: FieldStatus
    /// The controls the helper can switch one by one. Fans have Auto and Custom of their own.
    static let fields: Set<String> = ["gpu.cap", "power.mode", "gpu.memory"]

    static func offered(_ f: FieldStatus, helperHasIt: Bool) -> Bool {
        helperHasIt && fields.contains(f.key.field) && (f.switchedOff == true || f.state == .applied || f.state == .userOverride)
    }

    private func send(_ action: String) { model.helper.controlAction(field.key, action) { s in if let s { model.helperStatus = s } } }

    var body: some View {
        if Self.offered(field, helperHasIt: model.helperReachable && model.helperStatus?.perControlSwitch == true) {
            HStack {
                Toggle("PerfLimiter may set this", isOn: Binding(get: { field.switchedOff != true }, set: { send($0 ? "on" : "off") }))
                    .toggleStyle(.switch)
                Spacer()
                if field.state == .applied { Button("Reset") { send("reset") }.help("Puts the original value back now. The next change sets it again.") }
            }
            .controlSize(.small)
            if field.key.field == "power.mode" { Text("Applies to both power sources.").scaledFont(.caption2).foregroundStyle(Ink.muted) }
        }
    }
}
