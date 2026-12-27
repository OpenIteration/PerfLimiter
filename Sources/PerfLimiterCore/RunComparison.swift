// RunComparison.swift: "how little chip power did this model use while keeping the speed I need?"
// Reads one comparison file (perflimiter.comparison.v1, docs/compare-runs.md) and picks among the
// measured rows. Pure: nothing is measured, estimated in between, applied, stored or sent.
import Foundation

public struct RunRow: Equatable, Sendable, Identifiable {
    /// nil = limits off, the baseline.
    public var target: Int?
    public var runs: Int
    /// Means over the runs: tokens per second while writing and while reading a long prompt, and
    /// chip watts while writing.
    public var generation, prompt, chipWatts: Decimal
    /// Largest minus smallest run, where the file gives it.
    public var generationSpread, promptSpread, chipWattsSpread: Decimal?
    public var id: Int { target ?? -1 }
    public init(target: Int?, runs: Int, generation: Decimal, prompt: Decimal, chipWatts: Decimal,
                generationSpread: Decimal? = nil, promptSpread: Decimal? = nil, chipWattsSpread: Decimal? = nil) {
        self.target = target; self.runs = runs; self.generation = generation; self.prompt = prompt; self.chipWatts = chipWatts
        self.generationSpread = generationSpread; self.promptSpread = promptSpread; self.chipWattsSpread = chipWattsSpread
    }
}

public struct RunSet: Equatable, Sendable {
    public enum Source: String, Sendable { case example = "published-example", local = "local-summary" }
    /// What a target of 50 % is 50 % of. A number of one kind says nothing about the other.
    public enum TargetKind: String, Sendable, CaseIterable {
        case mac = "mac-gpu-calibrated-percent", windows = "windows-gpu-default-power-percent"
        public var title: String {
            self == .mac ? "GPU target, % of the Mac’s calibrated GPU power" : "GPU target, % of the graphics card’s default power limit"
        }
    }
    public let source: Source
    public let targetKind: TargetKind
    /// The person's own label. Never shown outside the page.
    public let cohort: String
    /// Limits off first, then from the highest target to the lowest.
    public let rows: [RunRow]
    public var baseline: RunRow { rows[0] }
    public var fewestRuns: Int { rows.map(\.runs).min() ?? 0 }

    init(source: Source, targetKind: TargetKind, cohort: String, rows: [RunRow]) {
        self.source = source; self.targetKind = targetKind; self.cohort = cohort
        self.rows = rows.sorted { ($0.target ?? .max) > ($1.target ?? .max) }
    }
}

// MARK: - reading a file

public struct RunFileProblem: Error, Equatable, Sendable {
    public let text: String
    public init(text: String) { self.text = text }
}

public enum RunFile {
    public static let schema = "perflimiter.comparison.v1"
    public static let scope = "chip-during-generation"
    public static let mostBytes = 1 << 20
    /// The baseline and every whole percent from 0 to 100.
    public static let mostRows = 102

    public static func read(_ data: Data) -> Result<RunSet, RunFileProblem> {
        do { return .success(try parse(data)) }
        catch let p as RunFileProblem { return .failure(p) }
        catch let p as StrictJSON.Problem { return .failure(RunFileProblem(text: p.text)) }
        catch { return .failure(RunFileProblem(text: "The file could not be read.")) }
    }

    private static func no(_ text: String) -> RunFileProblem { RunFileProblem(text: text) }

    private static func parse(_ data: Data) throws -> RunSet {
        guard data.count <= mostBytes else { throw no("The file is larger than 1 MB.") }
        guard case .object(let top) = try StrictJSON.parse(data) else { throw no("This is not a comparison file.") }
        guard case .string(let version)? = top["schema"] else { throw no("This is not a comparison file: “schema” is missing.") }
        guard version == schema else { throw no("This version cannot read “\(version.shown)”. It reads \(schema).") }
        try only(["schema", "source", "scope", "cohort", "targetKind", "rows"], in: top, of: "the file")
        guard case .string(let from)? = top["source"], let source = RunSet.Source(rawValue: from) else {
            throw no("“source” must be \(RunSet.Source.local.rawValue).")
        }
        guard case .string(let what)? = top["scope"], what == scope else {
            throw no("“scope” must be \(scope). Power of the whole Mac, the GPU alone or the battery is not the same thing.")
        }
        guard case .string(let cohort)? = top["cohort"], (1...64).contains(cohort.count),
              cohort.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0)) }) else {
            throw no("“cohort” must be a label of 1 to 64 letters, digits, dots, hyphens or underscores.")
        }
        var kind = RunSet.TargetKind.mac
        if let given = top["targetKind"] {
            guard case .string(let s) = given, let k = RunSet.TargetKind(rawValue: s) else {
                throw no("“targetKind” must be \(RunSet.TargetKind.allCases.map(\.rawValue).joined(separator: " or ")).")
            }
            kind = k
        } else if source == .local { throw no("“targetKind” is missing: it says what the GPU targets are a percentage of.") }

        guard case .array(let list)? = top["rows"], !list.isEmpty else { throw no("“rows” is missing or empty.") }
        guard list.count <= mostRows else { throw no("There are more than \(mostRows) rows.") }
        var rows: [RunRow] = []
        for (i, item) in list.enumerated() {
            let r = try row(item, number: i + 1)
            if rows.contains(where: { $0.target == r.target }) {
                throw no(r.target.map { "GPU \($0) % is there twice. One file holds one row for each target." } ?? "There are two baselines (gpuTargetPct null). One file holds exactly one.")
            }
            rows.append(r)
        }
        guard rows.contains(where: { $0.target == nil }) else { throw no("The baseline is missing: one row with gpuTargetPct null, measured with limits off.") }
        let set = RunSet(source: source, targetKind: kind, cohort: cohort, rows: rows)
        // The example's name comes with a claim about where it was measured, so it is not lent to other figures.
        if source == .example, set != RunExample.set { throw no("This says it is the published example, but its figures differ. Use local-summary for your own.") }
        return set
    }

    private static func row(_ item: StrictJSON, number n: Int) throws -> RunRow {
        guard case .object(let o) = item else { throw no("Row \(n) is not a row.") }
        try only(["gpuTargetPct", "runs", "decodeTps", "promptTps", "chipW", "decodeTpsSpread", "promptTpsSpread", "chipWSpread"], in: o, of: "row \(n)")
        func whole(_ key: String, _ range: ClosedRange<Int>) throws -> Int {
            guard case .number(let d, true)? = o[key], d >= Decimal(range.lowerBound), d <= Decimal(range.upperBound) else {
                throw no("Row \(n): “\(key)” must be a whole number from \(range.lowerBound) to \(range.upperBound).")
            }
            return NSDecimalNumber(decimal: d).intValue
        }
        func positive(_ key: String) throws -> Decimal {
            guard case .number(let d, _)? = o[key], d >= least, d <= most else { throw no("Row \(n): “\(key)” must be a number above zero.") }
            return d
        }
        func spread(_ key: String) throws -> Decimal? {
            guard let v = o[key] else { return nil }
            guard case .number(let d, _) = v, d >= 0, d <= most else { throw no("Row \(n): “\(key)” must be zero or more, or left out.") }
            return d
        }
        let target: Int?
        switch o["gpuTargetPct"] {
        case nil: throw no("Row \(n): “gpuTargetPct” is missing. It is null for limits off.")
        case .null?: target = nil
        default: target = try whole("gpuTargetPct", 0...100)
        }
        return RunRow(target: target, runs: try whole("runs", 1...1_000_000), generation: try positive("decodeTps"),
                      prompt: try positive("promptTps"), chipWatts: try positive("chipW"),
                      generationSpread: try spread("decodeTpsSpread"), promptSpread: try spread("promptTpsSpread"), chipWattsSpread: try spread("chipWSpread"))
    }
    /// Far outside anything a computer reads or draws, and inside what stays exact.
    private static let least = Decimal(sign: .plus, exponent: -6, significand: 1), most = Decimal(1_000_000_000)

    /// A misspelt optional field would otherwise be lost without a word.
    private static func only(_ known: Set<String>, in o: [String: StrictJSON], of place: String) throws {
        if let odd = o.keys.filter({ !known.contains($0) }).min() { throw no("“\(odd.shown)” in \(place) is not part of this format.") }
    }

    /// shared/comparison/v1/template.json. It is refused until the zeros are replaced.
    public static let template = """
    {
      "schema": "perflimiter.comparison.v1",
      "source": "local-summary",
      "scope": "chip-during-generation",
      "targetKind": "mac-gpu-calibrated-percent",
      "cohort": "my-comparison-1",
      "rows": [
        {"gpuTargetPct": null, "runs": 0, "decodeTps": 0, "promptTps": 0, "chipW": 0},
        {"gpuTargetPct": 50,   "runs": 0, "decodeTps": 0, "promptTps": 0, "chipW": 0}
      ]
    }

    """
}

/// The "Local LLM" table of docs/benchmarks.md; the same figures as shared/comparison/v1/example.json.
public enum RunExample {
    public static let set: RunSet = {
        func d(_ s: String) -> Decimal { Decimal(string: s, locale: Locale(identifier: "en_US_POSIX"))! }
        return RunSet(source: .example, targetKind: .mac, cohort: "m4max-48gb-ac-example", rows: [
            RunRow(target: nil, runs: 2, generation: d("138.7"), prompt: d("1576"), chipWatts: d("86.0")),
            RunRow(target: 50, runs: 2, generation: d("136.7"), prompt: d("1391"), chipWatts: d("81.7")),
            RunRow(target: 30, runs: 2, generation: d("132.9"), prompt: d("1132"), chipWatts: d("66.2")),
            RunRow(target: 10, runs: 2, generation: d("82.4"), prompt: d("556"), chipWatts: d("32.1")),
        ])
    }()
    public static let context = "One M4 Max with 48 GB, plugged in · PerfLimiter 1.1.0 · Qwen4-35B-A3B, 4-bit MLX, served by oMLX · means of two runs per setting. Long prompts were tested separately. Your Mac and model will differ."
}

// MARK: - choosing

/// What the person needs, in whole percent of the speed with limits off.
public struct RunGoal: Equatable, Sendable {
    public static let range = 1...100
    public static let start = RunGoal()
    public var minGeneration = 95 { didSet { minGeneration = Self.kept(minGeneration) } }
    public var protectsPrompts = false
    public var minPrompt = 85 { didSet { minPrompt = Self.kept(minPrompt) } }
    public init(minGeneration: Int = 95, minPrompt: Int? = nil) {
        self.minGeneration = Self.kept(minGeneration)
        if let minPrompt { protectsPrompts = true; self.minPrompt = Self.kept(minPrompt) }
    }
    private static func kept(_ v: Int) -> Int { min(max(v, range.lowerBound), range.upperBound) }
}

public struct RunVerdict: Equatable, Sendable, Identifiable {
    public enum Reason: Equatable, Sendable { case chosen, higherPower, samePower, missesGeneration, missesPrompt, missesBoth }
    /// Against the baseline: is the difference larger than what the runs of one setting differ by?
    public enum Certainty: Equatable, Sendable { case unknown, withinSpread, clear }
    public let row: RunRow
    public let reason: Reason
    /// For showing only; the choice was made on the exact figures.
    public let generationKept, promptKept, powerRatio: Double
    /// Against the baseline; nil on the baseline itself.
    public let generationCertainty, promptCertainty, powerCertainty: Certainty?
    /// Decided on the exact figures, so the words need not guess it back from a rounded share.
    public let generationEnough, promptEnough: Bool
    /// It met the goal too, and its chip power is no further from the chosen one than the runs of one setting differ.
    /// False also where that is unknown: without spreads nothing is claimed.
    public let close: Bool
    public var id: Int { row.id }
}

public struct RunChoice: Equatable, Sendable {
    public let goal: RunGoal
    public let verdicts: [RunVerdict]
    /// Always there: the baseline keeps 100 % of itself.
    public let chosen: RunVerdict
    public var staysAsIs: Bool { chosen.row.target == nil }
    /// No measured target met the goal, as opposed to one that did and used no less power.
    public var onlyBaselineQualifies: Bool { !verdicts.contains { $0.row.target != nil && ($0.reason == .higherPower || $0.reason == .samePower || $0.reason == .chosen) } }
}

public enum RunSelection {
    /// The lowest measured chip power among the rows that meet the goal. Equal power goes to limits
    /// off, then to the least restrictive target. Nothing between two rows is ever guessed.
    public static func choose(from set: RunSet, goal: RunGoal) -> RunChoice {
        let base = set.baseline
        // value / base ≥ percent / 100, without dividing: exact, also when both sides are equal.
        func enough(_ value: Decimal, of whole: Decimal, _ percent: Int) -> Bool { value * 100 >= whole * Decimal(percent) }
        func generationOK(_ r: RunRow) -> Bool { enough(r.generation, of: base.generation, goal.minGeneration) }
        func promptOK(_ r: RunRow) -> Bool { !goal.protectsPrompts || enough(r.prompt, of: base.prompt, goal.minPrompt) }
        var best = base                                                  // rows run from no limit to the tightest
        for r in set.rows where generationOK(r) && promptOK(r) && r.chipWatts < best.chipWatts { best = r }

        func ratio(_ a: Decimal, _ b: Decimal) -> Double { NSDecimalNumber(decimal: a).doubleValue / NSDecimalNumber(decimal: b).doubleValue }
        func apart(_ r: RunRow, _ other: RunRow, _ value: KeyPath<RunRow, Decimal>, _ spread: KeyPath<RunRow, Decimal?>) -> RunVerdict.Certainty {
            // One run has no spread, whatever the file says.
            guard r.runs > 1, other.runs > 1, let a = r[keyPath: spread], let b = other[keyPath: spread] else { return .unknown }
            let difference = r[keyPath: value] - other[keyPath: value]
            return (difference < 0 ? -difference : difference) <= max(a, b) ? .withinSpread : .clear
        }
        func certainty(_ r: RunRow, _ value: KeyPath<RunRow, Decimal>, _ spread: KeyPath<RunRow, Decimal?>) -> RunVerdict.Certainty? {
            r.target == nil ? nil : apart(r, base, value, spread)
        }
        let verdicts = set.rows.map { r -> RunVerdict in
            let reason: RunVerdict.Reason = switch (generationOK(r), promptOK(r)) {
            case (false, false): .missesBoth
            case (false, true): .missesGeneration
            case (true, false): .missesPrompt
            case (true, true): r.target == best.target ? .chosen : r.chipWatts == best.chipWatts ? .samePower : .higherPower
            }
            return RunVerdict(row: r, reason: reason, generationKept: ratio(r.generation, base.generation), promptKept: ratio(r.prompt, base.prompt),
                              powerRatio: ratio(r.chipWatts, base.chipWatts), generationCertainty: certainty(r, \.generation, \.generationSpread),
                              promptCertainty: certainty(r, \.prompt, \.promptSpread), powerCertainty: certainty(r, \.chipWatts, \.chipWattsSpread),
                              generationEnough: generationOK(r), promptEnough: promptOK(r),
                              close: reason == .higherPower && apart(r, best, \.chipWatts, \.chipWattsSpread) == .withinSpread)
        }
        return RunChoice(goal: goal, verdicts: verdicts, chosen: verdicts.first { $0.reason == .chosen }!)
    }
}

// MARK: - words

public enum RunWords {
    public static func target(_ t: Int?) -> String { t.map { "GPU \($0) %" } ?? "Limits off" }
    public static func percent(_ ratio: Double) -> String { String.localizedStringWithFormat("%.1f %%", ratio * 100) }
    /// "Kept" is rounded only here. When rounding would hide a miss or a difference, more digits are shown.
    /// `enough` is the decision made on the exact figures. A share that meets the minimum exactly can come out a hair below it
    /// as a Double, and would then be shown with digits nobody needs.
    public static func kept(_ ratio: Double, minimum: Int?, enough: Bool? = nil) -> String {
        guard let minimum else { return percent(ratio) }
        let enough = enough ?? (ratio >= Double(minimum) / 100)
        for d in 1...4 {
            let p = pow(10, Double(d)), shown = (ratio * 100 * p).rounded() / p
            if (shown >= Double(minimum)) == enough { return String.localizedStringWithFormat("%.\(d)f %%", shown) }
        }
        return enough ? percent(Double(minimum) / 100) : "just under \(minimum) %"
    }
    public static func keptGeneration(_ v: RunVerdict, _ goal: RunGoal) -> String { kept(v.generationKept, minimum: goal.minGeneration, enough: v.generationEnough) }
    public static func keptPrompt(_ v: RunVerdict, _ goal: RunGoal) -> String {
        kept(v.promptKept, minimum: goal.protectsPrompts ? goal.minPrompt : nil, enough: v.promptEnough)
    }
    public static func number(_ d: Decimal, digits: Int) -> String { String.localizedStringWithFormat("%.\(digits)f", NSDecimalNumber(decimal: d).doubleValue) }

    public static func reason(_ r: RunVerdict.Reason, in c: RunChoice) -> String {
        switch r {
        case .chosen: c.onlyBaselineQualifies ? "The only one that meets your goal" : "Lowest chip power that meets your goal"
        case .higherPower: "Meets your goal, more chip power"
        case .samePower: "Meets your goal, same chip power, tighter limit"
        case .missesGeneration: "Generation too slow"
        case .missesPrompt: "Long prompts too slow"
        case .missesBoth: "Both too slow"
        }
    }

    /// The same for one row, which also says when the chosen one is not clearly better.
    public static func reason(_ v: RunVerdict, in c: RunChoice) -> String { reason(v.reason, in: c) + (v.close ? ", uncertain" : "") }

    public static func headline(_ c: RunChoice) -> String {
        c.staysAsIs ? "Keep current defaults for this goal." : "\(target(c.chosen.row.target)) used the least chip power that met your goal."
    }

    /// What it cost, always for both speeds.
    public static func detail(_ c: RunChoice, baseline: RunRow) -> String {
        if c.staysAsIs {
            return c.onlyBaselineQualifies ? "No measured GPU target kept the speed you asked for." : "The GPU targets that kept the speed used no less chip power than limits off." + closeCall(c)
        }
        let v = c.chosen
        return "\(number(v.row.chipWatts, digits: 1)) W during generation, against \(number(baseline.chipWatts, digits: 1)) W with limits off. "
            + "Generation kept \(keptGeneration(v, c.goal)) of its speed, long prompts \(keptPrompt(v, c.goal))." + closeCall(c)
    }

    /// Names the measured targets that met the goal and are too close to the chosen one to tell which uses less.
    static func closeCall(_ c: RunChoice) -> String {
        let near = c.verdicts.filter { $0.close && $0.row.target != nil }.map { target($0.row.target) }
        guard !near.isEmpty else { return "" }
        let who = near.count > 3 ? "\(near.count) other targets" : near.joined(separator: " and ")
        return " \(who) also met your goal, with a difference in chip power no larger than the runs differ among themselves. Which uses less is uncertain."
    }

    /// How far the figures can be trusted. Never empty.
    public static func trust(_ set: RunSet, _ c: RunChoice) -> [String] {
        var out: [String] = []
        let v = c.chosen, all = c.verdicts.filter { $0.row.target != nil }
        if all.isEmpty { out.append("Only limits off was measured, so there is nothing to choose between.") }
        else if all.contains(where: { $0.powerCertainty == .unknown || $0.generationCertainty == .unknown || $0.promptCertainty == .unknown }) { out.append("Run-to-run variation unknown.") }
        if v.powerCertainty == .withinSpread { out.append("The difference in chip power to limits off is no larger than the runs differ among themselves, so it is uncertain.") }
        if set.fewestRuns < 5 { out.append("\(set.fewestRuns == 1 ? "One run" : "Means of \(set.fewestRuns) runs") for a setting: good for exploring, not enough to rely on.") }
        out.append("Chip power during generation says nothing about battery time, the whole Mac, or how long a job takes from start to end.")
        return out
    }

    private static func mark(_ c: RunVerdict.Certainty?) -> String { c == .withinSpread ? ", uncertain" : "" }

    /// For pasting elsewhere. No label, model, file name, path or context: only the goal and the figures.
    public static func copy(_ set: RunSet, _ c: RunChoice) -> String {
        var lines = ["PerfLimiter, Compare runs (\(set.source == .example ? "published M4 Max example" : "own measurements"))",
                     "Goal: keep at least \(c.goal.minGeneration) % of generation speed" + (c.goal.protectsPrompts ? " and \(c.goal.minPrompt) % of long-prompt speed" : ""),
                     headline(c) + " " + detail(c, baseline: set.baseline), "",
                     ["Target", "Generation tok/s", "Long prompt tok/s", "Chip W while generating", "Runs", "Result"].joined(separator: "\t")]
        for v in c.verdicts {
            lines.append([target(v.row.target), "\(number(v.row.generation, digits: 1)) (\(keptGeneration(v, c.goal))\(mark(v.generationCertainty)))",
                          "\(number(v.row.prompt, digits: 0)) (\(keptPrompt(v, c.goal))\(mark(v.promptCertainty)))",
                          number(v.row.chipWatts, digits: 1), "\(v.row.runs)", reason(v, in: c)].joined(separator: "\t"))
        }
        return (lines + ["", set.targetKind.title + "."] + trust(set, c)).joined(separator: "\n") + "\n"
    }
}
