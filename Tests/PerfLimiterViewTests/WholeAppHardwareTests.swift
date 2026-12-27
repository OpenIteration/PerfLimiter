// What the rows of the fans and the GPU memory say, over the app's own model and a status put there by the test.
// AppModel reads the user's files, so this runs only with the WholeApp suite (scripts/test.sh).
import Testing
import Foundation
@testable import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private let isolated = HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil

private final class DeafHelper: HelperClient {
    override func status(_ done: @escaping (HelperStatus?) -> Void) { done(nil) }
    override func apply(_ c: LimitConfig, _ done: @escaping (HelperStatus?) -> Void) { done(nil) }
    override func releaseAll(_ done: @escaping (HelperStatus?) -> Void) { done(nil) }
}

extension WholeApp { @MainActor @Suite(.serialized, .enabled(if: isolated)) struct WholeAppHardware {
    private func made(_ change: (inout HelperStatus) -> Void) -> AppModel {
        let m = AppModel(); m.stopMonitoring()
        m.helperInstalled = true; m.helperReachable = true; m.config = LimitConfig()
        var s = HelperStatus(); s.fansAlone = true; s.gpuMemoryRange = GPUMemoryRange(totalMB: 49_152, defaultMB: 36_864)
        change(&s); m.helperStatus = s
        return m
    }
    private func field(_ name: String, _ state: FieldState) -> FieldStatus {
        FieldStatus(key: FieldKey(name), title: name, unit: "", capability: .experimental, method: "", original: nil, requested: nil, applied: nil, state: state, note: "", lastCheck: nil)
    }
    private func fan(fixed: Bool) -> FanInfo { FanInfo(index: 0, minRPM: 1350, maxRPM: 5777, actualRPM: 3000, targetRPM: 3000, mode: fixed ? 1 : 0) }

    @Test func afterAMacOSUpdateTheRowsSendToTheCheck() {
        let m = made { $0.undocumentedHeld = true }
        m.config.gpuMemoryMB = 40_960; m.config.fanRPM = 3000
        #expect(m.gpuMemoryLine.text == OSGate.reason && m.gpuMemoryLine.warn)
        #expect(m.fanStateLine == OSGate.reason && m.fanStateNeedsAttention)
        // The helper has ended the fan request and says why.
        m.config.fanRPM = nil; m.helperStatus?.rejected = OSGate.reason
        #expect(m.fanStateLine.hasPrefix("macOS manages the fans.") && m.fanStateLine.hasSuffix(OSGate.reason) && m.fanStateNeedsAttention)
        #expect(m.paletteFacts.heldBack)
        m.helperStatus?.undocumentedHeld = false; m.helperStatus?.rejected = nil
        #expect(m.gpuMemoryLine.text == "Not set: macOS did not take this size." && m.fanStateLine == "macOS manages the fans." && !m.paletteFacts.heldBack)
    }
    @Test func aHandBackThatIsOwedIsSaidWithAutoChosenToo() {
        let m = made { $0.fields = [field("fan.speed", .restorePending), field("gpu.memory", .restorePending)]; $0.gpuMemoryLimitMB = 40_960 }
        #expect(m.fanStateLine.hasPrefix("The fans have not been handed back yet") && m.fanStateNeedsAttention)
        #expect(m.gpuMemoryLine.text.hasPrefix("The size has not been handed back yet") && m.gpuMemoryLine.warn)
        m.helperStatus?.fields = []
        #expect(m.gpuMemoryLine.text == "Set to 40 GB outside PerfLimiter.")
    }
    @Test func fansHeldByAnotherProgramAreNotCalledMacOSs() {
        let m = made { _ in }
        m.fans = [fan(fixed: true)]
        m.lookForForeignFans()
        #expect(m.fanStateLine == "macOS manages the fans.", "one reading can be from before the hand-back")
        m.lookForForeignFans()
        #expect(m.fanStateLine == "The fans are held at a fixed speed, and not by PerfLimiter." && m.fanStateNeedsAttention)
        m.fans = [fan(fixed: false)]; m.lookForForeignFans()
        #expect(m.fanStateLine == "macOS manages the fans." && !m.fanStateNeedsAttention)
        m.fans = [fan(fixed: true)]; m.checking = true
        m.lookForForeignFans(); m.lookForForeignFans(); m.checking = false
        #expect(m.fanStateLine == "macOS manages the fans.", "the check of this Mac holds them itself")
    }
    @Test func limitsOffFromThePaletteWithoutAnAnswerIsNotCalledOff() async throws {
        let m = AppModel(helper: DeafHelper()); m.stopMonitoring()
        m.helperInstalled = true; m.helperReachable = false
        m.config = LimitConfig(); m.config.enabled = true; m.config.session = 5; m.settingsTab = "monitor"
        m.run(try #require(m.paletteItems.first { $0.id == "action.limitsOff" }))
        for _ in 0..<60 where m.restoreNote == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        #expect(!m.config.enabled && m.stops.owed?.session == 5)
        #expect(m.restoreNote == OffWords.answer(stillOn: nil) && m.settingsTab == "limits")
    }
    @Test func aFarDateDoesNotPruneTheHistory() {
        let m = made { _ in }, now = Date(), steady = ClockTrust.steadyNow()
        m.logEvent(.note, "kept")
        m.flushHistory(now: now.addingTimeInterval(40 * 86400), steady: steady + 300)
        #expect(m.history.events.contains { $0.text == "kept" })
        m.flushHistory(now: now.addingTimeInterval(80 * 86400), steady: steady + 80 * 86400)
        #expect(!m.history.events.contains { $0.text == "kept" }, "time that really passed counts")
    }
} }
