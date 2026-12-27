// WhatIsBusy.swift: the plain answer to "what is busy right now?", and at most one thing to try.
import Foundation

public enum WhatIsBusy {
    public struct App: Equatable, Sendable {
        public var name: String
        /// Cores in use (1 = one fully busy core); nil = not measured yet.
        public var cores: Double?
        public var bytes: UInt64?
        /// Whether a CPU budget can be set for it.
        public var limitable: Bool
        public init(name: String, cores: Double?, bytes: UInt64?, limitable: Bool) {
            self.name = name; self.cores = cores; self.bytes = bytes; self.limitable = limitable
        }
    }
    public struct Answer: Equatable, Sendable {
        public var lines: [String]
        /// The app a budget could be tried on, and the budget to start from, in cores.
        public var tryOn: String?
        public var cores: Double?
    }

    /// Below this many cores one app is not worth naming.
    public static let busyCores = 0.5
    /// Below this a budget would change little.
    public static let worthLimiting = 1.5

    public static func answer(apps: [App], logicalCPUs: Int, gpuUsage: Double, memoryPressure: Int) -> Answer {
        var out = Answer(lines: [])
        let measured = apps.filter { $0.cores != nil }
        if measured.isEmpty { return Answer(lines: ["Still measuring."]) }
        let top = measured.max { $0.cores! < $1.cores! }!
        if top.cores! >= busyCores {
            out.lines.append(String(format: "%@ is using the most CPU time: %.1f of %d cores.", top.name, top.cores!, logicalCPUs))
        } else {
            out.lines.append("No app is using much CPU time right now.")
        }
        if gpuUsage > 0.5 { out.lines.append("The GPU is busy. It can only be limited for the whole Mac, not for one app.") }
        if memoryPressure > 1, let big = apps.filter({ $0.bytes != nil }).max(by: { $0.bytes! < $1.bytes! }) {
            out.lines.append("Memory is under pressure; \(big.name) holds the most.")
        }
        if let pick = measured.filter(\.limitable).max(by: { $0.cores! < $1.cores! }), pick.cores! >= worthLimiting {
            // Half of what it uses now, in half cores.
            out.tryOn = pick.name
            out.cores = max(0.5, (pick.cores!).rounded(.down) / 2)
        }
        return out
    }
}
