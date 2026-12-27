// Optimize and Sustained performance on the real AppModel: what the page says, and what a calibration may not undo.
// Runs with the other WholeApp tests (see there for the environment it needs).
import Testing
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

/// Says yes to everything and holds what it was sent.
private final class AgreeingHelper: HelperClient {
    var stored = LimitConfig(), held: Bool?
    private func answer(_ done: @escaping (HelperStatus?) -> Void) {
        var s = HelperStatus()
        s.config = stored; s.applied = stored.enabled; s.overclockAvailable = true; s.undocumentedHeld = held
        DispatchQueue.main.async { done(s) }
    }
    override func status(_ done: @escaping (HelperStatus?) -> Void) { answer(done) }
    override func heartbeat(_ done: @escaping (Bool) -> Void) { done(true) }
    override func beginSession(minutes: Int, _ done: @escaping (UInt64) -> Void) { DispatchQueue.main.async { done(7) } }
    override func releaseAll(_ done: @escaping (HelperStatus?) -> Void) { stored.enabled = false; stored.session = nil; stored.clearHeldRequests(); answer(done) }
    override func apply(_ c: LimitConfig, _ done: @escaping (HelperStatus?) -> Void) { stored = c; answer(done) }
    override func applyAndWait(_ c: LimitConfig) { stored = c }
}

extension WholeApp {
    @MainActor @Suite(.serialized) struct OptimizeAndSustained {
        private func app() async -> (AgreeingHelper, AppModel) {
            SliderMemory().defaults.removeObject(forKey: SliderMemory.key)
            let h = AgreeingHelper(), m = AppModel(helper: h).onPretendMac()
            m.stopMonitoring()
            m.helperInstalled = true; m.helperReachable = true
            m.config = LimitConfig()
            m.consent = ExperimentalConsent(saved: [ExperimentalControl.gpuPower.rawValue])
            await settle(m)
            return (h, m)
        }
        private func settle(_ m: AppModel) async {
            try? await Task.sleep(nanoseconds: 450_000_000); m.refreshStatus(); try? await Task.sleep(nanoseconds: 50_000_000)
        }
        private func lowBattery(_ m: AppModel) {
            var b = BatteryReading.notYet
            b.takenAt = Date(); b.facts.hasBattery = true; b.facts.chargePercent = 15; b.onAC = false
            m.battery = b
        }
        private func words(_ m: AppModel, _ name: String) -> String {
            for (size, dark, kind) in [(TextSize.standard, true, "dark"), (.standard, false, "light"), (.largest, true, "largest")] {
                _ = render(OptimizeTab().environmentObject(m).frame(height: 1500 * size.scale).appAccessibility(size), width: 640 * min(size.scale, 1.4), name: "optimize-\(name)-\(kind)", dark: dark)
            }
            return spoken(OptimizeTab().environmentObject(m).frame(height: 1500), width: 640, height: 1500).map { $0.label + " " + $0.value }.joined(separator: "\n")
        }

        @Test func theDecisionIsNotShownAsInForceWhilePaused() async {
            let (h, m) = await app()
            m.optimizeSettings.allowed = [.gpuCap]; lowBattery(m)
            m.startOptimize(); await settle(m)
            #expect(h.stored.gpuLevel < 100 && words(m, "on").contains("Undo this decision"))
            m.pauseOptimize(.fifteenMinutes); m.optimizeTick(); await settle(m)
            let paused = words(m, "paused")
            #expect(h.stored.gpuLevel == 100 && paused.contains("Paused for 15 minutes") && !paused.contains("Undo this decision") && !paused.contains("Current decision"))
            m.resumeOptimize(); await settle(m)
            #expect(h.stored.gpuLevel < 100 && words(m, "resumed").contains("Undo this decision"))
            m.setEnabled(false); await settle(m)
        }
        @Test func aGPULimitTheHelperHoldsBackIsNotReportedAsSet() async {
            let (h, m) = await app()
            h.held = true; await settle(m)
            m.optimizeSettings.allowed = [.gpuCap, .lowPowerMode]; lowBattery(m)
            m.startOptimize(); await settle(m)
            #expect(m.optimizeOn && h.stored.gpuLevel == 100 && h.stored.lowPowerModeAtOrBelow == 100)
            #expect(!m.optimizeLog.contains { $0.text.hasPrefix("GPU limited to") } && m.optimizeLog.contains { $0.text.contains(OSGate.reason) }, "\(m.optimizeLog.map(\.text))")
            #expect(words(m, "held").contains(OSGate.reason))
            h.held = false; await settle(m); m.optimizeTick()               // the check has passed
            #expect(m.config.gpuLevel < 100)
            m.setEnabled(false); await settle(m)
        }
        @Test func aCalibrationDoesNotSwitchSustainedPerformanceOffAgain() async {
            let (_, m) = await app()
            m.calibrating = true
            m.startOverclock(fullFans: false, moreGPUMemory: false)
            #expect(!m.calibrating && m.overclockOn)
            await settle(m)
            #expect(m.overclockOn)
            m.stopOverclock(); await settle(m)
            let note = m.history.events.last { $0.text.hasPrefix("Sustained performance turned off") }?.text ?? ""
            #expect(note.contains("go back") && !note.contains("are back"), "\(note)")
        }
    }
}
