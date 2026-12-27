// SingleProbe.swift — runs one slow hardware read off the main thread, never two at once.
//
// A sensor that hangs cannot be cancelled. So the caller hears "timed out" and goes on without it,
// nothing new is started behind the stuck read, and reading resumes by itself once it returns.
import Foundation

public enum ProbeResult<Value> {
    case value(Value)
    /// No answer in time. The read may still be running.
    case timedOut
}

public final class SingleProbe<Value>: @unchecked Sendable {
    public let timeout: TimeInterval
    private let work: DispatchQueue, deliver: DispatchQueue
    private let lock = NSLock()
    private var running = false, stuck = false

    public init(_ label: String, timeout: TimeInterval = 5, deliver: DispatchQueue = .main) {
        self.timeout = timeout; self.deliver = deliver
        work = DispatchQueue(label: "perflimiter.probe." + label, qos: .utility)
    }

    public var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }
    /// The read now running has passed its time.
    public var isHung: Bool { lock.lock(); defer { lock.unlock() }; return stuck }

    /// Starts `read` unless one is still running. `done` is called exactly once on the delivery
    /// queue for a read that was started: with the value, or with `.timedOut`. A value that
    /// arrives after that is old and is dropped.
    @discardableResult
    public func run(_ read: @escaping () -> Value, done: @escaping (ProbeResult<Value>) -> Void) -> Bool {
        lock.lock()
        if running { lock.unlock(); return false }
        running = true
        lock.unlock()
        let answered = Once()
        let late = DispatchWorkItem { [self] in
            guard answered.claim() else { return }
            lock.lock(); stuck = running; lock.unlock()
            done(.timedOut)
        }
        deliver.asyncAfter(deadline: .now() + timeout, execute: late)
        work.async { [self] in
            let v = read()
            lock.lock(); running = false; stuck = false; lock.unlock()
            deliver.async {
                guard answered.claim() else { return }
                late.cancel()
                done(.value(v))
            }
        }
        return true
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock(); private var used = false
        func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if used { return false }; used = true; return true }
    }
}
