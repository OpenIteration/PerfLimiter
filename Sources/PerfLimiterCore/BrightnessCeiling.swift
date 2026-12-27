// BrightnessCeiling.swift — a brightness ceiling per power source, and a preview of one that goes
// away by itself unless the person keeps it.
import Foundation

public struct BrightnessCeilings: Equatable, Sendable {
    public var adapter: Double, battery: Double
    public init(adapter: Double, battery: Double) { self.adapter = adapter; self.battery = battery }
    public func value(onAC: Bool) -> Double { onAC ? adapter : battery }
    public static func stepped(_ v: Double, by step: Double) -> Double { min(max(v + step, 10), 100) }
}

/// Holds a ceiling for `seconds`; no answer, Revert and quitting all put the brightness back.
public struct CeilingPreview: Equatable, Sendable {
    public static let seconds: Double = 10
    public private(set) var value: Double?
    private var deadline: Double = 0
    /// The ceiling in force before the preview.
    private var under: ControlValue?
    public init() {}

    /// nil when it is being shown; otherwise why nothing changed.
    public mutating func start(_ ceiling: Double, on core: ControlCoordinator, key: FieldKey, token: SessionToken, now: Double) -> String? {
        if value == nil { under = core.heldValues()[key] }            // else a second preview follows the first
        core.releaseField(key)                       // from the person's own brightness, not from an earlier ceiling
        core.resume(key)
        value = nil
        switch core.apply(key, .number(ceiling), token: token) {
        case .applied: value = ceiling; deadline = now + Self.seconds; return nil
        case .skipped(let why), .refused(let why), .failed(let why):
            // Nothing is shown, so nothing will run out: the ceiling in force comes back now.
            if let under { _ = core.apply(key, under, token: token) }
            return why
        case .stale: return "PerfLimiter was switched off in between."
        }
    }
    /// The person said yes: the value to keep as the ceiling.
    public mutating func keep() -> Double? { defer { value = nil }; return value }
    public mutating func revert(on core: ControlCoordinator, key: FieldKey) {
        guard value != nil else { return }
        value = nil
        core.releaseField(key)
    }
    /// Reverts once the time is up. True when it did.
    @discardableResult
    public mutating func expire(on core: ControlCoordinator, key: FieldKey, now: Double) -> Bool {
        guard value != nil, now >= deadline else { return false }
        revert(on: core, key: key)
        return true
    }
}
