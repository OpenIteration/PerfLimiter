// Trials.swift: export, compile and light-use results the person measured, compared at matched
// conditions. Pure but for the small file it keeps them in. It never applies a setting, it says
// why a trial was left out, and it gives no battery-life figure without repeated discharge trials.
import Foundation

public enum TrialKind: String, Codable, Sendable, CaseIterable {
    case export, compile, lightUse
    public var title: String { self == .export ? "Export" : self == .compile ? "Compile" : "Light use on battery" }
}

public struct TrialSetting: Codable, Hashable, Sendable {
    /// The slider levels, 0 to 100. 100 and 100 is "no limit".
    public var cpu: Int
    public var gpu: Int
    public init(cpu: Int = 100, gpu: Int = 100) { self.cpu = cpu; self.gpu = gpu }
    public var title: String { cpu >= 100 && gpu >= 100 ? "No limit" : "CPU \(cpu) % · GPU \(gpu) %" }
}

public struct Trial: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var kind: TrialKind
    /// What was done, in the person's words ("holiday film, 1080p"). Only the same job is compared.
    public var job: String
    public var setting: TrialSetting
    /// Two runs taken back to back share a number.
    public var pair: Int
    public var onBattery: Bool
    /// Display brightness in percent.
    public var brightness: Int
    public var seconds: Double
    /// Energy the job took, when it was measured.
    public var wattHours: Double?
    /// Charge in percent when the trial started and ended (light use).
    public var batteryStart: Int?
    public var batteryEnd: Int?
    public var completed: Bool
    /// macOS reported serious thermal pressure.
    public var hot: Bool

    public init(id: UUID = UUID(), kind: TrialKind, job: String, setting: TrialSetting, pair: Int, onBattery: Bool, brightness: Int,
                seconds: Double, wattHours: Double? = nil, batteryStart: Int? = nil, batteryEnd: Int? = nil, completed: Bool = true, hot: Bool = false) {
        self.id = id; self.kind = kind; self.job = job; self.setting = setting; self.pair = pair; self.onBattery = onBattery
        self.brightness = brightness; self.seconds = seconds; self.wattHours = wattHours; self.batteryStart = batteryStart
        self.batteryEnd = batteryEnd; self.completed = completed; self.hot = hot
    }

    /// A discharge shorter than this, or smaller than `minimumDrop`, says little: the charge is a whole number.
    public static let minimumDischargeSeconds = 1200.0
    public static let minimumDrop = 5

    /// Why this trial cannot be counted, nil when it can.
    public var problem: String? {
        if !completed { return "it did not finish" }
        if !(seconds.isFinite && seconds > 0) { return "its time is missing" }
        if !(0...100).contains(brightness) { return "its brightness is not between 0 and 100 %" }
        if let w = wattHours, !(w.isFinite && w > 0) { return "its energy is not above zero" }
        if kind == .lightUse {
            if !onBattery { return "light use is only compared on battery" }
            guard let a = batteryStart, let b = batteryEnd, (0...100).contains(a), (0...100).contains(b) else { return "the charge at the start and end is missing" }
            if seconds < Self.minimumDischargeSeconds { return "it was shorter than \(Int(Self.minimumDischargeSeconds / 60)) minutes" }
            if a - b < Self.minimumDrop { return "the charge fell by less than \(Self.minimumDrop) points" }
        }
        return nil
    }
    var drop: Double? { batteryStart.flatMap { a in batteryEnd.map { Double(a - $0) } } }
}

public struct TrialReport: Equatable, Sendable {
    /// One sentence: what the trials show.
    public var headline: String
    public var details: [String]
    /// Only from repeated discharge trials of light use.
    public var runtime: [String]
    /// What the person may want to try, and why. Nothing is applied for them.
    public var suggestion: String?
    /// Trials left out, with the reason.
    public var leftOut: [String]
    public var pairsCounted: Int
}

public enum TrialComparison {
    /// Brightness may differ this much, in points, between trials that are compared.
    public static let brightnessTolerance = 5

    public static func report(_ all: [Trial], kind: TrialKind, job: String, baseline: TrialSetting, candidate: TrialSetting) -> TrialReport {
        var out = TrialReport(headline: "", details: [], runtime: [], suggestion: nil, leftOut: [], pairsCounted: 0)
        guard baseline != candidate else { out.headline = "Choose two different settings."; return out }
        let mine = all.filter { $0.kind == kind && same($0.job, job) && ($0.setting == baseline || $0.setting == candidate) }
        let grouped = Dictionary(grouping: mine, by: \.pair)

        // Each pair is one run of each, both countable, under the conditions of the first counted pair.
        var counted: [(b: Trial, c: Trial)] = []
        var reference: Trial?
        for n in grouped.keys.sorted() {
            let b = grouped[n]!.filter { $0.setting == baseline }, c = grouped[n]!.filter { $0.setting == candidate }
            guard b.count == 1, c.count == 1 else { out.leftOut.append("Pair \(n): it needs exactly one run of each setting."); continue }
            if let why = b[0].problem { out.leftOut.append("Pair \(n), \(baseline.title): \(why)."); continue }
            if let why = c[0].problem { out.leftOut.append("Pair \(n), \(candidate.title): \(why)."); continue }
            let first = reference ?? b[0]
            if let why = mismatch(b[0], first) ?? mismatch(c[0], first) { out.leftOut.append("Pair \(n): \(why)."); continue }
            reference = first
            counted.append((b[0], c[0]))
        }
        out.pairsCounted = counted.count

        // For export and compile one job is the unit of work; for light use a second of use is,
        // and the charge it cost stands for the energy.
        let runs = counted.enumerated().flatMap { i, p in
            [(p.b, "b"), (p.c, "c")].map { t, arm in
                ComparisonRun(arm: arm, pair: i, seconds: t.seconds, work: kind == .lightUse ? t.seconds : 1,
                              joules: kind == .lightUse ? t.drop : t.wattHours.map { $0 * 3600 }, hot: t.hot)
            }
        }
        let result = Comparison.compare(runs, baseline: "b", candidate: "c")
        if case .inconclusive(let why) = result.verdict { out.headline = why; return out }

        let energy = result.energyPerWork
        let small = Comparison.smallestEffect
        let less = energy.map { $0.high < 1 && $0.median <= 1 - small } ?? false
        let more = energy.map { $0.low > 1 && $0.median >= 1 + small } ?? false
        func percent(_ ratio: Double) -> Int { Int((abs(ratio - 1) * 100).rounded()) }
        out.details.append("\(counted.count) pairs counted. \(baseline.title) is compared with \(candidate.title).")

        if kind == .lightUse {
            out.headline = less ? "\(candidate.title) used about \(percent(energy!.median)) % less charge for the same time."
                : more ? "\(candidate.title) used about \(percent(energy!.median)) % more charge for the same time."
                : "No clear difference in the charge used."
            for (setting, trials) in [(baseline, counted.map(\.b)), (candidate, counted.map(\.c))] {
                // Comparison already asked for at least three pairs, so each has repeated discharges.
                let hours = trials.compactMap { t in t.drop.map { 100 / $0 * t.seconds / 3600 } }
                if let lo = hours.min(), let hi = hours.max() {
                    out.runtime.append(String(format: "%@: a full charge of this work would last about %.1f to %.1f hours, worked out from %d part discharges.",
                                              setting.title, lo, hi, hours.count))
                }
            }
            if less { out.suggestion = "For this work, try \(candidate.title): it cost less charge in every pair. Set the sliders yourself; nothing is changed for you." }
            else if more { out.suggestion = "For this work, \(baseline.title) cost less charge in every pair. Nothing is changed for you." }
            return out
        }

        let time = result.rate.map { 1 / $0.median }      // candidate's time over baseline's
        switch result.verdict {
        case .faster: out.headline = "\(candidate.title) finished the job about \(percent(time!)) % sooner."
        case .slower: out.headline = "\(candidate.title) took about \(percent(time!)) % longer."
        default: out.headline = "No clear difference in the time taken."
        }
        if let e = energy {
            out.details.append(less ? "It used about \(percent(e.median)) % less energy per job." : more
                ? "It used about \(percent(e.median)) % more energy per job." : "No clear difference in energy per job.")
        } else {
            out.details.append("Energy was not measured in every pair, so nothing is said about energy.")
        }
        let slower = result.verdict == .slower
        if less {
            let cost = slower ? "the job took about \(percent(time!)) % longer" : "no clear cost in time showed"
            out.suggestion = "To save energy on this job, try \(candidate.title): \(cost). Set the sliders yourself if that is worth it; nothing is changed for you."
        } else if result.verdict == .faster && !more {
            out.suggestion = "\(candidate.title) was quicker for this job. Set the sliders yourself if you want it; nothing is changed for you."
        } else if slower {
            out.suggestion = "Keep \(baseline.title) for this job: the other setting was slower and no saving showed."
        }
        return out
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespaces).lowercased() == b.trimmingCharacters(in: .whitespaces).lowercased()
    }
    private static func mismatch(_ t: Trial, _ first: Trial) -> String? {
        if t.onBattery != first.onBattery { return "one run was on battery and another on the power adapter" }
        if abs(t.brightness - first.brightness) > brightnessTolerance { return "the brightness differed by more than \(brightnessTolerance) points" }
        return nil
    }
}

/// A list the person entered, in one small file on this Mac.
public struct ListStore<Item: Codable & Sendable>: Sendable {
    public static var limit: Int { 500 }
    public var url: URL
    public init(url: URL) { self.url = url }

    /// Empty when there is no file; nil when there is one that cannot be read, so that it is not overwritten.
    public func load() -> [Item]? {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([Item].self, from: data)
    }

    public func save(_ items: [Item]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(items.suffix(Self.limit))).write(to: url, options: .atomic)
    }
}
public typealias TrialStore = ListStore<Trial>
