// When "Check this Mac" vouches for the macOS build.
import Testing
@testable import PerfLimiter

@MainActor @Suite struct DeviceCheckPass {
    private func passed(_ gpu: DeviceCheck.Outcome, fans: DeviceCheck.Outcome = .works, back: DeviceCheck.Outcome = .works, stopped: Bool = false, started: Bool = true) -> Bool {
        DeviceCheck.passed(started: started, stopped: stopped, outcomes: [(id: "gpu", outcome: gpu), (id: "fans", outcome: fans), (id: "memory", outcome: .missing), (id: "back", outcome: back)])
    }
    @Test func worksOrNotOnThisMac() {
        #expect(passed(.works) && passed(.works, fans: .missing))
    }
    @Test func aStepCutShortByStopDidNotFail() {
        #expect(DeviceCheck.judged(false, stopped: true) == .partly && DeviceCheck.judged(true, stopped: true) == .works)
        #expect(DeviceCheck.judged(false, stopped: false) == .fails && DeviceCheck.judged(true, stopped: false) == .works)
    }
    @Test func anythingElseDoesNot() {
        #expect(!passed(.fails) && !passed(.partly) && !passed(.waiting) && !passed(.works, back: .fails))
        #expect(!passed(.works, stopped: true) && !passed(.works, started: false))
        #expect(!DeviceCheck.passed(started: true, stopped: false, outcomes: []))
    }
}
