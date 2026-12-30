// AssistantAction.swift: everything the assistant may propose, and nothing else. A language model writes text; this file decides whether a
// part of that text is one of the known proposals with exactly the fields and values it may have. Pure: nothing here can change a Mac.
//
// A new control is offered to the assistant by one more entry in AssistantBook.entries and one more case, which the app has to answer for
// in AssistantHands (present value, reasons against, doing it, reading it back). The compiler names every place that is missing.
import Foundation

/// One change, typed. `nil` always means: back to macOS, or off.
public enum AssistantAction: Equatable, Hashable, Sendable {
    /// 100 = no limit.
    case cpuLevel(Int), gpuLevel(Int)
    case limitsOff
    case gpuMemory(gigabytes: Int?)
    case fans(rpm: Int?)
    /// 100 = no limit.
    case chargeLimit(Int)
    case chargeStop, chargeResume, chargeFullOnce(Bool)
    case chargeReminder(Int?)
    case appCPU(app: String, cores: Double, minutes: Int?)
    case appCPUEnd(app: String), appCPUEndAll
    case appMemory(app: String, gigabytes: Double?)
    case profile(String?)
    case optimize(Bool), sustained(Bool)
    case brightness(Int?)
    case keepAwake(minutes: Int?)
    case goal(GoalTask, minutes: Int?), savedGoal(String), goalEnd
}

public enum AssistantTopic: String, CaseIterable, Sendable { case cpu, gpu, memory, fans, battery, apps, power, goals }

/// One field of a proposal: its name, what it may hold, and whether it has to be there.
public struct AssistantField: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case whole(ClosedRange<Int>, step: Int)
        case decimal(ClosedRange<Double>)
        case choice([String])
        /// A name as it stands in the list of apps, profiles or goals. It is only ever compared.
        case name
    }
    public let name: String, kind: Kind, needed: Bool
    public init(_ name: String, _ kind: Kind, needed: Bool = true) { self.name = name; self.kind = kind; self.needed = needed }
    var words: String {
        switch kind {
        case .whole(let r, let step):
            // A small model reads a short list better than a rule.
            return "\(name): " + (step == 1 ? "any whole number from \(r.lowerBound) to \(r.upperBound)" : stride(from: r.lowerBound, through: r.upperBound, by: step).map(String.init).joined(separator: ", "))
        case .decimal(let r): return "\(name): \(r.lowerBound.formatted(.number.locale(Locale(identifier: "en_US_POSIX")))) to \(r.upperBound.formatted(.number.grouping(.never).locale(Locale(identifier: "en_US_POSIX"))))"
        case .choice(let c): return "\(name): " + c.map { "\"\($0)\"" }.joined(separator: " or ")
        case .name: return "\(name): the exact name"
        }
    }
}

/// What is known about one control apart from its present value: what the model is told and the preview shows.
public struct AssistantEntry: Sendable, Identifiable {
    public let id: String, title: String, topic: AssistantTopic
    public let purpose: String
    public let fields: [AssistantField]
    /// The entry of “How it works” this belongs to: how it is done, how it is taken back, what it costs.
    public let catalog: String?
    public let experimental: ExperimentalControl?
    public let effect: String, tradeoff: String, lasts: String, recovery: String
    let make: @Sendable (AssistantFields) -> AssistantAction?
    /// The inside of a proposal of this kind, with a value for each field that is needed.
    var sample: String {
        "\"action\":\"\(id)\"" + fields.filter(\.needed).map { f in
            switch f.kind {
            case .whole(let r, _): return ",\"\(f.name)\":\(min(max(["percent": 60, "rpm": 3000, "minutes": 90, "gigabytes": 24][f.name] ?? r.lowerBound, r.lowerBound), r.upperBound))"
            case .decimal(let r): return ",\"\(f.name)\":\(Int(min(max(2, r.lowerBound), r.upperBound)))"
            case .choice(let c): return ",\"\(f.name)\":\"\(c[0])\""
            case .name: return ",\"\(f.name)\":\"exact name\""
            }
        }.joined()
    }
}

/// The fields of one proposal after they were checked.
struct AssistantFields {
    var numbers: [String: Decimal] = [:], texts: [String: String] = [:]
    func whole(_ n: String) -> Int? { numbers[n].map { NSDecimalNumber(decimal: $0).intValue } }
    func double(_ n: String) -> Double? { numbers[n].map { NSDecimalNumber(decimal: $0).doubleValue } }
}

public enum AssistantBook {
    static let level = AssistantField.Kind.whole(10...100, step: 10)
    static let minutes = AssistantField("minutes", .whole(1...720, step: 1), needed: false)
    private static let untilChanged = "Until you change it, limits go off, or PerfLimiter quits."
    private static let limitsBack = "Undo here, 100 %, limits off, or Restore everything."

    public static let entries: [AssistantEntry] = [
        .init(id: "setCPULevel", title: "CPU level", topic: .cpu, purpose: "Share of CPU time busy apps get on the whole Mac. 100 removes the limit.", fields: [.init("percent", level)], catalog: "budget", experimental: nil,
              effect: "Less CPU work at a time, so usually less power and heat.", tradeoff: "Everything that needs the CPU takes longer. At low levels sound can stop and calls can drop.", lasts: untilChanged, recovery: limitsBack) { $0.whole("percent").map { .cpuLevel($0) } },
        .init(id: "setGPULevel", title: "GPU level", topic: .gpu, purpose: "Power target of the GPU, whole Mac. 100 removes the limit.", fields: [.init("percent", level)], catalog: "gpu", experimental: .gpuPower,
              effect: "The GPU clocks lower to stay at the target, so usually less power and heat.", tradeoff: "Games, video effects and local AI models run slower, and drawing can stutter.", lasts: untilChanged, recovery: limitsBack) { $0.whole("percent").map { .gpuLevel($0) } },
        .init(id: "removeLimits", title: "CPU and GPU limits", topic: .cpu, purpose: "Switches the CPU and GPU limits off. Fans, GPU memory and app budgets stay.", fields: [], catalog: nil, experimental: nil,
              effect: "Nothing is held back any more.", tradeoff: "The Mac can use more power and get warmer and louder.", lasts: "Until limits are switched on again.", recovery: "Undo here, or switch Limit performance on.") { _ in .limitsOff },
        .init(id: "setGPUMemory", title: "GPU memory", topic: .memory, purpose: "How much memory the GPU may use, for large AI models.", fields: [.init("gigabytes", .whole(1...512, step: 1))], catalog: "gpuMemory", experimental: .gpuMemory,
              effect: "Programs started afterwards can use up to this much. It is a limit, not a speed.", tradeoff: "Too much leaves too little for macOS, which can freeze the Mac. Too little, and big AI models do not load.", lasts: "Until you choose Auto, or PerfLimiter quits.", recovery: "Undo here, Auto, or a restart of the Mac.") { $0.whole("gigabytes").map { .gpuMemory(gigabytes: $0) } },
        .init(id: "automaticGPUMemory", title: "GPU memory", topic: .memory, purpose: "Gives the GPU memory limit back to macOS.", fields: [], catalog: "gpuMemory", experimental: nil,
              effect: "macOS decides how much memory the GPU may use.", tradeoff: "Very large AI models may no longer load.", lasts: "Until you choose a size again.", recovery: "Undo here.") { _ in .gpuMemory(gigabytes: nil) },
        .init(id: "setFanMode", title: "Fans", topic: .fans, purpose: "Gives the fans back to macOS.", fields: [.init("mode", .choice(["automatic"]))], catalog: "fans", experimental: nil,
              effect: "macOS decides how fast the fans turn.", tradeoff: "A fixed speed you chose ends.", lasts: "Until you choose a speed again.", recovery: "Undo here.") { _ in .fans(rpm: nil) },
        .init(id: "setFanSpeed", title: "Fans", topic: .fans, purpose: "One fixed speed for all fans.", fields: [.init("rpm", .whole(500...12000, step: 1))], catalog: "fans", experimental: .fans,
              effect: "The fans hold this speed. When the chip gets very hot, PerfLimiter gives them back.", tradeoff: "Slower fans mean a warmer Mac; faster fans are louder.", lasts: "Until you choose Auto, or PerfLimiter quits.", recovery: "Undo here, or Fans → Auto.") { $0.whole("rpm").map { .fans(rpm: $0) } },
        .init(id: "setChargeLimit", title: "Battery charge limit", topic: .battery, purpose: "Highest charge of the battery. 100 removes the limit.", fields: [.init("percent", .whole(20...100, step: 1))], catalog: "battery", experimental: nil,
              effect: "Charging stops at this level. A lower highest charge is easier on the battery while the Mac stays plugged in.", tradeoff: "Less time away from the adapter.", lasts: "macOS or batt keeps it, also after PerfLimiter quits.", recovery: "Undo here, or set 100 %.") { $0.whole("percent").map { .chargeLimit($0) } },
        .init(id: "stopCharging", title: "Charging", topic: .battery, purpose: "Stops charging now, at the present charge. The Mac runs on from the adapter.", fields: [], catalog: "battery", experimental: nil,
              effect: "The limit goes to the charge of now.", tradeoff: "The battery does not fill until you resume.", lasts: "Until you resume or set another limit, also after PerfLimiter quits.", recovery: "Undo here, or Charge again on the Battery page.") { _ in .chargeStop },
        .init(id: "resumeCharging", title: "Charging", topic: .battery, purpose: "Charges again after stopCharging, with the limit from before.", fields: [], catalog: "battery", experimental: nil,
              effect: "The limit from before the stop applies again.", tradeoff: "The battery charges up to that limit.", lasts: "Until you change it.", recovery: "Undo here.") { _ in .chargeResume },
        .init(id: "chargeToFullOnce", title: "Charge to 100 % once", topic: .battery, purpose: "One full charge; afterwards the limit applies again.", fields: [], catalog: "battery", experimental: nil,
              effect: "The battery fills one time.", tradeoff: "A full battery ages a little faster than one kept lower.", lasts: "For one charge.", recovery: "Undo here, or Cancel on the Battery page.") { _ in .chargeFullOnce(true) },
        .init(id: "cancelFullCharge", title: "Charge to 100 % once", topic: .battery, purpose: "Ends chargeToFullOnce early.", fields: [], catalog: "battery", experimental: nil,
              effect: "The limit applies again now.", tradeoff: "The battery does not fill.", lasts: "At once.", recovery: "Undo here.") { _ in .chargeFullOnce(false) },
        .init(id: "setChargeReminder", title: "Charge reminder", topic: .battery, purpose: "A notification at this charge. It stops nothing by itself.", fields: [.init("percent", .whole(50...95, step: 5))], catalog: "battery", experimental: nil,
              effect: "A notification asks you to unplug.", tradeoff: "It can be missed while the Mac sleeps.", lasts: "Until you switch it off.", recovery: "Undo here.") { $0.whole("percent").map { .chargeReminder($0) } },
        .init(id: "removeChargeReminder", title: "Charge reminder", topic: .battery, purpose: "Switches the reminder off.", fields: [], catalog: "battery", experimental: nil,
              effect: "No more notification about the charge.", tradeoff: "Nothing reminds you to unplug.", lasts: "Until you switch it on.", recovery: "Undo here.") { _ in .chargeReminder(nil) },
        .init(id: "setAppCPUBudget", title: "CPU budget of an app", topic: .apps, purpose: "Most CPU time one running app may use, in cores, with all its helpers. Use minutes when a time was asked for.", fields: [.init("app", .name), .init("cores", .decimal(0.1...64)), minutes], catalog: "budget", experimental: nil,
              effect: "The app is paused for part of the time once it uses more.", tradeoff: "It works slower and can stutter while it is held.", lasts: "Until the time is over, the app or PerfLimiter quits, or you release it.", recovery: "Undo here, or Release on the Apps page.") { f in
                  guard let a = f.texts["app"], let c = f.double("cores") else { return nil }
                  return .appCPU(app: a, cores: c, minutes: f.whole("minutes")) },
        .init(id: "releaseAppCPUBudget", title: "CPU budget of an app", topic: .apps, purpose: "Ends the CPU budget of one app.", fields: [.init("app", .name)], catalog: "budget", experimental: nil,
              effect: "The app runs freely again.", tradeoff: "It can use all of the CPU.", lasts: "Until a new budget is set.", recovery: "Undo here.") { f in f.texts["app"].map { .appCPUEnd(app: $0) } },
        .init(id: "releaseAllAppCPUBudgets", title: "CPU budgets of all apps", topic: .apps, purpose: "Ends the CPU budgets of all apps.", fields: [], catalog: "budget", experimental: nil,
              effect: "All apps run freely again.", tradeoff: "Busy apps can use all of the CPU.", lasts: "Until new budgets are set.", recovery: "Set each budget again on the Apps page.") { _ in .appCPUEndAll },
        .init(id: "setAppMemoryAlert", title: "Memory alert for an app", topic: .apps, purpose: "A warning when one app uses more memory than this. It limits nothing.", fields: [.init("app", .name), .init("gigabytes", .decimal(0.1...512))], catalog: nil, experimental: nil,
              effect: "You are told when the app stays above it.", tradeoff: "The app is not held back by it.", lasts: "Until the app or PerfLimiter quits, or you switch it off.", recovery: "Undo here.") { f in
                  guard let a = f.texts["app"], let g = f.double("gigabytes") else { return nil }
                  return .appMemory(app: a, gigabytes: g) },
        .init(id: "removeAppMemoryAlert", title: "Memory alert for an app", topic: .apps, purpose: "Switches the memory alert of one app off.", fields: [.init("app", .name)], catalog: nil, experimental: nil,
              effect: "No more warning about this app.", tradeoff: "Nothing tells you when it grows.", lasts: "Until a new alert is set.", recovery: "Undo here.") { f in f.texts["app"].map { .appMemory(app: $0, gigabytes: nil) } },
        .init(id: "useProfile", title: "Profile", topic: .power, purpose: "Uses one of the profiles of the person.", fields: [.init("name", .name)], catalog: nil, experimental: nil,
              effect: "The profile sets the CPU and GPU levels.", tradeoff: "The levels you set by hand wait until it ends.", lasts: "Until you leave the profile or move a level yourself.", recovery: "Undo here, or leave the profile.") { f in f.texts["name"].map { .profile($0) } },
        .init(id: "leaveProfile", title: "Profile", topic: .power, purpose: "Ends the profile in use.", fields: [], catalog: nil, experimental: nil,
              effect: "Your own levels from before are back.", tradeoff: "What the profile held back is free again.", lasts: "Until a profile is chosen.", recovery: "Undo here.") { _ in .profile(nil) },
        .init(id: "startOptimize", title: "Optimize", topic: .power, purpose: "Lets PerfLimiter adapt the controls the person approved for it, by fixed rules.", fields: [], catalog: nil, experimental: nil,
              effect: "Limits follow heat, battery and use by fixed rules. No AI model is involved.", tradeoff: "It can slow heavy work, and it takes the CPU and GPU levels over.", lasts: "Until you stop it.", recovery: "Undo here, or stop Optimize.") { _ in .optimize(true) },
        .init(id: "stopOptimize", title: "Optimize", topic: .power, purpose: "Stops Optimize.", fields: [], catalog: nil, experimental: nil,
              effect: "Nothing adapts by itself any more, and its limits end.", tradeoff: "What it held back is free again.", lasts: "Until it is started.", recovery: "Undo here.") { _ in .optimize(false) },
        .init(id: "startSustainedPerformance", title: "Sustained performance", topic: .power, purpose: "High Power Mode where the Mac has it, Low Power Mode and limits off, for long heavy work. No clock is raised above what Apple built.", fields: [], catalog: "sustained", experimental: nil,
              effect: "The Mac can keep its speed longer under load.", tradeoff: "More heat, noise and power use.", lasts: "Until you switch it off or PerfLimiter quits.", recovery: "Undo here, or switch it off.") { _ in .sustained(true) },
        .init(id: "stopSustainedPerformance", title: "Sustained performance", topic: .power, purpose: "Switches Sustained performance off.", fields: [], catalog: "sustained", experimental: nil,
              effect: "Energy mode, fans and GPU memory go back to what they were.", tradeoff: "Long heavy work may slow down.", lasts: "Until it is switched on.", recovery: "Undo here.") { _ in .sustained(false) },
        .init(id: "setBrightnessCeiling", title: "Brightness ceiling", topic: .power, purpose: "Highest brightness of the built-in display while limits or Optimize are on.", fields: [.init("percent", .whole(10...100, step: 5))], catalog: "brightness", experimental: nil,
              effect: "The built-in display is not brighter than this while limits are on.", tradeoff: "A dimmer screen. Changing the brightness yourself ends it.", lasts: "Until you switch it off.", recovery: "Undo here, or change the brightness yourself.") { $0.whole("percent").map { .brightness($0) } },
        .init(id: "removeBrightnessCeiling", title: "Brightness ceiling", topic: .power, purpose: "Switches the brightness ceiling off.", fields: [], catalog: "brightness", experimental: nil,
              effect: "Your brightness from before is back.", tradeoff: "A brighter screen uses more power.", lasts: "Until you switch it on.", recovery: "Undo here.") { _ in .brightness(nil) },
        .init(id: "keepAwake", title: "Keep awake", topic: .power, purpose: "Keeps the Mac from sleeping when idle, for this many minutes.", fields: [.init("minutes", .whole(5...720, step: 1))], catalog: nil, experimental: nil,
              effect: "The Mac does not go to sleep by itself.", tradeoff: "An awake Mac uses more energy. Closing the lid still puts it to sleep.", lasts: "For the time you chose.", recovery: "Undo here, or end Keep awake.") { $0.whole("minutes").map { .keepAwake(minutes: $0) } },
        .init(id: "endKeepAwake", title: "Keep awake", topic: .power, purpose: "Lets the Mac sleep again.", fields: [], catalog: nil, experimental: nil,
              effect: "macOS decides again when the Mac sleeps.", tradeoff: "Long jobs can be interrupted by sleep.", lasts: "Until you start it again.", recovery: "Undo here.") { _ in .keepAwake(minutes: nil) },
        .init(id: "startGoal", title: "Goal", topic: .goals, purpose: "A ready goal for what the person is about to do. Best answer to a wish like “make it quieter” or “I am going to play”. It sets levels, Keep awake and Never pause together and puts everything back at its end.",
              fields: [.init("goal", .choice(["localAI", "softwareDevelopment", "gaming", "quiet", "videoRendering", "batteryDeadline"])), .init("minutes", .whole(5...1440, step: 1), needed: false)], catalog: nil, experimental: nil,
              effect: "The changes below, together.", tradeoff: "See the changes below.", lasts: "Until its time is over or you stop it.", recovery: "Undo here, or Stop on the Goals page. What it changed goes back.") { f in
                  let tasks: [String: GoalTask] = ["localAI": .localAI, "softwareDevelopment": .build, "gaming": .gaming, "quiet": .quiet, "videoRendering": .videoExport, "batteryDeadline": .batteryDeadline]
                  return f.texts["goal"].flatMap { tasks[$0] }.map { .goal($0, minutes: f.whole("minutes")) } },
        .init(id: "startSavedGoal", title: "Goal", topic: .goals, purpose: "Starts one of the goals the person saved, as it is.", fields: [.init("name", .name)], catalog: nil, experimental: nil,
              effect: "The changes below, together.", tradeoff: "See the changes below.", lasts: "As the goal says.", recovery: "Undo here, or Stop on the Goals page.") { f in f.texts["name"].map { .savedGoal($0) } },
        .init(id: "stopGoal", title: "Goal", topic: .goals, purpose: "Ends the goal that is running.", fields: [], catalog: nil, experimental: nil,
              effect: "What the goal changed goes back.", tradeoff: "What it held back is free again.", lasts: "At once.", recovery: "Start the goal again.") { _ in .goalEnd },
    ]
    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    public static func entry(_ id: String) -> AssistantEntry? { byID[id] }

    /// What people ask for and no app can do on Apple silicon, with what comes closest.
    public static let impossible: [(what: String, why: String, instead: String)] = [
        ("CPU clock speed (frequency)", "macOS and the chip decide it; there is no control for it", "the CPU level or a budget for one app"),
        ("voltage", "Apple silicon has no control for it", "the GPU level"),
        ("overclocking", "no clock can be raised above what Apple built", "Sustained performance"),
        ("a GPU limit for one app", "macOS has no such control", "the GPU level for the whole Mac"),
        ("the Neural Engine", "macOS has no control for it; only its power can be read", "nothing"),
    ]
}

/// What a model wrote, taken apart: the words for the person, and at most one card of proposals.
public struct AssistantReply: Equatable, Sendable {
    public var text: String
    public var actions: [AssistantAction] = []
    /// Why something that looked like a proposal was refused. Nothing of it is used then.
    public var refused: String?
    public var isEmpty: Bool { text.isEmpty && actions.isEmpty && refused == nil }
}

public enum AssistantReader {
    /// The fence the model is asked to use around its data.
    public static let fence = "```perflimiter"
    static let mostBytes = 4096, mostActions = 5

    /// The words that may be shown while the model is still writing: nothing from the beginning of the data on.
    public static func visible(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "\u{FFFD}", with: "")      // a letter the model did not finish
        if let r = start(of: s) { s = String(s[..<r]) }
        else {
            // The beginning of a fence that is not complete yet.
            let tail = s.suffix(fence.count)
            if let i = tail.firstIndex(of: "`"), fence.hasPrefix(tail[i...].lowercased()) || "```json".hasPrefix(tail[i...].lowercased()) { s = String(s[..<i]) }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Where the data begins: its fence, a fence of plain JSON, or a bare object that begins like a proposal.
    static func start(of s: String) -> String.Index? {
        let marks = [fence, "```json", "```\n{"].compactMap { s.range(of: $0, options: .caseInsensitive)?.lowerBound }
        let bare = s.range(of: #"\{\s*"(kind|action|actions)"\s*:"#, options: .regularExpression)?.lowerBound
        return (marks + (bare.map { [$0] } ?? [])).min()
    }

    public static func read(_ raw: String) -> AssistantReply {
        let raw = raw.replacingOccurrences(of: "\u{FFFD}", with: "")
        guard let at = start(of: raw) else { return AssistantReply(text: raw.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let text = String(raw[..<at]).trimmingCharacters(in: .whitespacesAndNewlines)
        var rest = String(raw[at...])
        if rest.hasPrefix("```") {
            guard let line = rest.firstIndex(of: "\n") else { return AssistantReply(text: text, refused: "The proposal is not complete.") }
            rest = String(rest[rest.index(after: line)...])
            guard let end = rest.range(of: "```") else { return AssistantReply(text: text, refused: "The proposal is not complete.") }
            let after = String(rest[end.upperBound...])
            if start(of: after) != nil { return AssistantReply(text: text, refused: "The answer holds more than one proposal block.") }
            rest = String(rest[..<end.lowerBound])
        }
        do { return AssistantReply(text: text, actions: try actions(rest)) }
        catch let p as StrictJSON.Problem { return AssistantReply(text: text, refused: p.text) }
        catch { return AssistantReply(text: text, refused: "The proposal could not be read.") }
    }

    /// `{"kind":"proposal","action":…}` or `{"kind":"proposal","actions":[{"action":…}, …]}`.
    static func actions(_ json: String) throws -> [AssistantAction] {
        func fail(_ t: String) -> StrictJSON.Problem { StrictJSON.Problem(text: t) }
        guard json.utf8.count <= mostBytes else { throw fail("The proposal is too long.") }
        guard case .object(var o) = try StrictJSON.parse(Data(json.utf8)) else { throw fail("The proposal is not one JSON object.") }
        guard o.removeValue(forKey: "kind") == .string("proposal") else { throw fail("The proposal has no “kind” that is known.") }
        guard let list = o.removeValue(forKey: "actions") else { return [try action(o)] }
        guard o.isEmpty else { throw fail("The proposal has the unknown field “\(o.keys.sorted()[0].shown)”.") }
        guard case .array(let all) = list, !all.isEmpty else { throw fail("The list of actions is empty.") }
        guard all.count <= mostActions else { throw fail("At most \(mostActions) changes fit into one proposal.") }
        let out = try all.map { v -> AssistantAction in
            guard case .object(let one) = v else { throw fail("An action is not a JSON object.") }
            return try action(one)
        }
        var seen: Set<String> = []
        for a in out where !seen.insert(a.control).inserted { throw fail("The proposal changes the same control twice.") }
        return out
    }
    static func action(_ given: [String: StrictJSON]) throws -> AssistantAction {
        func fail(_ t: String) -> StrictJSON.Problem { StrictJSON.Problem(text: t) }
        var o = given
        guard case .string(let id)? = o.removeValue(forKey: "action") else { throw fail("The proposal names no action.") }
        guard let e = AssistantBook.entry(id) else { throw fail("PerfLimiter has no action “\(id.shown)”.") }
        var f = AssistantFields()
        for x in e.fields {
            guard let v = o.removeValue(forKey: x.name) else { if x.needed { throw fail("\(e.title): “\(x.name)” is missing.") }; continue }
            switch (x.kind, v) {
            case (.whole(let r, let step), .number(let d, isInteger: true)):
                let n = NSDecimalNumber(decimal: d)
                guard d >= Decimal(r.lowerBound), d <= Decimal(r.upperBound) else { throw fail("\(e.title): \(n) is outside \(r.lowerBound) to \(r.upperBound).") }
                guard n.intValue % step == 0 else { throw fail("\(e.title): \(n) is not a step of \(step).") }
                f.numbers[x.name] = d
            case (.decimal(let r), .number(let d, _)):
                guard r.contains(NSDecimalNumber(decimal: d).doubleValue) else { throw fail("\(e.title): \(NSDecimalNumber(decimal: d)) is outside \(r.lowerBound) to \(r.upperBound).") }
                f.numbers[x.name] = d
            case (.choice(let c), .string(let s)):
                guard c.contains(s) else { throw fail("\(e.title): “\(s.shown)” is not one of the choices.") }
                f.texts[x.name] = s
            case (.name, .string(let s)):
                guard !s.isEmpty, s.count <= 100, !s.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw fail("\(e.title): the name is empty or not valid.") }
                f.texts[x.name] = s
            default: throw fail("\(e.title): “\(x.name)” has the wrong kind of value.")
            }
        }
        if let extra = o.keys.sorted().first { throw fail("\(e.title): the unknown field “\(extra.shown)”.") }
        guard let a = e.make(f) else { throw fail("\(e.title): the values do not fit together.") }
        return a
    }
}

extension AssistantAction {
    /// Its entry in the book.
    public var entry: AssistantEntry {
        let id: String
        switch self {
        case .cpuLevel: id = "setCPULevel"
        case .gpuLevel: id = "setGPULevel"
        case .limitsOff: id = "removeLimits"
        case .gpuMemory(let g): id = g == nil ? "automaticGPUMemory" : "setGPUMemory"
        case .fans(let r): id = r == nil ? "setFanMode" : "setFanSpeed"
        case .chargeLimit: id = "setChargeLimit"
        case .chargeStop: id = "stopCharging"
        case .chargeResume: id = "resumeCharging"
        case .chargeFullOnce(let on): id = on ? "chargeToFullOnce" : "cancelFullCharge"
        case .chargeReminder(let p): id = p == nil ? "removeChargeReminder" : "setChargeReminder"
        case .appCPU: id = "setAppCPUBudget"
        case .appCPUEnd: id = "releaseAppCPUBudget"
        case .appCPUEndAll: id = "releaseAllAppCPUBudgets"
        case .appMemory(_, let g): id = g == nil ? "removeAppMemoryAlert" : "setAppMemoryAlert"
        case .profile(let n): id = n == nil ? "leaveProfile" : "useProfile"
        case .optimize(let on): id = on ? "startOptimize" : "stopOptimize"
        case .sustained(let on): id = on ? "startSustainedPerformance" : "stopSustainedPerformance"
        case .brightness(let p): id = p == nil ? "removeBrightnessCeiling" : "setBrightnessCeiling"
        case .keepAwake(let m): id = m == nil ? "endKeepAwake" : "keepAwake"
        case .goal: id = "startGoal"
        case .savedGoal: id = "startSavedGoal"
        case .goalEnd: id = "stopGoal"
        }
        return AssistantBook.byID[id]!
    }
    /// Two actions with the same control contradict each other in one proposal, and what owns the CPU and GPU levels is one control as well.
    public var control: String {
        switch self {
        case .cpuLevel: return "cpu"
        case .gpuLevel: return "gpu"
        case .limitsOff, .profile, .optimize, .sustained, .goal, .savedGoal, .goalEnd: return "levels"
        case .gpuMemory: return "gpuMemory"
        case .fans: return "fans"
        case .chargeLimit, .chargeStop, .chargeResume, .chargeFullOnce: return "charge"
        case .chargeReminder: return "reminder"
        case .appCPU(let a, _, _), .appCPUEnd(let a): return "app:" + a.lowercased()
        case .appCPUEndAll: return "app:"
        case .appMemory(let a, _): return "alert:" + a.lowercased()
        case .brightness: return "brightness"
        case .keepAwake: return "awake"
        }
    }
    /// It hands something back to macOS or ends something, which no question about an experimental control holds up.
    public var handsBack: Bool {
        switch self {
        case .cpuLevel(let p), .gpuLevel(let p), .chargeLimit(let p): return p >= 100
        case .gpuMemory(let v): return v == nil
        case .fans(let v): return v == nil
        case .limitsOff, .chargeResume, .appCPUEnd, .appCPUEndAll, .goalEnd: return true
        case .optimize(let on), .sustained(let on), .chargeFullOnce(let on): return !on
        case .chargeReminder(let v), .brightness(let v), .keepAwake(let v): return v == nil
        case .appMemory(_, let g): return g == nil
        case .profile(let n): return n == nil
        case .chargeStop, .appCPU, .goal, .savedGoal: return false
        }
    }
    /// The question about an undocumented control that has to be answered first.
    public var asks: ExperimentalControl? { handsBack ? nil : entry.experimental }
}

/// Which of the two a message is. Asking what something would do is no wish to have it done: a proposal that comes with such an answer is
/// kept folded until the person asks for it.
public enum AssistantIntent {
    /// The one number the user wrote for this field, like the 67 in "limit it to 67 %". nil when there is none, or more than one.
    public static func wished(_ field: String, in text: String) -> Double? {
        let number = #"(\d{1,5}(?:[.,]\d{1,2})?)"#
        var text = text
        for (n, w) in ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"].enumerated() { text = text.replacingOccurrences(of: "\\b\(w)\\b", with: "\(n + 1)", options: [.regularExpression, .caseInsensitive]) }
        let p: String; var each = 1.0
        switch field {
        // "It is at 60 %" tells and does not ask.
        case "percent": p = #"(?<!\b(?:is|am|are|was|now|currently)\s)(?<!\b(?:is|am|are|was|now|currently) at\s)\b"# + number + #"\s*(?:%|percent)"#
        case "rpm": p = number + #"\s*(?:rpm|turns)"#
        case "gigabytes": p = number + #"\s*(?:gb|gigabytes?)\b"#
        case "minutes":
            if text.range(of: #"\bhours?\b"#, options: [.regularExpression, .caseInsensitive]) != nil { guard text.range(of: #"\d\s*min"#, options: .regularExpression) == nil else { return nil }; p = number + #"\s*hours?\b"#; each = 60 } else { p = number + #"\s*(?:min|minutes?)\b"# }
        case "cores": p = number + #"\s*(?:cpu )?cores?\b"#
        default: return nil
        }
        guard let r = try? NSRegularExpression(pattern: p, options: .caseInsensitive) else { return nil }
        let all = r.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in Range(m.range(at: 1), in: text).flatMap { Double(text[$0].replacingOccurrences(of: ",", with: ".")) } }
        return all.count == 1 ? all[0] * each : nil
    }
    /// The model's action with the number the user wrote, where the model wrote another one, and the sentence that says so. A number this field
    /// cannot have is not rounded: then the action is dropped, with the reason.
    public static func holding(_ a: AssistantAction, to text: String) -> (action: AssistantAction?, note: String?) {
        for f in a.entry.fields {
            guard let mine = a.number(f.name), let theirs = wished(f.name, in: text), mine != theirs else { continue }
            func w(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }
            let unit = ["percent": " %", "rpm": " rpm", "gigabytes": " GB", "minutes": " minutes", "cores": theirs == 1 ? " core" : " cores"][f.name] ?? ""
            let takes: Bool
            switch f.kind {
            case .whole(let r, let step): takes = theirs == theirs.rounded() && r.contains(Int(theirs)) && (Int(theirs) - r.lowerBound) % step == 0
            case .decimal(let r): takes = r.contains(theirs)
            default: takes = false
            }
            guard takes else { return (nil, "\(a.entry.title): you wrote \(w(theirs))\(unit), which is not available. The model offered \(w(mine))\(unit) instead, so nothing is proposed. Possible is \(f.words).") }
            return (a.turning(f.name, to: theirs), "The model wrote \(w(mine))\(unit). The card has the \(w(theirs))\(unit) you wrote.")
        }
        return (a, nil)
    }
    /// A small model mixes up which way makes fans quieter. Whoever asks for quiet gets no faster fans, and whoever asks for a cooler Mac no slower
    /// ones, unless that very speed was written. `fansNow` is the fastest fan.
    public static func sensible(_ a: AssistantAction, for text: String, fansNow: Double?) -> (action: AssistantAction?, note: String?) {
        guard case .fans(let r?) = a, let now = fansNow, wished("rpm", in: text) == nil else { return (a, nil) }
        let t = text.lowercased(), v = Double(r); func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        let quiet = has(#"\b(quiet|quieter|silent|silence|loud|louder|noise|noisy|slower)\b"#), cool = has(#"\b(cool|cooler|cooling|hot|hotter|heat|overheat\w*|warm|faster)\b"#)
        func w(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(0))) }
        if quiet, !cool, v > now + 50 { return (nil, "Fans: the model offered \(w(v)) rpm. They turn at \(w(now)) rpm now, so that would be louder, and it is not proposed. Less work for the CPU or the GPU makes them quieter.") }
        if cool, !quiet, v < now - 50 { return (nil, "Fans: the model offered \(w(v)) rpm. They turn at \(w(now)) rpm now, so that would make the Mac warmer, and it is not proposed.") }
        return (a, nil)
    }
    /// The GPU level is for the whole Mac. Said on the card when the request names an app.
    public static func wholeMac(_ a: AssistantAction, for text: String, apps: [String]) -> String? {
        guard case .gpuLevel(let p) = a, p < 100, let n = apps.first(where: { $0.count > 2 && text.range(of: #"(?<!\w)"# + NSRegularExpression.escapedPattern(for: $0) + #"(?!\w)"#, options: [.regularExpression, .caseInsensitive]) != nil }) else { return nil }
        return "This GPU level is for the whole Mac and every app, not for \(n) alone. macOS has no GPU limit for one app."
    }
    private static let asking = #"^\s*(what|why|how|when|which|who|where|is|are|does|do|did|can|could|should|would|will|explain|tell me|describe|compare)\b"#
    /// "Can you limit…", "could you make…": a request in the shape of a question.
    private static let request = #"\b(can|could|would|will) you\b|\bplease\b|\bdo it\b|\bgo ahead\b"#
    private static let aboutIt = #"\b(what (happens|would happen|does it (do|mean))|what if|if i|should i|why|explain|how (does|do|much|many|hot|fast|long)|is it (safe|good|bad|ok))\b"#
    /// "Do it.", "Yes", "Go ahead": meant for the card that is there already. It only opens it: Apply Changes is still a press.
    public static func goesAhead(_ text: String) -> Bool {
        text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .range(of: #"^(yes|ok|okay|sure|please|yes please|(yes |ok |okay |please )?(do (it|that|this)|go ahead|apply (it|that|this)|make it so))( please| now)?$"#, options: .regularExpression) != nil
    }
    public static func onlyAsks(_ text: String) -> Bool {
        let t = text.lowercased()
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has(request) { return has(#"\b(explain|tell me|what (happens|would happen))\b"#) }
        return has(aboutIt) || (has(asking) && t.contains("?"))
    }
}

/// A number of a proposal that can be changed by hand on its card.
public struct AssistantKnob: Equatable, Sendable, Identifiable {
    public var id: String, title: String, unit: String, value: Double, range: ClosedRange<Double>, step: Double
    /// Set where only these values exist.
    public var only: [Double]?
    public init(id: String, title: String, unit: String, value: Double, range: ClosedRange<Double>, step: Double, only: [Double]? = nil) { self.id = id; self.title = title; self.unit = unit; self.value = value; self.range = range; self.step = step; self.only = only }
}
extension AssistantAction {
    /// The number in a field of this action.
    func number(_ field: String) -> Double? {
        switch (self, field) {
        case (.cpuLevel(let p), "percent"), (.gpuLevel(let p), "percent"), (.chargeLimit(let p), "percent"): return Double(p)
        case (.chargeReminder(let p), "percent"), (.brightness(let p), "percent"): return p.map(Double.init)
        case (.gpuMemory(let g), "gigabytes"): return g.map(Double.init)
        case (.appMemory(_, let g), "gigabytes"): return g
        case (.fans(let r), "rpm"): return r.map(Double.init)
        case (.appCPU(_, let c, _), "cores"): return c
        case (.appCPU(_, _, let m), "minutes"), (.keepAwake(let m), "minutes"), (.goal(_, let m), "minutes"): return m.map(Double.init)
        default: return nil
        }
    }
    /// The same action with one number changed. The preview then checks it like the first one.
    public func turning(_ knob: String, to v: Double) -> AssistantAction {
        let n = Int(v.rounded())
        switch (self, knob) {
        case (.cpuLevel, "percent"): return .cpuLevel(n)
        case (.gpuLevel, "percent"): return .gpuLevel(n)
        case (.gpuMemory, "gigabytes"): return .gpuMemory(gigabytes: n)
        case (.fans, "rpm"): return .fans(rpm: n)
        case (.chargeLimit, "percent"): return .chargeLimit(n)
        case (.chargeReminder, "percent"): return .chargeReminder(n)
        case (.appCPU(let a, _, let m), "cores"): return .appCPU(app: a, cores: v, minutes: m)
        case (.appCPU(let a, let c, _), "minutes"): return .appCPU(app: a, cores: c, minutes: n)
        case (.appMemory(let a, _), "gigabytes"): return .appMemory(app: a, gigabytes: v)
        case (.brightness, "percent"): return .brightness(n)
        case (.keepAwake, "minutes"): return .keepAwake(minutes: n)
        case (.goal(let t, _), "minutes"): return .goal(t, minutes: n)
        default: return self
        }
    }
}
