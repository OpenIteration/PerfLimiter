// ReplayMoment.swift — what was read at one instant. A plain value: it holds figures and nothing that can act.
//
// It is all another picture needs to follow the same instant (a drawing of the Mac, for example):
//   let gpu = moment[.gpuPower]            // nil: nothing was read then. Never a zero in its place.
import Foundation

/// One reading, as it stands for an instant near it.
public struct ReplayReading: Sendable, Equatable {
    /// The reading, or the mean of the minute when only minutes are kept.
    public var value: Double
    /// Lowest and highest inside that minute; both are `value` for a single reading.
    public var low: Double, high: Double
    /// Seconds this figure sums up: 0 for a single reading, 60 for a minute.
    public var span: Double
    /// Seconds from the instant to the reading: negative before it, positive after it, 0 inside its minute.
    public var away: Double
    public var estimated: Bool
    public init(value: Double, low: Double? = nil, high: Double? = nil, span: Double = 0, away: Double = 0, estimated: Bool = false) {
        self.value = value; self.low = low ?? value; self.high = high ?? value
        self.span = span; self.away = away; self.estimated = estimated
    }
}

public struct ReplayMoment: Sendable, Equatable {
    public var instant: Date
    /// Only what was really read at (or right beside) this instant.
    public var readings: [HistoryMetric: ReplayReading]
    /// For what was not read then but was at another time: signed seconds to the nearest reading.
    public var nearest: [HistoryMetric: Double]
    public init(instant: Date, readings: [HistoryMetric: ReplayReading] = [:], nearest: [HistoryMetric: Double] = [:]) {
        self.instant = instant; self.readings = readings; self.nearest = nearest
    }
    public subscript(_ metric: HistoryMetric) -> Double? { readings[metric]?.value }

    public enum Difference: Sendable, Equatable {
        case by(Double)
        /// One of the two was estimated and the other measured: their difference would mean nothing.
        case otherSource
        case missing
    }
    /// How far this moment is from an earlier one in one metric.
    public func difference(_ metric: HistoryMetric, from other: ReplayMoment) -> Difference {
        guard let mine = readings[metric], let theirs = other.readings[metric] else { return .missing }
        return mine.estimated == theirs.estimated ? .by(mine.value - theirs.value) : .otherSource
    }
}
