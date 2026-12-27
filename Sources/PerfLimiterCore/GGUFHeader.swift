// GGUFHeader.swift: the few numbers at the start of a GGUF model file that decide its
// conversation memory. Only the header is parsed, every length is checked against what was read,
// and nothing in the file is run, stored or sent.
import Foundation

public enum GGUFHeader {
    /// How much of a file is read at most. The model's numbers come before its word list.
    public static let mostBytes = 8 * 1024 * 1024

    /// nil when this is not a GGUF header this can read, or a needed number is not in the part read.
    public static func shape(_ data: Data) -> ModelShape? {
        var r = Reader(data: data)
        guard r.bytes(4) == Data("GGUF".utf8), let version = r.uint(4), version == 2 || version == 3,
              r.uint(8) != nil, let pairs = r.uint(8), pairs <= 100_000 else { return nil }
        var architecture: String?
        var numbers: [String: Int] = [:]
        for _ in 0..<pairs {
            guard let key = r.string(), let type = r.uint(4) else { break }
            if key == "general.architecture", type == 8 { guard let s = r.string() else { break }; architecture = s; continue }
            if let width = Reader.widths[type], !(type == 6 || type == 7 || type == 12) {
                guard let v = r.uint(width) else { break }
                if v <= 100_000_000 { numbers[key] = Int(v) }          // negative numbers read as huge ones and are left out
            } else if !r.skip(type: type) { break }
        }
        guard let a = architecture else { return nil }
        func number(_ name: String, _ range: ClosedRange<Int>) -> Int? { numbers["\(a).\(name)"].flatMap { range.contains($0) ? $0 : nil } }
        guard let layers = number("block_count", 1...2_000), let heads = number("attention.head_count", 1...2_000) else { return nil }
        guard let width = number("attention.key_length", 1...65_536) ?? number("embedding_length", heads...1_000_000).map({ $0 / heads }) else { return nil }
        return ModelShape(layers: layers, kvHeads: number("attention.head_count_kv", 1...heads) ?? heads, headWidth: width,
                          contextLimit: number("context_length", 1...100_000_000))
    }

    private struct Reader {
        let data: Data
        var at = 0
        /// Bytes of each fixed-size value type (GGUF's numbering).
        static let widths: [UInt64: Int] = [0: 1, 1: 1, 2: 2, 3: 2, 4: 4, 5: 4, 6: 4, 7: 1, 10: 8, 11: 8, 12: 8]

        mutating func bytes(_ n: Int) -> Data? {
            guard n >= 0, n <= data.count - at else { return nil }
            defer { at += n }
            return data.subdata(in: data.startIndex + at ..< data.startIndex + at + n)
        }
        /// Little-endian, up to 8 bytes.
        mutating func uint(_ n: Int) -> UInt64? { bytes(n).map { $0.reversed().reduce(0) { $0 << 8 | UInt64($1) } } }
        mutating func length() -> Int? { uint(8).flatMap { $0 <= UInt64(data.count) ? Int($0) : nil } }
        mutating func string() -> String? { length().flatMap { bytes($0) }.map { String(decoding: $0, as: UTF8.self) } }
        /// Pass over a value of `type`; false when it does not fit or is not known.
        mutating func skip(type: UInt64) -> Bool {
            if let w = Self.widths[type] { return bytes(w) != nil }
            if type == 8 { return length().flatMap { bytes($0) } != nil }
            guard type == 9, let element = uint(4), let count = length() else { return false }
            if let w = Self.widths[element] { return count <= (data.count - at) / w && bytes(count * w) != nil }
            guard element == 8 else { return false }                  // lists of lists do not occur
            for _ in 0..<count where length().flatMap({ bytes($0) }) == nil { return false }
            return true
        }
    }
}

extension ModelShape {
    /// From a chosen `.gguf` file, or a model folder or file with a `config.json` beside it. Reads
    /// at most 8 MB of the header, or a settings file of at most 1 MB.
    public static func read(_ url: URL) -> ModelShape? {
        func head(_ u: URL, _ most: Int) -> Data? {
            guard let h = try? FileHandle(forReadingFrom: u) else { return nil }
            defer { try? h.close() }
            return try? h.read(upToCount: most)
        }
        let real = url.resolvingSymlinksInPath()
        if (try? real.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true, real.pathExtension.lowercased() == "gguf" || url.pathExtension.lowercased() == "gguf" {
            return head(real, GGUFHeader.mostBytes).flatMap(GGUFHeader.shape)
        }
        let folder = (try? real.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true ? real : url.deletingLastPathComponent()
        let config = folder.appendingPathComponent("config.json").resolvingSymlinksInPath()
        guard (try? config.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
        return head(config, 1_000_001).flatMap { ModelShape(configJSON: $0) }
    }
}
