// LocalAI.swift: prompt processing and generation of a local model at GPU 30, 50 and 80 % beside
// no limit. The figures are ones somebody measured: typed in, taken from a results file of
// scripts/llm-benchmark.py, or the published ones. No prompt and no model is read.
import Foundation

public struct AIRow: Codable, Equatable, Sendable, Identifiable {
    public enum Source: String, Codable, Sendable, CaseIterable {
        case entered, imported, published
        public var title: String { self == .entered ? "Typed in" : self == .imported ? "From a results file" : "Published, another Mac" }
    }
    public var id: UUID
    /// A name only, to keep figures of different models apart.
    public var model: String
    public var gpu: Int
    /// Tokens per second while the prompt is read, and while the answer is written.
    public var prompt: Double?
    public var generation: Double?
    public var chipWatts: Double?
    public var source: Source
    public init(id: UUID = UUID(), model: String, gpu: Int, prompt: Double? = nil, generation: Double? = nil, chipWatts: Double? = nil, source: Source = .entered) {
        self.id = id; self.model = model; self.gpu = gpu; self.prompt = prompt; self.generation = generation
        self.chipWatts = chipWatts; self.source = source
    }
}

/// One figure at one level: the median of its runs, and what is left of it compared with no limit.
public struct AIFigure: Equatable, Sendable {
    public var value: Double
    public var runs: Int
    /// nil when there is no figure without a limit to compare with.
    public var kept: Double?
}

public struct AILine: Equatable, Sendable, Identifiable {
    public var gpu: Int
    public var prompt: AIFigure?
    public var generation: AIFigure?
    /// Generated tokens per joule of chip energy.
    public var tokensPerJoule: AIFigure?
    public var id: Int { gpu }
}

/// Figures are only compared within one model and one way of measuring.
public struct AISet: Hashable, Sendable {
    public var model: String
    public var source: AIRow.Source
    public init(model: String, source: AIRow.Source) { self.model = model; self.source = source }
}

extension NumberEntry {
    /// "1,576" may be 1576 or 1.576. "0,125" and "40,5" can only be decimals.
    public static func unclearComma(_ text: String) -> Bool {
        let p = text.trimmingCharacters(in: .whitespaces).split(separator: ",", omittingEmptySubsequences: false)
        guard p.count == 2, (1...3).contains(p[0].count), p[1].count == 3, p[0].first != "0" else { return false }
        return p.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }
    public static let commaQuestion = "A comma before three digits can mean thousands or a decimal. Leave it out, or write a point for a decimal."
}

public enum LocalAI {
    public static let levels = [100, 80, 50, 30]
    public static let warning = "A GPU cap counts for the whole Mac: every other app that uses the GPU is slowed too."

    public static func sets(_ rows: [AIRow]) -> [AISet] {
        rows.map { AISet(model: $0.model, source: $0.source) }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    public static func lines(_ rows: [AIRow], of set: AISet) -> [AILine] {
        let mine = rows.filter { $0.model == set.model && $0.source == set.source }
        func median(_ gpu: Int, _ value: (AIRow) -> Double?) -> (Double, Int)? {
            let v = mine.filter { $0.gpu == gpu }.compactMap(value).filter { $0.isFinite && $0 > 0 }.sorted()
            guard !v.isEmpty else { return nil }
            return (v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2, v.count)
        }
        func figure(_ gpu: Int, _ value: @escaping (AIRow) -> Double?) -> AIFigure? {
            median(gpu, value).map { m, n in AIFigure(value: m, runs: n, kept: gpu == 100 ? nil : median(100, value).map { m / $0.0 }) }
        }
        return levels.map { gpu in
            AILine(gpu: gpu, prompt: figure(gpu, \.prompt), generation: figure(gpu, \.generation),
                   tokensPerJoule: figure(gpu) { r in r.generation.flatMap { g in r.chipWatts.flatMap { $0 > 0 ? g / $0 : nil } } })
        }
    }

    /// The rows of a `llm.jsonl` written by scripts/llm-benchmark.py. Only the model's name, the
    /// level, the two speeds and the chip power are taken. Lines that are something else are skipped.
    public static func rows(fromResults data: Data) -> [AIRow] {
        guard data.count <= 1_000_000 else { return [] }
        return data.split(separator: UInt8(ascii: "\n")).compactMap { line in
            guard let o = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any], o["kind"] as? String == "llm",
                  let model = o["model"] as? String, !model.isEmpty, let level = o["level"] as? String,
                  let gpu = level == "default" ? 100 : Int(level), (0...100).contains(gpu) else { return nil }
            func positive(_ key: String) -> Double? { (o[key] as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }
            // The long prompt's speed: the short one is mostly the wait for the first word.
            let prompt = positive("long_prefill_tok_per_s"), generation = positive("tok_per_s")
            guard prompt != nil || generation != nil else { return nil }
            return AIRow(model: String(model.prefix(80)), gpu: gpu, prompt: prompt, generation: generation, chipWatts: positive("chip_w"), source: .imported)
        }
    }

    /// The table in docs/benchmarks.md, "Local LLM: real inference" (M4 Max, PerfLimiter 1.1.0).
    public static let published: [AIRow] = [(100, 1576.0, 138.7, 86.0), (50, 1391, 136.7, 81.7), (30, 1132, 132.9, 66.2)].map {
        AIRow(model: publishedModel, gpu: $0.0, prompt: $0.1, generation: $0.2, chipWatts: $0.3, source: .published)
    }
    public static let publishedModel = "Qwen4-35B-A3B 4-bit"
    public static let publishedNote = "Measured on one M4 Max with PerfLimiter 1.1.0 (docs/benchmarks.md). This model drew about 33 W on the GPU, so a 50 % cap (35 W) hardly applied. Your Mac and model will differ."
}
