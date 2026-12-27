import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct UrgentGateTests {
    /// A fan wait holds a serial queue; a request behind it on that queue has to end the wait.
    @Test func aQueuedRequestInterruptsTheWaitAhead() {
        let gate = UrgentGate(), queue = DispatchQueue(label: "test.mac"), started = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        var interrupted = false
        queue.async {
            started.signal()
            for _ in 0..<500 where !interrupted { if gate.isWaiting { interrupted = true } else { usleep(10_000) } }
        }
        started.wait()
        gate.queue(on: queue) { done.signal() }
        done.wait()
        #expect(interrupted)
        queue.sync {}
        #expect(!gate.isWaiting)
    }
    @Test func itStaysRaisedUntilEveryRequestIsDone() {
        let gate = UrgentGate()
        gate.run { gate.run {}; #expect(gate.isWaiting) }
        #expect(!gate.isWaiting)
    }
}
