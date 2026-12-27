// ComparisonMethod.swift: how a comparison is run so that its numbers mean something, and which
// setting may be suggested from them. Pure: it says what to do next and judges what it is given.
// It applies nothing and measures nothing itself.
import Foundation

public enum ComparisonSetup {
    /// The name of the single thing that differs between two setups. nil when nothing differs or
    /// more than one thing does: then a difference in the result could not be explained.
    public static func variable(_ a: [String: String], _ b: [String: String]) -> String? {
        let changed = Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }
        return changed.count == 1 ? changed.first : nil
    }
}

/// What must stay as it was while runs are compared. Kept on this Mac with the result.
public struct ComparisonConditions: Codable, Equatable, Sendable {
    public var onAC: Bool
    public var lowPowerMode: Bool
    /// macOS reports serious or critical thermal pressure.
    public var hot: Bool
    public var system: String
    public init(onAC: Bool, lowPowerMode: Bool, hot: Bool, system: String) {
        self.onAC = onAC; self.lowPowerMode = lowPowerMode; self.hot = hot; self.system = system
    }
    /// Why a run under `now` cannot be set against one under `self`; nil when it can. The energy
    /// mode is not looked at when it is what is being compared.
    public func broken(by now: ComparisonConditions, comparingEnergyMode: Bool) -> String? {
        if now.hot { return "The Mac became too hot." }
        if now.onAC != onAC { return "The power source changed." }
        if !comparingEnergyMode, now.lowPowerMode != lowPowerMode { return "Low Power Mode was switched." }
        if now.system != system { return "macOS changed." }
        return nil
    }
}

public struct ComparisonSchedule: Equatable, Sendable {
    public var warmUp: Double, window: Double
    public var pairs: Int
    /// 10 s of warm-up, 30 s measured, three pairs.
    public static let full = ComparisonSchedule(warmUp: 10, window: 30, pairs: 3)
    /// One short pair: a first impression, marked preliminary and never used for a suggestion.
    public static let quick = ComparisonSchedule(warmUp: 10, window: 30, pairs: 1)
    public var isPreliminary: Bool { pairs < Comparison.minimumPairs || window < 30 }

    public struct Run: Equatable, Sendable { public var pair: Int; public var isBaseline: Bool }
    /// The order turns round with every pair, so that warming up or cooling down favours neither.
    public var runs: [Run] {
        (0..<pairs).flatMap { (p: Int) -> [Run] in
            let first = p.isMultiple(of: 2)
            return [Run(pair: p, isBaseline: first), Run(pair: p, isBaseline: !first)]
        }
    }
    public var seconds: Double { Double(runs.count) * (warmUp + window) }
}

/// Where a comparison stands. Times are monotonic seconds (a clock change moves nothing).
public struct ComparisonProgress: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case warmUp(ComparisonSchedule.Run), measure(ComparisonSchedule.Run)
        case finished
        /// Nothing more is measured; the person's own setting is to be put back.
        case stopped(String)
    }
    public let schedule: ComparisonSchedule
    private let started: Double
    private let conditions: ComparisonConditions
    private let comparingEnergyMode: Bool
    private var stop: String?

    public init(schedule: ComparisonSchedule, now: Double, conditions: ComparisonConditions, comparingEnergyMode: Bool = false) {
        self.schedule = schedule; started = now; self.conditions = conditions; self.comparingEnergyMode = comparingEnergyMode
        if conditions.hot { stop = "The Mac is too hot to start." }
    }
    public mutating func cancel() { stop = stop ?? "You stopped it." }
    public mutating func step(now: Double, conditions c: ComparisonConditions) -> Step {
        if stop == nil { stop = conditions.broken(by: c, comparingEnergyMode: comparingEnergyMode) }
        if stop == nil, now < started { stop = "The clock went backwards." }
        if let why = stop { return .stopped(why) }
        let each = schedule.warmUp + schedule.window, runs = schedule.runs
        let n = Int((now - started) / each)
        guard n < runs.count else { return .finished }
        return now - started - Double(n) * each < schedule.warmUp ? .warmUp(runs[n]) : .measure(runs[n])
    }
}

/// "Keep at least 95 % of my speed": which candidate, if any, may be suggested.
public enum SpeedKeptFilter {
    public static let atLeast = 0.95

    public enum Standing: Equatable, Sendable {
        /// Every counted pair kept the speed.
        case keepsSpeed
        /// Some pairs did and some did not.
        case tooCloseToCall
        case tooSlow
        case notEnoughData
    }
    public enum Choice: Equatable, Sendable {
        case use(String)
        case tooCloseToCall([String])
        /// Nothing keeps the speed and uses less energy: stay as you are.
        case none
    }

    public static func standing(_ r: ComparisonResult, atLeast floor: Double = atLeast) -> Standing {
        if case .inconclusive = r.verdict { return .notEnoughData }
        guard let rate = r.rate, r.pairsCounted >= Comparison.minimumPairs else { return .notEnoughData }
        return rate.low >= floor ? .keepsSpeed : rate.high < floor ? .tooSlow : .tooCloseToCall
    }

    /// Of those that keep the speed and save energy in every pair, the one that uses least. When
    /// another's pairs overlap it, neither is picked. A candidate without measured energy is never picked.
    public static func choose(_ candidates: [(name: String, result: ComparisonResult)], atLeast floor: Double = atLeast) -> Choice {
        let saving = candidates.compactMap { c -> (name: String, energy: Spread)? in
            guard standing(c.result, atLeast: floor) == .keepsSpeed, let e = c.result.energyPerWork, e.high < 1 else { return nil }
            return (c.name, e)
        }.sorted { ($0.energy.median, $0.name) < ($1.energy.median, $1.name) }
        if let best = saving.first {
            let close = saving.filter { $0.energy.low <= best.energy.high }
            return close.count > 1 ? .tooCloseToCall(close.map(\.name)) : .use(best.name)
        }
        let unsure = candidates.filter { standing($0.result, atLeast: floor) == .tooCloseToCall && ($0.result.energyPerWork?.median ?? 2) < 1 }
        return unsure.isEmpty ? .none : .tooCloseToCall(unsure.map(\.name))
    }
}
