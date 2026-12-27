// ResultImport.swift: results somebody else measured, read from a file they choose: local AI runs
// (this project's llm-benchmark.py rows, or an Ollama response) and PresentMon frame logs.
// Only numbers and the model or app name are kept. Prompts and answers in a file are never stored.
import Foundation

public struct ModelRun: Equatable, Sendable {
    public var model: String
    /// What differed between runs ("default", "50"); empty when the file does not say.
    public var setting: String
    public var run: Int
    public var promptTokens: Int?, promptSeconds: Double?
    public var generated: Int
    public var seconds: Double
    public var watts: Double?
    /// Which power reading `watts` is.
    public var sensor: String?

    public var joules: Double? { watts.map { $0 * seconds } }
    public var tokensPerSecond: Double { Double(generated) / seconds }
    public var tokensPerJoule: Double? { watts.map { Double(generated) / ($0 * seconds) } }
}

public struct FrameSummary: Equatable, Sendable {
    public var app: String
    public var frames: Int
    /// Milliseconds.
    public var median, p95, p99: Double
    public var averageFPS: Double
}

public enum ResultImport {
    public static let mostBytes = 50_000_000
    /// Fewer frames than this say little about the slow ones.
    public static let fewestFrames = 100

    // MARK: local AI

    public static func modelRuns(_ text: String) -> [ModelRun] {
        func run(_ o: [String: Any]) -> ModelRun? {
            func num(_ key: String) -> Double? { (o[key] as? NSNumber)?.doubleValue.usable }
            guard let model = o["model"] as? String, !model.isEmpty, model.count <= 200 else { return nil }
            if let n = num("eval_count"), let ns = num("eval_duration") {                  // Ollama: nanoseconds
                return ModelRun(model: model, setting: "", run: 1, promptTokens: num("prompt_eval_count").map(Int.init),
                                promptSeconds: num("prompt_eval_duration").map { $0 / 1e9 }, generated: Int(n), seconds: ns / 1e9)
            }
            guard let n = num("tokens"), let s = num("decode_s") else { return nil }       // llm-benchmark.py
            let chip = num("chip_w"), mac = num("mac_w")
            // Prompt speed comes from the script's long prompt, its test of prompt processing.
            return ModelRun(model: model, setting: (o["level"] as? String) ?? "", run: num("run").map(Int.init) ?? 1,
                            promptTokens: num("long_prompt_tokens").map(Int.init), promptSeconds: num("long_ttft_s"), generated: Int(n), seconds: s,
                            watts: chip ?? mac, sensor: chip != nil ? "chip power" : mac != nil ? "whole Mac power" : nil)
        }
        func object(_ s: String) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] }
        if let one = object(text) { return run(one).map { [$0] } ?? [] }
        return text.split(whereSeparator: \.isNewline).compactMap { object(String($0)).flatMap(run) }
    }

    /// Settings are only set against "default" for the same model and the same amount of work
    /// (prompt and answer lengths within 1 %).
    public static func modelLines(_ runs: [ModelRun]) -> [String] {
        var out: [String] = []
        func alike(_ a: Int, _ b: Int) -> Bool { abs(a - b) <= max(a, b) / 100 }
        for model in Set(runs.map(\.model)).sorted() {
            let mine = runs.filter { $0.model == model }
            let settings = Set(mine.map(\.setting)).sorted { $0 == "default" ? $1 != "default" : $1 != "default" && $0 < $1 }
            for setting in settings {
                let these = mine.filter { $0.setting == setting }
                func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }
                var line = model + (setting.isEmpty ? "" : ", \(setting)") + String(format: ": %.1f tokens/s", mean(these.map { $0.tokensPerSecond }) ?? 0)
                let prompt = these.compactMap { r in r.promptTokens.flatMap { n in r.promptSeconds.map { Double(n) / $0 } } }
                if let p = mean(prompt) { line += String(format: ", prompt %.0f tokens/s", p) }
                if let j = mean(these.compactMap { $0.tokensPerJoule }), let sensor = these.first?.sensor { line += String(format: ", %.2f tokens/J (%@)", j, sensor) }
                out.append(line + ", \(these.count) run\(these.count == 1 ? "" : "s")")
            }
            let base = mine.filter { $0.setting == "default" }
            for setting in settings where setting != "default" && !base.isEmpty {
                let these = mine.filter { $0.setting == setting }
                guard these.allSatisfy({ r in base.allSatisfy { alike($0.generated, r.generated) && alike($0.promptTokens ?? 0, r.promptTokens ?? 0) } }) else {
                    out.append("\(setting) against default: the runs did different amounts of work, so they are not compared."); continue
                }
                let pairs = (base + these).map { ComparisonRun(arm: $0.setting, pair: $0.run, seconds: $0.seconds, work: Double($0.generated), joules: $0.joules) }
                let r = Comparison.compare(pairs, baseline: "default", candidate: setting)
                switch r.verdict {
                case .inconclusive(let why): out.append("\(setting) against default: \(why)")
                case .noClearDifference: out.append("\(setting) against default: no clear difference in speed.")
                case .faster, .slower: out.append(String(format: "%@ against default: %.0f %% of its speed.", setting, (r.rate?.median ?? 0) * 100))
                }
            }
        }
        return out
    }

    // MARK: PresentMon

    /// The app with the most frames; nil without a frame-time column or with too few frames.
    public static func frames(_ csv: String) -> FrameSummary? {
        func cells(_ line: Substring) -> [String] {
            var out = [""], quoted = false
            for c in line {
                if c == "\"" { quoted.toggle() } else if c == ",", !quoted { out.append("") } else { out[out.count - 1].append(c) }
            }
            return out
        }
        var lines = csv.split(whereSeparator: \.isNewline)[...]
        guard let header = lines.popFirst() else { return nil }
        let names = cells(header).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        guard let time = ["msbetweenpresents", "frametime"].lazy.compactMap({ names.firstIndex(of: $0) }).first else { return nil }
        let app = names.firstIndex(of: "application")
        var byApp: [String: [Double]] = [:]
        for line in lines {
            let c = cells(line)
            guard c.count == names.count, let ms = Double(c[time]), ms > 0, ms < 60_000 else { continue }
            byApp[app.map { c[$0] } ?? "", default: []].append(ms)
        }
        guard let top = byApp.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }), top.value.count >= fewestFrames else { return nil }
        let v = top.value.sorted()
        func percentile(_ p: Double) -> Double { v[min(v.count - 1, max(0, Int((p * Double(v.count)).rounded(.up)) - 1))] }
        return FrameSummary(app: top.key, frames: v.count, median: percentile(0.5), p95: percentile(0.95), p99: percentile(0.99),
                            averageFPS: 1000 * Double(v.count) / v.reduce(0, +))
    }

    /// What a chosen file says, or why nothing could be read from it.
    public static func summary(_ data: Data) -> [String] {
        guard data.count <= mostBytes else { return ["That file is too large to read."] }
        let text = String(decoding: data, as: UTF8.self)
        if let f = frames(text) {
            return [String(format: "%@: %d frames, %.0f frames/s on average", f.app.isEmpty ? "Frame log" : f.app, f.frames, f.averageFPS),
                    String(format: "Frame time: median %.1f ms, 95 %% under %.1f ms, 99 %% under %.1f ms", f.median, f.p95, f.p99)]
        }
        let runs = modelRuns(text)
        return runs.isEmpty ? ["No results were found. A PresentMon log (at least \(fewestFrames) frames), llm-benchmark.py rows or an Ollama response can be read."] : modelLines(runs)
    }
}

private extension Double {
    /// Above zero and small enough for a whole number: a damaged file may hold any figure.
    var usable: Double? { self > 0 && self <= 1e15 ? self : nil }
}
