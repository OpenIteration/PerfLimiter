// ModelFit.swift: will a language model fit in the memory the GPU may use? Pure arithmetic.
import Foundation

/// Rough size of a language model in memory. Estimates only: the real need depends on the model.
public enum ModelFit {
    /// Usual size of the quantised files, in bits per parameter, for a nominal 4, 5, 6, 8 or 16 bits.
    static func realBits(_ bits: Int) -> Double { switch bits { case ...3: 3.5; case 4: 4.8; case 5: 5.7; case 6: 6.6; case 8: 8.5; default: Double(bits) } }
    public static func weightsGB(billions: Double, bits: Int) -> Double { billions * 1e9 * realBits(bits) / 8 / 1_073_741_824 }
    /// The conversation memory: about 0.13 MB per token for an 8-billion model, growing slower than the model.
    public static func contextGB(billions: Double, tokens: Int) -> Double { 0.128 * pow(max(billions, 0.5) / 8, 0.45) * Double(tokens) / 1024 }
    /// The conversation memory of a usual (dense) model, from its own numbers: one key and one value for every
    /// layer, head and token. Sliding windows and shared caches need less; pictures and several chats need more.
    public static func contextGB(layers: Int, kvHeads: Int, headWidth: Int, tokens: Int, bytes: Double = 2, chats: Int = 1) -> Double {
        2 * Double(layers) * Double(kvHeads) * Double(headWidth) * Double(tokens) * bytes * Double(chats) / 1_073_741_824
    }
    public enum Verdict: Sendable, Equatable { case likely, tight, tooBig }
    /// What the model may need, from … to …: a measured file is certain, a guessed one isn't, and the conversation least of all.
    public static func span(weightsGB w: Double, measured: Bool, contextGB c: Double, exactContext: Bool) -> ClosedRange<Double> {
        (w * (measured ? 1 : 0.9) + c * (exactContext ? 1 : 0.6) + 0.5)...(w * (measured ? 1.03 : 1.1) + c * (exactContext ? 1.05 : 1.6) + 1.5)
    }
    public static func verdict(_ need: ClosedRange<Double>, limitGB: Double) -> Verdict { need.upperBound <= limitGB ? .likely : need.lowerBound <= limitGB ? .tight : .tooBig }

    /// Weights, conversation and 1 GB of working space.
    public static func needGB(weightsGB: Double, billions: Double, tokens: Int) -> Double { weightsGB + contextGB(billions: billions, tokens: tokens) + 1 }
    /// `bytes` for each number of the conversation memory and `chats` at once, as in the verdict; 0 when nothing fits.
    public static func largestBillions(limitGB: Double, bits: Int, tokens: Int, bytes: Double = 2, chats: Int = 1) -> Int {
        let scale: Double = bytes / 2 * Double(max(chats, 1))
        var best = 0
        for b in 1...2000 {
            let context: Double = contextGB(billions: Double(b), tokens: tokens) * scale
            let n = span(weightsGB: weightsGB(billions: Double(b), bits: bits), measured: false, contextGB: context, exactContext: false)
            if verdict(n, limitGB: limitGB) == .likely { best = b }          // what is suggested must not turn out to be tight
        }
        return best
    }
    /// The sentence for it, or nothing when no size fits.
    public static func smallerModel(limitGB: Double, bits: Int, tokens: Int, bytes: Double, chats: Int) -> String {
        let most = largestBillions(limitGB: limitGB, bits: bits, tokens: tokens, bytes: bytes, chats: chats)
        return most > 0 ? " At this precision about \(most) billion would fit." : ""
    }

    /// Lengths of conversation that can be asked about.
    public static let contextTokens = 512...1_048_576

    public enum Answer: Sendable, Equatable { case likely, tight, tooBig, unknown(String) }
    public struct Assessment: Sendable, Equatable {
        public var answer: Answer
        /// GB, from … to …; nil when the answer is unknown.
        public var needGB: ClosedRange<Double>?
    }

    /// The verdict, or "unknown" with the reason when something needed for it is missing: nothing
    /// is guessed from a blank. `weightsGB` is a measured file or folder; without it `billions` is used.
    public static func assess(weightsGB measured: Double?, billions: Double?, bits: Int, shape: ModelShape?, tokens: Int,
                              limitGB: Double?, bytes: Double = 2, chats: Int = 1) -> Assessment {
        func unknown(_ why: String) -> Assessment { Assessment(answer: .unknown(why), needGB: nil) }
        func real(_ v: Double?) -> Double? { v.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }
        guard let limit = real(limitGB) else { return unknown("How much memory the GPU may use could not be read.") }
        guard contextTokens.contains(tokens) else {
            return unknown("Choose a conversation length from \(contextTokens.lowerBound) to \(contextTokens.upperBound) tokens.")
        }
        if let most = shape?.contextLimit, tokens > most { return unknown("The model says it holds at most \(most) tokens.") }
        let size = real(billions)
        guard let weights = real(measured) ?? size.map({ weightsGB(billions: $0, bits: bits) }) else {
            return unknown("The size of the model is not known.")
        }
        let context: Double
        // Without the model's own numbers, the estimate is for one chat at 16 bits and is scaled.
        if let shape { context = contextGB(layers: shape.layers, kvHeads: shape.kvHeads, headWidth: shape.headWidth, tokens: tokens, bytes: bytes, chats: chats) }
        else if let size { context = contextGB(billions: size, tokens: tokens) * bytes / 2 * Double(max(chats, 1)) }
        else { return unknown("How much the conversation needs is not known: give the model's size or its settings file.") }
        let need = span(weightsGB: weights, measured: real(measured) != nil, contextGB: context, exactContext: shape != nil)
        let answer: Answer = switch verdict(need, limitGB: limit) { case .likely: .likely; case .tight: .tight; case .tooBig: .tooBig }
        return Assessment(answer: answer, needGB: need)
    }
}

/// The numbers of a model that decide its conversation memory, from its `config.json`.
/// Only numbers are read: nothing in the file is run, stored or sent.
public struct ModelShape: Sendable, Equatable {
    public var layers, kvHeads, headWidth: Int
    public var contextLimit: Int?
    public init(layers: Int, kvHeads: Int, headWidth: Int, contextLimit: Int? = nil) {
        self.layers = layers; self.kvHeads = kvHeads; self.headWidth = headWidth; self.contextLimit = contextLimit
    }
    /// nil when the file is too large, is not JSON or lacks a number that is needed.
    public init?(configJSON data: Data) {
        guard data.count <= 1_000_000, let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let d = top["text_config"] as? [String: Any] ?? top              // models that also see pictures
        func int(_ key: String, _ range: ClosedRange<Int>) -> Int? { (d[key] as? Int).flatMap { range.contains($0) ? $0 : nil } }
        guard let layers = int("num_hidden_layers", 1...2_000), let heads = int("num_attention_heads", 1...2_000) else { return nil }
        guard let width = int("head_dim", 1...65_536) ?? int("hidden_size", heads...1_000_000).map({ $0 / heads }) else { return nil }
        self.init(layers: layers, kvHeads: int("num_key_value_heads", 1...heads) ?? heads, headWidth: width,
                  contextLimit: int("max_position_embeddings", 1...100_000_000))
    }
}
