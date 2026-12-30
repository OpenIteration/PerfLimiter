// AssistantWire.swift: the lines PerfLimiter and DENBOX AI write to each other (docs/ASSISTANT_LINK.md in DENBOX AI). One JSON object on one
// line, through the pipe of the program PerfLimiter started itself. Pure: nothing is started here.
import Foundation

public enum AssistantOp: String, Sendable {
    case hello, pair, unpair, bye, status, models, recommend, search, details, download, resume, pause, discard, `import`, test, remove, chat, cancel, unload
    /// These run for as long as they need; the others answer soon.
    public var takesLong: Bool { [.download, .resume, .test, .chat, .import].contains(self) }
    /// Longest wait for the others, in seconds. What asks Hugging Face depends on the connection.
    public var patience: Double { switch self { case .recommend, .search, .details: return 90; case .models, .remove, .unload: return 60; default: return 20 } }
}

public struct AssistantFault: Error, Equatable, Sendable {
    public var text: String, code: String
    public init(_ text: String, code: String) { self.text = text; self.code = code }
}

public enum AssistantWire {
    public static let version = 1, mostRequest = 256 * 1024, mostAnswer = 4 << 20

    public static func request(_ id: String, _ op: AssistantOp, _ fields: [String: Any]) throws -> Data {
        var o = fields; o["v"] = version; o["id"] = id; o["op"] = op.rawValue
        guard JSONSerialization.isValidJSONObject(o) else { throw AssistantFault("The request could not be written.", code: "invalid") }
        let d = try JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]) + [0x0a]
        guard d.count <= mostRequest else { throw AssistantFault("The conversation is too long. Clear it and ask again.", code: "invalid") }
        return d
    }

    public enum Answer: Sendable { case event(Data), done(Data), fault(AssistantFault) }
    /// nil: not a line of this protocol. An `id` of nil belongs to the start of the program.
    public static func answer(_ line: Data) -> (id: String?, Answer)? {
        guard line.count <= mostAnswer, let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], o["v"] as? Int == version else { return nil }
        let id = o["id"] as? String
        func part(_ v: Any) -> Data? { JSONSerialization.isValidJSONObject(v) ? try? JSONSerialization.data(withJSONObject: v) : nil }
        if let e = o["event"] { return part(e).map { (id, .event($0)) } }
        if let e = o["ok"] { return part(e).map { (id, .done($0)) } }
        if let t = o["error"] as? String { return (id, .fault(AssistantFault(String(t.prefix(600)), code: o["code"] as? String ?? "failed"))) }
        return nil
    }
}

/// Collects what comes through a pipe into lines.
public struct AssistantLines: Sendable {
    private var rest = Data()
    public init() {}
    /// nil when a line is longer than any answer may be: the other side is not to be trusted any more.
    public mutating func take(_ d: Data) -> [Data]? {
        rest.append(d)
        var out: [Data] = []
        while let i = rest.firstIndex(of: 0x0a) { out.append(Data(rest[rest.startIndex..<i])); rest = Data(rest[rest.index(after: i)...]) }
        return rest.count > AssistantWire.mostAnswer ? nil : out.filter { !$0.isEmpty }
    }
}

public struct AssistantHello: Codable, Equatable, Sendable { public var `protocol`: Int, version: String, paired: Bool, off: Bool }

/// A model that is on this Mac.
public struct AssistantModel: Codable, Equatable, Sendable, Identifiable {
    public struct Tested: Codable, Equatable, Sendable { public var state: String, text: String?, structured: Bool? }
    public var id: String { key }
    public var key: String, name: String, publisher: String?, repo: String?, commit: String?, format: String, parameters: String?, quantization: String?
    /// Bytes on disk, and GB of memory with a conversation.
    public var size: Double?, need: Double?
    public var license: String?, state: String?, imported: Bool, usable: Bool, why: String?, checked: Bool?, tested: Tested?, denbox: Bool?
    public init(key: String, name: String, format: String = "MLX", size: Double? = nil, need: Double? = nil, imported: Bool = false, usable: Bool = true, why: String? = nil, tested: Tested? = nil) {
        self.key = key; self.name = name; self.format = format; self.size = size; self.need = need; self.imported = imported; self.usable = usable; self.why = why; self.tested = tested
    }
    public var isTested: Bool { tested?.state == "passed" }
    /// It gave its answers as data in the test. Without that it may explain, but propose nothing.
    public var canPropose: Bool { isTested && tested?.structured == true }
}
public struct AssistantDownload: Codable, Equatable, Sendable, Identifiable {
    public var id: String { key }
    public var key: String, name: String?, repo: String?, state: String, size: Double?, done: Double?, error: String?
    public init(key: String, name: String?, state: String, size: Double? = nil, done: Double? = nil) { self.key = key; self.name = name; self.state = state; self.size = size; self.done = done }
}
public struct AssistantModels: Codable, Equatable, Sendable {
    public var models: [AssistantModel], downloads: [AssistantDownload], memory: Double?, room: Double?, free: Double?
}
/// One of the three kinds DENBOX AI recommends for this Mac.
public struct AssistantAdvice: Codable, Equatable, Sendable, Identifiable {
    public var id: String { repo }
    public var kind: String, repo: String, name: String, publisher: String, parameters: String?, quantization: String?, format: String, size: Double?, need: Double?
    public var license: String?, doubt: String?, fits: Bool, tests: String?, speed: String?, reason: String?, source: String?, pinned: Bool?, key: String?, proven: Bool?, about: Bool?, suggested: Bool?
}
public struct AssistantAdvices: Codable, Equatable, Sendable { public var models: [AssistantAdvice], memory: Double?, room: Double?, free: Double?, online: Bool? }
public struct AssistantFind: Codable, Equatable, Sendable, Identifiable {
    public var id: String { repo }
    public var repo: String, name: String, publisher: String, parameters: String?, quantization: String?, format: String, size: Double?, tested: String?, fits: String?, blocked: String?, source: String?
}
public struct AssistantFinds: Codable, Equatable, Sendable { public var models: [AssistantFind], more: Bool?, warning: String? }
public struct AssistantDetails: Codable, Equatable, Sendable {
    public struct Variant: Codable, Equatable, Sendable, Identifiable { public var id: String, size: Double?, blocked: String?, fits: String? }
    public var repo: String, name: String, publisher: String?, commit: String?, license: String?, parameters: String?, quantization: String?, format: String, size: Double?, need: Double?, status: String?, why: String?, source: String?, key: String?, variants: [Variant]?
}
public struct AssistantStatus: Codable, Equatable, Sendable { public var loaded: String?, memory: Double?, answering: Bool?, left: Double?, why: String?, pressure: Int?, denbox: Bool?, busy: String?, worker: Int? }
/// What comes while something runs. Which fields are there depends on the request.
public struct AssistantEvent: Codable, Equatable, Sendable { public var state: String?, text: String?, key: String?, done: Double?, total: Double?, speed: Double?, eta: Double?, note: String?
    public init(state: String? = nil, text: String? = nil, key: String? = nil, done: Double? = nil, total: Double? = nil) { self.state = state; self.text = text; self.key = key; self.done = done; self.total = total }
}
public struct AssistantEnd: Codable, Equatable, Sendable {
    public var text: String?, tokens: Int?, speed: Double?, read: Int?, cut: Bool?, memory: Double?, stopped: Bool?, state: String?, key: String?, message: String?, ok: Bool?, why: String?, structured: Bool?, token: String?
}
