// Goals.swift: "what I am about to do", as something a person can edit: what must hold, what they
// would like and in which order, what may be changed, who is never paused, and when it ends.
// Pure. GoalPlan.swift works out the exact changes; the app applies them the way it applies a profile.
import Foundation

public enum GoalTask: String, Codable, CaseIterable, Sendable {
    case localAI, build, gaming, quiet, videoExport, batteryDeadline

    public var title: String {
        switch self {
        case .localAI: return "Local AI"
        case .build: return "Build"
        case .gaming: return "Gaming"
        case .quiet: return "Quiet"
        case .videoExport: return "Video export"
        case .batteryDeadline: return "Battery deadline"
        }
    }
}

/// What a goal may touch. All of it is there without goals too. Fans, GPU memory and app budgets
/// are not in this list, so no goal can change or clear them.
public enum GoalControl: String, Codable, CaseIterable, Sendable {
    case cpuLimit, gpuLimit, neverPause, keepAwake

    public var title: String {
        switch self {
        case .cpuLimit: return "CPU limit"
        case .gpuLimit: return "GPU limit"
        case .neverPause: return "Never pause"
        case .keepAwake: return "Keep awake"
        }
    }
}

/// One line about the CPU or the GPU limit. 100 % = no limit.
public struct GoalRule: Codable, Equatable, Hashable, Sendable {
    public enum Part: String, Codable, CaseIterable, Sendable { case cpu, gpu
        public var title: String { self == .cpu ? "CPU" : "GPU" }
        public var control: GoalControl { self == .cpu ? .cpuLimit : .gpuLimit }
    }
    public enum Bound: String, Codable, CaseIterable, Sendable { case atLeast, atMost }
    public var part: Part, bound: Bound, level: Int
    public init(_ part: Part, _ bound: Bound, _ level: Int) { self.part = part; self.bound = bound; self.level = level }

    public func holds(_ v: Int) -> Bool { bound == .atLeast ? v >= level : v <= level }
    public var words: String {
        switch bound {
        case .atLeast: return level >= 100 ? "\(part.title) not limited" : "\(part.title) at \(level) % or more"
        case .atMost: return level >= 100 ? "\(part.title) at any level" : "\(part.title) at \(level) % or less"
        }
    }
    /// All wishes in a line. "60 % or more" and "60 % or less" for one part are "at 60 %"; wishes that contradict each other are all named.
    public static func line(_ rules: [GoalRule]) -> [String] {
        var said: Set<Part> = []
        return rules.flatMap { r -> [String] in
            let own = rules.filter { $0.part == r.part }, low = own.filter { $0.bound == .atLeast }.map(\.level).max(), high = own.filter { $0.bound == .atMost }.map(\.level).min()
            guard let low, let high, low <= high, high < 100 else { return [r.words] }
            guard said.insert(r.part).inserted else { return [] }
            return [low == high ? "\(r.part.title) at \(low) %" : "\(r.part.title) at \(low) to \(high) %"]
        }
    }
}

public enum GoalEnd: Codable, Equatable, Sendable {
    case whenStopped
    case after(minutes: Int)
    /// Minutes after midnight: the next time the clock shows it.
    case at(minute: Int)

    public static let longest = 24 * 60

    public func date(from now: Date, calendar: Calendar) -> Date? {
        switch self {
        case .whenStopped: return nil
        case .after(let m): return now.addingTimeInterval(Double(min(max(m, 1), Self.longest)) * 60)
        case .at(let m):
            return calendar.nextDate(after: now, matching: DateComponents(hour: m / 60, minute: m % 60, second: 0), matchingPolicy: .nextTime)
        }
    }
    public func words(_ locale: Locale = .current) -> String {
        switch self {
        case .whenStopped: return "until you stop it"
        case .after(let m): return "for " + Self.length(m)
        case .at(let m): return "until " + Self.time(Date(timeIntervalSince1970: Double(m) * 60), locale: locale, zone: .gmt)
        }
    }
    /// As the time picker and the rest of the app write it.
    static func time(_ d: Date, locale: Locale, zone: TimeZone) -> String {
        d.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: zone))
    }
    static func length(_ m: Int) -> String {
        m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}

/// What the person agreed to the last time they started the goal as it is now.
public struct GoalConsent: Codable, Equatable, Sendable {
    public var controls: [GoalControl]
    public var at: Date
    public init(controls: [GoalControl], at: Date) { self.controls = controls; self.at = at }
}

public struct Goal: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var task: GoalTask
    /// Must hold. When these cannot be met the goal does not start.
    public var must: [GoalRule]
    /// Wishes, the most important one first. One that contradicts an earlier one is left out and named.
    public var prefers: [GoalRule]
    public var allowed: Set<GoalControl>
    /// Apps that are not paused while the goal is on, besides the person's own list.
    public var neverPause: [String]
    public var stayAwake: Bool
    public var end: GoalEnd
    /// Battery deadline: how much charge is to be left at the end.
    public var reservePercent: Int
    /// nil after every change: nothing in it was approved yet. A goal never starts by itself either way.
    public var consent: GoalConsent?

    public init(id: String, name: String, task: GoalTask, must: [GoalRule] = [], prefers: [GoalRule] = [],
                allowed: Set<GoalControl> = Set(GoalControl.allCases), neverPause: [String] = [], stayAwake: Bool = false,
                end: GoalEnd = .whenStopped, reservePercent: Int = 10, consent: GoalConsent? = nil) {
        self.id = id; self.name = name; self.task = task; self.must = must; self.prefers = prefers; self.allowed = allowed
        self.neverPause = neverPause; self.stayAwake = stayAwake; self.end = end; self.reservePercent = reservePercent; self.consent = consent
    }

    public static let mostRules = 8, mostApps = 20, longestName = 60

    /// A starting point to edit. The levels are product defaults, not something measured.
    public static func example(_ task: GoalTask, id: String) -> Goal {
        let full = [GoalRule(.gpu, .atLeast, 100), GoalRule(.cpu, .atLeast, 100)]
        // The same level the profiles use for "Keep the display smooth".
        let smooth = GoalRule(.gpu, .atLeast, Profile.smoothGPU)
        switch task {
        case .localAI: return Goal(id: id, name: task.title, task: task, must: [full[0]], stayAwake: true, end: .after(minutes: 120))
        case .build: return Goal(id: id, name: task.title, task: task, must: [full[1]], stayAwake: true, end: .after(minutes: 60))
        case .gaming: return Goal(id: id, name: task.title, task: task, must: full)
        case .quiet: return Goal(id: id, name: task.title, task: task, prefers: [smooth, GoalRule(.cpu, .atMost, 60), GoalRule(.gpu, .atMost, 60)], end: .after(minutes: 120))
        case .videoExport: return Goal(id: id, name: task.title, task: task, must: full, stayAwake: true, end: .after(minutes: 180))
        case .batteryDeadline:
            return Goal(id: id, name: task.title, task: task, prefers: [smooth, GoalRule(.cpu, .atMost, 50), GoalRule(.gpu, .atMost, 60)], end: .after(minutes: 180))
        }
    }
    public static let examples = GoalTask.allCases.map { example($0, id: $0.rawValue) }

    /// The name as it is shown, also while it is being typed.
    public var title: String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? task.title : String(n.prefix(Self.longestName))
    }

    /// Within the bounds the rest of the app relies on, also when the file was edited by hand.
    public var tidied: Goal {
        var g = self
        func rules(_ r: [GoalRule]) -> [GoalRule] {
            r.prefix(Self.mostRules).map { GoalRule($0.part, $0.bound, Int((Double(min(max($0.level, 0), 100)) / 10).rounded()) * 10) }
        }
        g.name = title
        g.must = rules(must); g.prefers = rules(prefers)
        g.neverPause = Self.apps(neverPause)
        g.reservePercent = min(max(reservePercent, 0), 90)
        switch end {
        case .after(let m): g.end = .after(minutes: min(max(m, 5), GoalEnd.longest))
        case .at(let m): g.end = .at(minute: min(max(m, 0), 1439))
        case .whenStopped: break
        }
        return g
    }
    static func apps(_ names: [String]) -> [String] {
        var seen: Set<String> = []
        return Array(names.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100)) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }.prefix(mostApps))
    }
}

/// The saved goals. Their own file: the profiles' file stays as every earlier version can read it.
public struct GoalStore: Sendable {
    private struct File: Codable { var schema = 1; var goals: [Goal] }
    /// One damaged goal must not take the others with it.
    private struct Lenient: Decodable {
        struct One: Decodable { let goal: Goal?; init(from d: Decoder) throws { goal = try? Goal(from: d) } }
        var goals: [One]
    }
    public static let unreadable = "The saved goals could not be read, so the examples are shown."
    public static let mostGoals = 30
    public let url: URL
    public init(path: String) { url = URL(fileURLWithPath: path) }
    /// Where the file goes before a damaged one is written over.
    public var damagedCopy: URL { url.deletingLastPathComponent().appendingPathComponent("goals-damaged.json") }

    public func load() -> (goals: [Goal], problem: String?) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (Goal.examples, nil) }
        guard let d = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(Lenient.self, from: d) else { return (Goal.examples, Self.unreadable) }
        var ids: Set<String> = []
        let good = f.goals.compactMap { $0.goal?.tidied }.filter { ids.insert($0.id).inserted }.prefix(Self.mostGoals)
        let lost = f.goals.count - good.count
        return (Array(good), lost == 0 ? nil : "\(lost) saved goal\(lost == 1 ? "" : "s") could not be read and \(lost == 1 ? "is" : "are") not shown.")
    }
    public func save(_ goals: [Goal], keepingDamaged: Bool = false) throws {
        if keepingDamaged {
            try? FileManager.default.removeItem(at: damagedCopy)
            try? FileManager.default.copyItem(at: url, to: damagedCopy)
        }
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        try enc.encode(File(goals: goals)).write(to: url, options: .atomic)
    }
}
