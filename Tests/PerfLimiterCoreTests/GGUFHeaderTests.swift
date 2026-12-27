// The GGUF header reader, on headers built here. No model file is needed.
import Testing
import Foundation
@testable import PerfLimiterCore

private struct Header {
    var pairs: [Data] = []
    static func little(_ v: UInt64, _ n: Int) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) }) }
    static func text(_ s: String) -> Data { little(UInt64(s.utf8.count), 8) + Data(s.utf8) }
    mutating func add(_ key: String, type: UInt64, _ value: Data) { pairs.append(Self.text(key) + Self.little(type, 4) + value) }
    mutating func number(_ key: String, _ v: UInt64) { add(key, type: 4, Self.little(v, 4)) }
    func data(version: UInt64 = 3, count: Int? = nil) -> Data {
        pairs.reduce(Data("GGUF".utf8) + Self.little(version, 4) + Self.little(1, 8) + Self.little(UInt64(count ?? pairs.count), 8), +)
    }
}

private func model(heads: UInt64 = 32, key: UInt64? = nil) -> Header {
    var h = Header()
    h.add("general.architecture", type: 8, Header.text("llama"))
    h.add("general.name", type: 8, Header.text("A model"))
    h.number("llama.block_count", 32)
    h.number("llama.context_length", 131_072)
    h.number("llama.embedding_length", 4_096)
    h.number("llama.attention.head_count", heads)
    h.number("llama.attention.head_count_kv", 8)
    if let k = key { h.number("llama.attention.key_length", k) }
    return h
}

@Suite struct GGUFHeaders {
    @Test func theNumbersThatDecideTheMemory() {
        #expect(GGUFHeader.shape(model().data()) == ModelShape(layers: 32, kvHeads: 8, headWidth: 128, contextLimit: 131_072))
        #expect(GGUFHeader.shape(model(key: 256).data(version: 2))?.headWidth == 256)
    }
    @Test func listsBeforeAndAfterArePassedOver() {
        var h = Header()
        h.add("tokenizer.ggml.tokens", type: 9, Header.little(8, 4) + Header.little(2, 8) + Header.text("a") + Header.text("bb"))
        h.add("tokenizer.ggml.scores", type: 9, Header.little(6, 4) + Header.little(2, 8) + Data(repeating: 0, count: 8))
        h.pairs += model().pairs
        #expect(GGUFHeader.shape(h.data())?.layers == 32)
    }
    @Test func aCutOffListStillLeavesWhatCameBefore() {
        var h = model()
        h.add("tokenizer.ggml.tokens", type: 9, Header.little(8, 4) + Header.little(50_000, 8) + Header.text("a"))
        #expect(GGUFHeader.shape(h.data())?.layers == 32)
    }
    @Test func rubbishIsRefused() {
        #expect(GGUFHeader.shape(Data("not a model".utf8)) == nil)
        #expect(GGUFHeader.shape(model().data(version: 1)) == nil)
        #expect(GGUFHeader.shape(Data(model().data().prefix(60))) == nil)
        var huge = Header()
        huge.pairs = [Header.little(.max, 8)]                                  // a key longer than the file
        #expect(GGUFHeader.shape(huge.data()) == nil)
        var bad = Header()
        bad.add("x", type: 9, Header.little(4, 4) + Header.little(1 << 40, 8))  // a list that cannot be there
        #expect(GGUFHeader.shape(bad.data()) == nil)
        #expect(GGUFHeader.shape(model(heads: 0).data()) == nil)
        #expect(GGUFHeader.shape(model().data(count: 1_000_000)) == nil)
    }
    @Test func aFileOrTheSettingsBesideIt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pl-test-shape-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let gguf = dir.appendingPathComponent("m.gguf")
        try model().data().write(to: gguf)
        #expect(ModelShape.read(gguf)?.kvHeads == 8)
        #expect(ModelShape.read(dir) == nil)
        try Data(#"{"num_hidden_layers":4,"num_attention_heads":8,"hidden_size":512}"#.utf8).write(to: dir.appendingPathComponent("config.json"))
        #expect(ModelShape.read(dir)?.headWidth == 64)
        #expect(ModelShape.read(dir.appendingPathComponent("weights.safetensors"))?.layers == 4)
    }
}

@Suite struct SeveralChats {
    @Test func moreChatsAndSmallerNumbersChangeTheNeed() throws {
        let shape = ModelShape(layers: 32, kvHeads: 8, headWidth: 128)
        func need(chats: Int, bytes: Double) throws -> Double {
            try #require(ModelFit.assess(weightsGB: 5, billions: nil, bits: 4, shape: shape, tokens: 32_768, limitGB: 36, bytes: bytes, chats: chats).needGB).lowerBound
        }
        #expect(try need(chats: 4, bytes: 2) - need(chats: 1, bytes: 2) == 12)      // 4 GiB each
        #expect(try need(chats: 1, bytes: 2) - need(chats: 1, bytes: 1) == 2)
    }
}
