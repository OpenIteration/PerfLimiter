// The recovery view with invented journals.
import Testing
import SwiftUI
import AppKit
import PerfLimiterShared
@testable import PerfLimiter
@testable import PerfLimiterCore      // for the memberwise FieldStatus

private func invented(answering: Bool = true) -> Recovery {
    func field(_ field: String, _ scope: String, _ title: String, _ state: FieldState, _ was: ControlValue, _ now: ControlValue, _ note: String = "") -> FieldStatus {
        FieldStatus(key: FieldKey(field, scope: scope), title: title, unit: "", capability: .experimental, method: "test",
                    original: was, requested: now, applied: now, state: state, note: note, lastCheck: Date(timeIntervalSince1970: 1_800_000_000))
    }
    var f = RecoveryFacts()
    f.helperInstalled = true; f.helperAnswering = answering
    f.helperFields = [field("gpu.cap", "system", "GPU power cap", .applied, .systemManaged, .number(34_000)),
                      field("power.mode", "battery", "Energy mode (battery)", .applied, .number(0), .number(1)),
                      field("fan.speed", "0", "Fan 1 speed", .restorePending, .systemManaged, .number(3000), "The fan did not go back.")]
    f.userFields = [field("display.brightness", "builtin", "Built-in display brightness", .userOverride, .number(72), .number(55))]
    f.pausesApps = true; f.appBudgets = 2; f.resumeAfterRestart = true; f.gpuPowerW = 31; f.fanRPM = [2980]
    return .plan(f)
}

@MainActor @Suite struct RecoveryPictures {
    @Test func itDrawsInDarkAndLight() {
        for dark in [true, false] {
            let size = render(RecoveryList(recovery: invented()), width: 520, name: "recovery-\(dark ? "dark" : "light")", dark: dark)
            #expect(size.width == 520 && size.height > 300)
        }
        let silent = render(RecoveryList(recovery: invented(answering: false)), width: 520, name: "recovery-helper-silent")
        #expect(silent.height > 300)
        let empty = render(RecoveryList(recovery: .plan(RecoveryFacts())), width: 520, name: "recovery-nothing-held")
        #expect(empty.height < 120)
    }
}
