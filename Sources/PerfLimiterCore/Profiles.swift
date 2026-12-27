// Profiles.swift: named CPU and GPU levels, when one is chosen by itself, and what switching would
// change. Pure: it decides; the app applies through its ordinary sliders. The person's own setting
// from before the first profile is what "no profile" goes back to.
import Foundation

public struct Levels: Codable, Equatable, Sendable {
    /// Whether limits are applied at all.
    public var on: Bool
    public var cpu: Int, gpu: Int
    public var linked: Bool
    public init(on: Bool, cpu: Int, gpu: Int, linked: Bool = false) { self.on = on; self.cpu = cpu; self.gpu = gpu; self.linked = linked }
}

public struct TimeWindow: Codable, Equatable, Sendable {
    /// Minutes after midnight. A window whose end is not after its start runs over midnight, so the same
    /// start and end is a whole day.
    public var start: Int, end: Int
    /// 1 = Sunday … 7 = Saturday: the day the window starts on. Empty = every day.
    public var days: Set<Int>
    public init(start: Int, end: Int, days: Set<Int> = []) { self.start = start; self.end = end; self.days = days }

    public func contains(minute: Int, weekday: Int) -> Bool {
        func on(_ day: Int) -> Bool { days.isEmpty || days.contains(day) }
        if start < end { return minute >= start && minute < end && on(weekday) }
        return (minute >= start && on(weekday)) || (minute < end && on(weekday == 1 ? 7 : weekday - 1))
    }
    public var words: String {
        func clock(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let which = days.isEmpty ? "every day" : days.sorted().filter { (1...7).contains($0) }.map { names[$0 - 1] }.joined(separator: ", ")
        return "\(clock(start)) to \(clock(end)), \(which)"
    }
}

public struct Profile: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var cpu: Int, gpu: Int
    /// The GPU limit is never put below this while it is on.
    public var keepDisplaySmooth = false
    // When it is chosen by itself. No condition = only by hand.
    public var onAC: Bool?
    public var window: TimeWindow?
    /// Bundle identifier of the app in front.
    public var frontApp: String?

    /// A product default, not something measured: below it, animation may stutter.
    public static let smoothGPU = 60

    public init(id: String, name: String, cpu: Int, gpu: Int, keepDisplaySmooth: Bool = false, onAC: Bool? = nil, window: TimeWindow? = nil, frontApp: String? = nil) {
        self.id = id; self.name = name; self.cpu = cpu; self.gpu = gpu; self.keepDisplaySmooth = keepDisplaySmooth
        self.onAC = onAC; self.window = window; self.frontApp = frontApp
    }

    public static let builtIn = [
        Profile(id: "quiet", name: "Quiet", cpu: 60, gpu: 60, keepDisplaySmooth: true),
        Profile(id: "battery", name: "Battery saver", cpu: 50, gpu: 40),
        Profile(id: "gaming", name: "Gaming", cpu: 100, gpu: 100, keepDisplaySmooth: true),
    ]

    public var automatic: Bool { onAC != nil || window != nil || frontApp != nil }
    public var effectiveGPU: Int { keepDisplaySmooth ? max(gpu, Self.smoothGPU) : gpu }
    public var levels: Levels { Levels(on: true, cpu: min(max(cpu, 0), 100), gpu: min(max(effectiveGPU, 0), 100)) }

    /// Only what would be different. Fans, GPU memory and Overclock are never part of a profile. Low
    /// Power Mode follows the CPU level as it does for the slider: `lowPowerAtOrBelow` is that setting.
    public func changes(from now: Levels, lowPowerAtOrBelow: Int? = nil) -> [String] {
        var out: [String] = []
        let cpuNow = now.on ? now.cpu : 100, gpuNow = now.on ? (now.linked ? now.cpu : now.gpu) : 100
        if cpu != cpuNow { out.append("CPU \(cpuNow) % → \(levels.cpu) %") }
        if levels.gpu != gpuNow { out.append("GPU \(gpuNow) % → \(levels.gpu) %" + (effectiveGPU > gpu ? " (held up to keep the display smooth)" : "")) }
        if let limit = lowPowerAtOrBelow {
            let asked = now.on && now.cpu <= limit, asks = levels.cpu <= limit
            if asked != asks { out.append(asks ? "asks for Low Power Mode" : "no longer asks for Low Power Mode") }
        }
        return out
    }
    /// The conditions in words.
    public func when(appName: (String) -> String = { $0 }) -> String {
        var parts: [String] = []
        if let a = frontApp { parts.append("while \(appName(a)) is in front") }
        if let w = window { parts.append(w.words) }
        if let ac = onAC { parts.append(ac ? "on the power adapter" : "on battery") }
        return parts.isEmpty ? "Only when you choose it" : "Chosen " + parts.joined(separator: ", ")
    }
}

public struct ProfileContext: Equatable, Sendable {
    public var onAC: Bool
    public var minute: Int, weekday: Int
    public var frontApp: String?
    public init(onAC: Bool, minute: Int, weekday: Int, frontApp: String? = nil) {
        self.onAC = onAC; self.minute = minute; self.weekday = weekday; self.frontApp = frontApp
    }
}

public enum ProfileRules {
    public struct Match: Equatable, Sendable {
        public var profile: Profile
        /// Other profiles that fit too and would set something else.
        public var conflicts: [String]
    }
    /// An app in front beats a time window, which beats the power source; among equals the one
    /// listed first. All of a profile's conditions have to hold.
    public static func match(_ profiles: [Profile], in c: ProfileContext) -> Match? {
        let fitting = profiles.enumerated().filter { _, p in
            p.automatic && (p.onAC.map { $0 == c.onAC } ?? true) && (p.window.map { $0.contains(minute: c.minute, weekday: c.weekday) } ?? true)
                && (p.frontApp.map { $0 == c.frontApp } ?? true)
        }
        func rank(_ p: Profile) -> Int { p.frontApp != nil ? 0 : p.window != nil ? 1 : 2 }
        guard let best = fitting.min(by: { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) })?.element else { return nil }
        return Match(profile: best, conflicts: fitting.map(\.element).filter { $0.id != best.id && $0.levels != best.levels }.map(\.name))
    }
}

/// The person's own setting while a profile is on, kept on disk: the helper stores the profile's sliders,
/// and after a quit or a crash nothing else would know the person's.
public struct ProfileReturn: Codable, Equatable, Sendable {
    public var own: Levels, put: Levels
    public init(own: Levels, put: Levels) { self.own = own; self.put = put }
    /// The own sliders for the next start, which never switches anything on. nil when limits are on, or the
    /// sliders are no longer the profile's: then they are somebody's choice.
    public func sliders(from now: Levels) -> Levels? {
        guard !now.on, now.cpu == put.cpu, now.gpu == put.gpu, now.linked == put.linked else { return nil }
        return Levels(on: false, cpu: own.cpu, gpu: own.gpu, linked: own.linked)
    }
}

/// Which profile is in force and what to go back to.
public struct ProfileSession: Equatable, Sendable {
    public private(set) var current: String?
    /// The person's own setting from before the first profile.
    public private(set) var baseline: Levels?
    /// Set by a choice made by hand: while the same profile (or still none) matches, automatic
    /// choosing leaves things as they are.
    private var held: String??
    /// False while the profile in force leaves the GPU as the person had it.
    private var withGPU = true
    public init() {}

    /// Put a profile on. Returns the levels to apply.
    private mutating func put(_ p: Profile, now: Levels, gpu: Bool) -> Levels {
        if baseline == nil { baseline = now }
        current = p.id; withGPU = gpu
        return levels(for: p)
    }
    /// What the profile in force sets. The GPU limit is experimental: a profile chosen by itself
    /// only sets it when that was allowed, and otherwise the own GPU setting stays.
    public func levels(for p: Profile) -> Levels {
        var l = p.levels
        if !withGPU, let b = baseline { l.gpu = b.on ? (b.linked ? b.cpu : b.gpu) : 100 }
        return l
    }
    private mutating func drop() -> Levels? {
        defer { baseline = nil; current = nil }
        return baseline
    }
    /// The person chose a profile. `matching` is what automatic choosing would pick right now.
    public mutating func choose(_ p: Profile, now: Levels, matching: ProfileRules.Match?) -> Levels {
        held = .some(matching?.profile.id)
        return put(p, now: now, gpu: true)
    }
    /// The person chose no profile: their own setting again, or nil when no profile is on.
    public mutating func leave(matching: ProfileRules.Match? = nil) -> Levels? {
        held = .some(matching?.profile.id)
        return drop()
    }
    /// The person moved a slider or released everything: their choice stands and there is nothing to go back to.
    public mutating func handTookOver(matching: ProfileRules.Match? = nil) {
        held = .some(matching?.profile.id); current = nil; baseline = nil
    }

    /// Automatic choosing: levels to apply, or nil when nothing has to change.
    public mutating func follow(_ match: ProfileRules.Match?, now: Levels, gpu: Bool = false) -> Levels? {
        let wanted = match?.profile
        if let h = held { if wanted?.id == h { return nil }; held = nil }
        if let p = wanted { return current == p.id ? nil : put(p, now: now, gpu: gpu) }
        return current == nil ? nil : drop()
    }
}

public struct ProfileSettings: Codable, Equatable, Sendable {
    public var profiles = Profile.builtIn
    /// Whether profiles with conditions are chosen by themselves. Off until switched on.
    public var automatic = false
    /// Whether profiles chosen by themselves may also set the experimental GPU limit.
    public var automaticGPU: Bool?
    public init() {}
}

public struct ProfileStore: Sendable {
    public let url: URL
    public init(path: String) { url = URL(fileURLWithPath: path) }
    /// A file that cannot be read gives the built-in profiles and a sentence. Automatic choosing
    /// always comes back off: nothing starts by itself.
    public func load() -> (settings: ProfileSettings, problem: String?) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (ProfileSettings(), nil) }
        do {
            var s = try JSONDecoder().decode(ProfileSettings.self, from: Data(contentsOf: url))
            s.automatic = false
            return (s, nil)
        } catch { return (ProfileSettings(), "The saved profiles could not be read, so the built-in ones are shown.") }
    }
    public func save(_ s: ProfileSettings) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        try enc.encode(s).write(to: url, options: .atomic)
    }
}
