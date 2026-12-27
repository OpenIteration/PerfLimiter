// ModelFiles.swift: how large a chosen model is on disk. Files are only measured, never opened.
//
// Large models are often split: name-00001-of-00005.gguf. Picking one part means the whole model,
// and with a part missing there is no size to judge.
import Foundation

public enum ModelFiles {
    public struct Measure: Equatable, Sendable {
        public var bytes: Int64
        /// Parts of a split model that are not there. Then `bytes` is not the model's size.
        public var missing: Int
    }
    static let weights = ["safetensors", "gguf", "bin", "npz"]

    /// The names of every part of the split model `name` belongs to; nil when it is not a part.
    public static func parts(of name: String) -> [String]? {
        let ns = name as NSString, ext = ns.pathExtension, stem = ns.deletingPathExtension
        guard weights.contains(ext.lowercased()), let of = stem.range(of: "-of-", options: .backwards) else { return nil }
        let total = stem[of.upperBound...], head = stem[..<of.lowerBound]
        guard (2...6).contains(total.count), let dash = head.lastIndex(of: "-") else { return nil }
        let index = head[head.index(after: dash)...], base = head[..<dash]
        let digits = { (s: Substring) in s.allSatisfy { $0.isASCII && $0.isNumber } }
        guard index.count == total.count, digits(index), digits(total), let n = Int(total), (1...10_000).contains(n) else { return nil }
        return (1...n).map { String(format: "%@-%0*d-of-%@.%@", String(base), total.count, $0, String(total), ext) }
    }

    /// A file (with its other parts) or a folder of weights.
    public static func measure(_ url: URL) -> Measure {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
        func size(_ u: URL) -> Int64? { (try? u.resolvingSymlinksInPath().resourceValues(forKeys: keys))?.fileSize.map(Int64.init) }
        var files: [URL] = []
        let folder = url.resolvingSymlinksInPath()             // a link to a folder is that folder
        if (try? folder.resourceValues(forKeys: keys))?.isDirectory == true {
            for case let f as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) ?? .init() where weights.contains(f.pathExtension.lowercased()) { files.append(f) }
        } else { files = [url] }
        var wanted: [String: (url: URL, isPart: Bool)] = [:]
        for f in files {
            let dir = f.deletingLastPathComponent(), split = parts(of: f.lastPathComponent)
            for name in split ?? [f.lastPathComponent] { let u = dir.appendingPathComponent(name); wanted[u.path] = (u, split != nil) }
        }
        var out = Measure(bytes: 0, missing: 0)
        for w in wanted.values { if let s = size(w.url) { out.bytes += s } else if w.isPart { out.missing += 1 } }
        return out
    }
}
