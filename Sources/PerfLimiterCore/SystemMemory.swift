// SystemMemory.swift — a warning for the whole Mac's memory, its peak since PerfLimiter started,
// and, only when asked for, a short list of the largest apps at each warning. It warns; it does not
// close, pause or limit anything.
import Foundation

public struct SystemMemoryRule: Codable, Equatable, Sendable {
    public var enabled = false
    public var inPercent = true
    public var percent = 90.0
    public var gigabytes = 12.0
    /// Keep the largest apps at each warning. Off until chosen.
    public var keepSpikes = false
    public init() {}
    /// The highest number of GB to choose: memory in use never goes above what is installed.
    public static func mostGigabytes(installed: UInt64) -> Double { max(2, (Double(installed) / 1_073_741_824).rounded() - 1) }
    /// The rule with a number of GB that this Mac can go above.
    public func fitted(installed: UInt64) -> SystemMemoryRule {
        var r = self
        if !inPercent { r.gigabytes = min(gigabytes, Self.mostGigabytes(installed: installed)) }
        return r
    }
    /// The same kind of threshold an app's memory alert uses. GB here are the GB the Mac is sold by.
    public var threshold: MemoryThreshold {
        inPercent ? .percentOfRAM(percent) : .bytes(UInt64(max(0, min(gigabytes, 100_000)) * 1_073_741_824))
    }
}

public struct SpikeApp: Codable, Equatable, Sendable {
    public var name: String
    public var bytes: UInt64
    public init(name: String, bytes: UInt64) { self.name = name; self.bytes = bytes }

    /// The largest apps: processes inside one app bundle count together, any other by its own name.
    /// Only names and sizes are kept, never a path or a process number.
    public static func top(_ processes: [(name: String, path: String, bytes: UInt64?)], count: Int = 5) -> [SpikeApp] {
        var sums: [String: UInt64] = [:]
        for p in processes {
            guard let b = p.bytes, b > 0 else { continue }
            let bundle = p.path.split(separator: "/").first { $0.hasSuffix(".app") }
            sums[bundle.map { String($0.dropLast(4)) } ?? p.name, default: 0] += b
        }
        return sums.map { SpikeApp(name: $0.key, bytes: $0.value) }.sorted { ($1.bytes, $0.name) < ($0.bytes, $1.name) }.prefix(max(count, 0)).map { $0 }
    }
}

public struct MemorySpike: Codable, Equatable, Sendable {
    public var time: Date
    public var usedBytes: UInt64
    public var apps: [SpikeApp]
    public init(time: Date, usedBytes: UInt64, apps: [SpikeApp]) { self.time = time; self.usedBytes = usedBytes; self.apps = apps }
}

public struct SpikeLog: Codable, Equatable, Sendable {
    public static let most = 20
    public private(set) var spikes: [MemorySpike] = []       // oldest first
    public init() {}
    public mutating func add(_ s: MemorySpike) { spikes.append(s); if spikes.count > Self.most { spikes.removeFirst(spikes.count - Self.most) } }
}

public struct SystemMemoryWatch: Sendable {
    public private(set) var peakBytes: UInt64 = 0
    public private(set) var peakAt: Date?
    public private(set) var isWarning = false
    private var last: Double?, aboveSince: Double?, lowSince: Double?, warnedAt: Double?
    /// The limit of the reading before.
    private var limit: UInt64?
    public static let hold = 10.0, calm = 15.0, rearmAt = 0.9, cooldown = 60.0, longestGap = 90.0
    public init() {}

    /// True exactly when a warning is due. `now` is seconds on a clock that never goes back.
    public mutating func add(usedBytes used: UInt64, rule: SystemMemoryRule, installed: UInt64, now: Double, date: Date) -> Bool {
        if let l = last, now < l || now - l > Self.longestGap { aboveSince = nil; lowSince = nil }
        last = now
        if used > peakBytes { peakBytes = used; peakAt = date }
        let limit = rule.threshold.bytes(installed: installed), before = self.limit ?? limit
        self.limit = limit
        // Raised above what is in use: the warning was for the old limit, and the new one gets its own.
        if limit > before, used <= limit { isWarning = false; lowSince = nil }
        guard rule.enabled, limit > 0 else { isWarning = false; aboveSince = nil; lowSince = nil; return false }
        if used > limit {
            lowSince = nil
            guard !isWarning else { return false }
            if aboveSince == nil { aboveSince = now }
            if now - (aboveSince ?? now) >= Self.hold, now - (warnedAt ?? -.infinity) >= Self.cooldown {
                isWarning = true; warnedAt = now
                return true
            }
        } else {
            aboveSince = nil
            if isWarning, Double(used) < Double(limit) * Self.rearmAt {
                if lowSince == nil { lowSince = now }
                if now - (lowSince ?? now) >= Self.calm { isWarning = false; lowSince = nil }
            } else { lowSince = nil }
        }
        return false
    }
}
