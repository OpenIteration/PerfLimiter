// A restore that keeps failing is not tried for ever, and is never forgotten or overwritten.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct BoundedRetries {
    let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
    let store = MemoryJournalStore()
    let clock = VirtualClock()

    /// One control held, and its restore failing from the first try.
    private func stuck(slow: Bool = false) -> ControlCoordinator {
        gpu.descriptor.restoreLast = slow
        let c = ControlCoordinator(adapters: [gpu], store: store, clock: clock)
        c.start()
        _ = c.apply(gpuKey, .number(35), token: c.beginSession()!)
        gpu.failRelease = true
        c.turnOff(reason: "test")
        return c
    }
    private var tries: Int { gpu.writes.filter { if case .release = $0 { return true }; return false }.count }
    /// What the helper does for an hour.
    private func timer(_ c: ControlCoordinator, ticks: Int = 720) {
        for _ in 0..<ticks { clock.sleep(5); #expect(!c.retryPending(automatic: true).clean) }
    }

    @Test func automaticTriesStopAtTheLimit() {
        let c = stuck()
        timer(c)
        #expect(tries == ControlCoordinator.automaticRetryLimit)
        #expect(c.mode == .recoveryPending && c.ownedCount == 1)
        #expect(gpu.hardware == .number(35))                        // nothing was overwritten
        #expect(c.status().first?.note.contains("stopped trying by itself") == true)
        #expect(store.file?.records.first?.baseline.value == .systemManaged)
    }

    @Test func retryByHandTriesAgainAndCanSucceed() {
        let c = stuck()
        timer(c)
        #expect(!c.retryPending().clean)
        #expect(tries == ControlCoordinator.automaticRetryLimit + 1)
        timer(c)                                                    // a fresh, again bounded, set
        #expect(tries == 2 * ControlCoordinator.automaticRetryLimit)
        gpu.failRelease = false
        #expect(c.retryPending().clean && c.mode == .monitoring && gpu.hardware == .systemManaged)
    }

    @Test func theNextLaunchTriesAgain() {
        let c = stuck()
        timer(c)
        gpu.failRelease = false
        let next = ControlCoordinator(adapters: [gpu], store: store, clock: clock)
        #expect(next.start().clean && gpu.hardware == .systemManaged)
    }

    @Test func givingUpAfterTheTriesKeepsTheCurrentSetting() {
        let c = stuck()
        timer(c)
        let writes = gpu.writes.count
        c.giveUp(gpuKey)
        #expect(gpu.writes.count == writes && gpu.hardware == .number(35))
        #expect(c.ownedCount == 0 && c.mode == .monitoring)
    }

    /// A held fan: asked less often, but never left.
    @Test func aSlowControlKeepsBeingAskedAtALowRate() {
        let c = stuck(slow: true)
        timer(c)                                                    // one hour
        let perMinute = Int(3600 / ControlCoordinator.slowRetrySeconds)
        #expect(tries > ControlCoordinator.automaticRetryLimit)
        #expect(tries <= ControlCoordinator.automaticRetryLimit + perMinute)
        gpu.failRelease = false
        clock.sleep(ControlCoordinator.slowRetrySeconds)
        #expect(c.retryPending(automatic: true).clean && gpu.hardware == .systemManaged)
    }
}
