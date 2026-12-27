// UrgentGate.swift: Off, Quit and "fans back to Auto" do not wait behind a fan that is being set.
//
// Setting a fan can take many seconds. While the gate is waiting, that wait gives up. The flag is
// raised when a request ARRIVES, not when its turn on a queue comes: behind the very fan request
// it has to interrupt, its turn would only come when that had finished by itself.
import Foundation

public final class UrgentGate: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    public init() {}

    public var isWaiting: Bool { lock.lock(); defer { lock.unlock() }; return count > 0 }
    private func add(_ n: Int) { lock.lock(); count += n; lock.unlock() }

    /// Raised for as long as `body` waits and runs.
    public func run<T>(_ body: () -> T) -> T { add(1); defer { add(-1) }; return body() }
    /// Raised now, lowered when `body` has run on `queue`.
    public func queue(on queue: DispatchQueue, _ body: @escaping () -> Void) {
        add(1)
        queue.async { [self] in defer { add(-1) }; body() }
    }
}
