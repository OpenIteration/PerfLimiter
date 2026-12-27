// TaskTrial.swift: "did it help?" for one setting and one task of the person's own. They run the
// same task three times with their own setting and three times with one limit changed, in turns;
// this keeps the order, the times and the energy, and says only what Comparison.swift allows. Pure.
import Foundation

/// What a trial changes, and how it is taken back.
extension Levels {
    /// The limits in force: none while they are switched off, one level while the sliders are linked.
    public var effective: (cpu: Int, gpu: Int) { on ? (cpu, linked ? cpu : gpu) : (100, 100) }

    /// This setting with one limit changed. The other one stays as it is in force now, so a slider
    /// value kept from earlier, with limits off, is not switched on beside it.
    public func trying(gpu trialsGPU: Bool, level: Int) -> Levels {
        let now = effective
        return Levels(on: true, cpu: trialsGPU ? now.cpu : level, gpu: trialsGPU ? level : now.gpu, linked: false)
    }

    /// Takes back what a trial changed: every part still as the trial `left` it goes back to `own`,
    /// and what was changed by hand since stays.
    public func puttingBack(_ own: Levels, leftAs left: Levels?) -> Levels {
        guard let left else { return own }
        var back = Levels(on: on != left.on ? on : own.on, cpu: cpu != left.cpu ? cpu : own.cpu,
                          gpu: gpu != left.gpu ? gpu : own.gpu, linked: linked != left.linked ? linked : own.linked)
        // One slider for both must not turn a CPU level moved by hand into a GPU limit nobody chose.
        if self != left, back.linked, back.cpu != back.gpu { back.linked = false }
        return back
    }

    /// "no limit", "CPU limit 70 %" or both limits.
    public var words: String {
        let now = effective
        let parts = [now.cpu < 100 ? "CPU limit \(now.cpu) %" : nil, now.gpu < 100 ? "GPU limit \(now.gpu) %" : nil].compactMap { $0 }
        return parts.isEmpty ? "no limit" : parts.joined(separator: ", ")
    }
}

public struct TaskTrial: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case ready, running, finished, stopped(String) }
    public struct Run: Equatable, Sendable {
        public var pair: Int, withSetting: Bool
        public var seconds: Double
        /// nil when the power readings did not cover the run.
        public var joules: Double?
        /// Share of the run that has power readings, 0…1.
        public var coverage: Double
        /// Watts read during the run, at seconds from its start.
        public var trace: [TracePoint]
    }
    /// `seconds` is how long the reading stands for.
    public struct TracePoint: Equatable, Sendable { public var at, watts, seconds: Double
        public init(at: Double, watts: Double, seconds: Double = 1) { self.at = at; self.watts = watts; self.seconds = seconds }
    }
    /// Less of a run than this with readings, and its energy is left out.
    public static let neededCoverage = 0.8
    /// A shorter time is a slip of the finger, not a task.
    public static let shortestRun = 5.0

    public let setting: String
    /// The person's own setting in words; empty when it was not given.
    public let own: String
    /// The limit under trial itself switches Low Power Mode, so the two kinds of run may differ in it.
    public let switchesLowPower: Bool
    public private(set) var conditions: ComparisonConditions
    /// Low Power Mode as it was at the end of the counted runs, by whether the limit was on.
    private var lowPower: [Bool: Bool] = [:]
    public private(set) var runs: [Run] = []
    public private(set) var phase = Phase.ready
    private var startedAt = 0.0
    private let order = ComparisonSchedule.full.runs

    public init(setting: String, conditions: ComparisonConditions, own: String = "", switchesLowPower: Bool = false) {
        self.setting = setting; self.conditions = conditions; self.own = own; self.switchesLowPower = switchesLowPower
        if conditions.hot { phase = .stopped("The Mac is too hot to start.") }
    }

    public var total: Int { order.count }
    /// Whether the setting is to be in force for the next run; nil once there is no next run.
    public var wantsSetting: Bool? {
        switch phase { case .ready, .running: runs.count < order.count ? !order[runs.count].isBaseline : nil; default: nil }
    }

    public mutating func start(now: Double, conditions c: ComparisonConditions) {
        guard phase == .ready else { return }
        // Where the limit switches Low Power Mode itself, it may not have followed yet: looked at when the run ends.
        if let why = conditions.broken(by: c, comparingEnergyMode: switchesLowPower) { phase = .stopped(why); return }
        startedAt = now; phase = .running
    }
    /// `power` are the measured readings since the run started.
    public mutating func finish(now: Double, conditions c: ComparisonConditions, power: [TracePoint] = []) {
        guard phase == .running else { return }
        if let why = conditions.broken(by: c, comparingEnergyMode: switchesLowPower) { phase = .stopped(why); return }
        let seconds = now - startedAt
        guard seconds >= Self.shortestRun else { phase = .ready; return }        // not counted; start it again
        let with = !order[runs.count].isBaseline
        if let seen = lowPower[with], seen != c.lowPowerMode { phase = .stopped("Low Power Mode was switched."); return }
        lowPower[with] = c.lowPowerMode
        let covered = power.reduce(0) { $0 + $1.seconds }
        let coverage = min(max(covered / seconds, 0), 1)
        let mean = covered > 0 ? power.reduce(0) { $0 + $1.watts * $1.seconds } / covered : 0
        let next = order[runs.count]
        runs.append(Run(pair: next.pair, withSetting: !next.isBaseline, seconds: seconds,
                        joules: coverage >= Self.neededCoverage && mean > 0 ? mean * seconds : nil, coverage: coverage, trace: power))
        phase = runs.count == order.count ? .finished : .ready
    }
    public mutating func cancel(because why: String = "You stopped it.") { if phase == .ready || phase == .running { phase = .stopped(why) } }

    public var result: ComparisonResult {
        Comparison.compare(runs.map { ComparisonRun(arm: $0.withSetting ? "with" : "without", pair: $0.pair, seconds: $0.seconds, work: 1, joules: $0.joules) },
                           baseline: "without", candidate: "with")
    }

    /// The answer in words, only as far as the runs allow.
    public var answer: [String] {
        if case .stopped(let why) = phase { return ["Stopped: \(why) Nothing is concluded."] }
        let r = result
        if case .inconclusive(let why) = r.verdict { return [why] }
        guard let rate = r.rate else { return ["Nothing can be said from these runs."] }
        func time(_ rate: Double) -> Double { (1 / rate - 1) * 100 }
        func change(_ percent: Double, _ more: String, _ less: String) -> String {
            String(format: "%.0f %% %@", abs(percent), percent >= 0 ? more : less)
        }
        var out: [String] = []
        switch r.verdict {
        case .faster, .slower:
            out.append("With \(setting) the task took \(change(time(rate.median), "longer", "less time")) (median of \(r.pairsCounted) pairs, from \(change(time(rate.high), "longer", "less")) to \(change(time(rate.low), "longer", "less"))).")
        default:
            out.append("No clear difference in how long the task took with \(setting).")
        }
        if let e = r.energyPerWork {
            out.append(e.high < 1 ? "It used \(change((1 - e.median) * 100, "less", "more")) energy, in every pair."
                       : e.low > 1 ? "It used \(change((e.median - 1) * 100, "more", "less")) energy, in every pair."
                       : "Energy: no clear difference.")
        } else { out.append("Energy was not measured in every run, so nothing is said about it.") }
        switch SpeedKeptFilter.standing(r) {
        case .keepsSpeed: out.append("It kept at least 95 % of your speed.")
        case .tooSlow: out.append("It did not keep 95 % of your speed.")
        case .tooCloseToCall: out.append("Too close to call whether it keeps 95 % of your speed.")
        case .notEnoughData: break
        }
        if !own.isEmpty { out.append("Compared with your own setting: \(own).") }
        if lowPowerWithLimit != lowPowerWithoutIt {
            out.append("Low Power Mode was \(Self.onOff(lowPowerWithLimit)) during the runs with \(setting), so it is part of the difference.")
        }
        return out
    }

    private var lowPowerWithoutIt: Bool { lowPower[false] ?? conditions.lowPowerMode }
    private var lowPowerWithLimit: Bool { lowPower[true] ?? lowPowerWithoutIt }
    private static func onOff(_ on: Bool) -> String { on ? "on" : "off" }

    /// The whole record as plain text, kept on this Mac unless the person shares it.
    public var report: String {
        let mode = lowPowerWithLimit == lowPowerWithoutIt ? "Low Power Mode \(Self.onOff(lowPowerWithoutIt))"
            : "Low Power Mode \(Self.onOff(lowPowerWithoutIt)) with your own setting and \(Self.onOff(lowPowerWithLimit)) with \(setting)"
        var lines = ["PerfLimiter comparison: \(setting)",
                     "Conditions: \(conditions.onAC ? "on the power adapter" : "on battery"), \(mode), macOS \(conditions.system)",
                     "One run = your task once. Energy is the whole Mac's, not only the task's."]
        for (i, r) in runs.enumerated() {
            lines.append(String(format: "Run %d (pair %d, %@): %.1f s, %@, power readings for %.0f %% of it",
                                i + 1, r.pair + 1, r.withSetting ? "with" : "own setting", r.seconds,
                                r.joules.map { String(format: "%.0f J", $0) } ?? "energy not measured", r.coverage * 100))
        }
        return (lines + answer).joined(separator: "\n") + "\n"
    }
}
