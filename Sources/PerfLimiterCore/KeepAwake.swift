// KeepAwake.swift: "keep the Mac awake for a while". One request to macOS not to idle-sleep, with
// an end time. The request itself is behind a protocol, so the rules are tested without one.
import Foundation

public protocol SleepAssertion: AnyObject {
    /// Ask macOS not to idle-sleep, for at most `seconds`. False when macOS refuses.
    func take(seconds: Double) -> Bool
    func drop()
}

public final class KeepAwake {
    public enum End: String, Equatable, Sendable {
        case cancelled = "You ended it."
        case released = "Ended with everything else that was released."
        case goalOver = "Ended with the goal that started it."
        case timeUp = "The time you chose is over."
        case tooHot = "Ended because macOS reports the Mac is too hot."
    }
    private let assertion: SleepAssertion
    public private(set) var endsAt: Date?
    public private(set) var lastEnd: End?
    public var active: Bool { endsAt != nil }

    public init(assertion: SleepAssertion) { self.assertion = assertion }

    /// At most a day. A new request replaces the one before. Refused while the Mac is too hot.
    @discardableResult public func start(minutes: Int, now: Date, thermal: ProcessInfo.ThermalState) -> Bool {
        end(.cancelled)
        lastEnd = nil
        guard OwnWork.allowed(thermal) else { lastEnd = .tooHot; return false }
        let seconds = Double(min(max(minutes, 1), 1440)) * 60
        guard assertion.take(seconds: seconds) else { return false }
        endsAt = now.addingTimeInterval(seconds)
        return true
    }

    public func end(_ why: End) {
        guard endsAt != nil else { return }
        assertion.drop()
        endsAt = nil
        lastEnd = why
    }

    public func check(now: Date, thermal: ProcessInfo.ThermalState) {
        guard let e = endsAt else { return }
        if now >= e { end(.timeUp) } else if !OwnWork.allowed(thermal) { end(.tooHot) }
    }
}
