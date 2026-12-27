// FanScroll.swift — turns scroll movement over a fan slider into a speed. Pure, so it can be
// tested without a fan. The speed goes out the same way as one set by dragging.
import Foundation

public struct FanScroll: Equatable, Sendable {
    public static let step = 50.0
    /// Trackpad points for one step. A mouse wheel notch is one step.
    public static let pointsPerStep = 8.0
    /// Movement not yet worth a whole step.
    private var carried = 0.0
    public init() {}

    /// - delta: positive = faster. In points when `precise` (trackpad), else in wheel notches.
    /// - Returns: the new speed, on a step of 50 or at an end of `range`; nil while nothing changes. Never against the movement.
    public mutating func speed(from current: Int, delta: Double, precise: Bool, range: ClosedRange<Double>) -> Int? {
        guard delta.isFinite, delta != 0 else { return nil }
        if carried * delta < 0 { carried = 0 }                    // turned round: start again
        // One event never runs away with the fans: at most four steps, however hard the flick.
        carried += precise ? delta / Self.pointsPerStep : (delta > 0 ? max(1, delta.rounded()) : min(-1, delta.rounded()))
        let whole = max(-4, min(4, carried.rounded(.towardZero)))
        guard whole != 0 else { return nil }
        carried -= carried.rounded(.towardZero)
        let wanted = (Double(current) / Self.step).rounded() * Self.step + whole * Self.step
        let lo = range.lowerBound.rounded(.up), hi = range.upperBound.rounded(.down)
        let speed = Int(min(max(wanted, lo), max(lo, hi)))
        return (whole > 0 ? speed > current : speed < current) ? speed : nil
    }
}

/// Whether a scroll belongs to the slider under the pointer. A page scrolled past the slider must
/// not move the fans: only a gesture that began over it counts, and for a plain mouse wheel, which
/// has no beginning, only after the pointer has rested there.
public struct ScrollGate: Equatable, Sendable {
    public static let restSeconds = 0.4
    private var enteredAt: Double?, gestureIsOurs = false
    public init() {}
    public mutating func pointer(inside: Bool, at time: Double) {
        if inside { if enteredAt == nil { enteredAt = time } } else { enteredAt = nil; gestureIsOurs = false }
    }
    /// - began: this event starts a trackpad gesture. - phased: it belongs to a trackpad gesture.
    public mutating func accepts(began: Bool, phased: Bool, at time: Double) -> Bool {
        guard let enteredAt else { return false }
        if began { gestureIsOurs = true }
        return phased ? gestureIsOurs : time - enteredAt >= Self.restSeconds
    }
}
