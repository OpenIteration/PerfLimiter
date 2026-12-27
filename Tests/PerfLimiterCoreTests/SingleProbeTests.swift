// A sensor read that hangs, stood in for by a semaphore. No sensor is read.
import Testing
import Foundation
@testable import PerfLimiterCore

private final class Box: @unchecked Sendable {
    private let lock = NSLock(); private var items: [String] = []
    let arrived = DispatchSemaphore(value: 0)
    func add(_ r: ProbeResult<Int>) {
        lock.lock()
        switch r { case .value(let v): items.append("\(v)"); case .timedOut: items.append("timed out") }
        lock.unlock(); arrived.signal()
    }
    var seen: [String] { lock.lock(); defer { lock.unlock() }; return items }
}
private func eventually(_ what: () -> Bool) -> Bool { for _ in 0..<250 { if what() { return true }; usleep(20_000) }; return false }

@Suite(.serialized) struct ProbeOffTheMainThread {
    let queue = DispatchQueue(label: "probe-test")

    @Test func aValueArrivesOnce() {
        let p = SingleProbe<Int>("t", timeout: 5, deliver: queue), box = Box()
        #expect(p.run({ 7 }, done: box.add))
        #expect(box.arrived.wait(timeout: .now() + 5) == .success)
        #expect(box.seen == ["7"])
    }

    @Test func aHungReadTimesOutStopsNewOnesAndRecovers() {
        let p = SingleProbe<Int>("t", timeout: 0.05, deliver: queue), box = Box()
        let release = DispatchSemaphore(value: 0)
        #expect(p.run({ release.wait(); return 1 }, done: box.add))
        let second = p.run({ 2 }, done: box.add)                 // one in flight
        #expect(!second)
        #expect(box.arrived.wait(timeout: .now() + 5) == .success)
        #expect(box.seen == ["timed out"] && p.isHung && p.isRunning)
        let third = p.run({ 3 }, done: box.add)                  // still nothing behind the stuck one
        #expect(!third)
        release.signal()                                          // the sensor answers at last
        #expect(eventually { !p.isRunning })
        #expect(!p.isHung)
        queue.sync {}
        #expect(box.seen == ["timed out"])                        // the old value is not delivered
        #expect(p.run({ 4 }, done: box.add))
        #expect(box.arrived.wait(timeout: .now() + 5) == .success)
        #expect(box.seen == ["timed out", "4"])
    }
}
