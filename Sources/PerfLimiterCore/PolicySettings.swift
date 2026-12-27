// PolicySettings.swift: the Optimize thresholds a person can edit and save, and what the saved
// state (Disabled, Preview, On) lets the policy do. Pure except for one small file at a path the
// caller chooses. Nothing here writes to the Mac.
import Foundation

public extension PolicyConfig {
    /// The nearest sensible configuration: levels in order, each exit above its entry, GPU and
    /// brightness never more generous deeper down and never below their floors.
    func validated() -> PolicyConfig {
        func clamp<T: Comparable>(_ v: T, _ low: T, _ high: T) -> T { min(max(v, low), max(low, high)) }
        func number(_ v: Double, _ fallback: Double) -> Double { v.isFinite ? v : fallback }
        let d = PolicyConfig()
        var c = self
        c.reserveAt = clamp(number(reserveAt, d.reserveAt), 1, 80)
        c.saverAt = clamp(number(saverAt, d.saverAt), c.reserveAt + 2, 85)
        c.balancedAt = clamp(number(balancedAt, d.balancedAt), c.saverAt + 2, 90)
        c.reserveExit = clamp(number(reserveExit, d.reserveExit), c.reserveAt + 1, c.saverAt)
        c.saverExit = clamp(number(saverExit, d.saverExit), c.saverAt + 1, c.balancedAt)
        c.balancedExit = clamp(number(balancedExit, d.balancedExit), c.balancedAt + 1, 95)
        c.gpuBalanced = clamp(gpuBalanced, 10, 100)
        c.gpuSaver = clamp(gpuSaver, 10, c.gpuBalanced)
        c.gpuReserve = clamp(gpuReserve, 10, c.gpuSaver)
        c.brightnessBalanced = clamp(number(brightnessBalanced, d.brightnessBalanced), 25, 100)
        c.brightnessSaver = clamp(number(brightnessSaver, d.brightnessSaver), 25, c.brightnessBalanced)
        c.brightnessReserve = clamp(number(brightnessReserve, d.brightnessReserve), 25, c.brightnessSaver)
        c.confirmSeconds = clamp(number(confirmSeconds, d.confirmSeconds), 0, 600)
        c.dwellSeconds = clamp(number(dwellSeconds, d.dwellSeconds), 0, 600)
        c.sourceDebounceSeconds = clamp(number(sourceDebounceSeconds, d.sourceDebounceSeconds), 0, 600)
        c.gpuDesk = clamp(gpuDesk, 10, 100)
        c.brightnessDesk = clamp(number(brightnessDesk, d.brightnessDesk), 25, 100)
        c.expiresAfterMinutes = clamp(number(expiresAfterMinutes, d.expiresAfterMinutes), 0, 1440)
        return c
    }
}

private struct Name: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

public extension PolicyConfig {
    /// A saved file need not name every threshold: a missing one keeps its default, and one this
    /// version does not know is ignored.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: Name.self)
        func read<T: Decodable>(_ name: String, _ path: WritableKeyPath<PolicyConfig, T>) throws {
            if let v = try c.decodeIfPresent(T.self, forKey: Name(name)) { self[keyPath: path] = v }
        }
        try read("balancedAt", \.balancedAt); try read("saverAt", \.saverAt); try read("reserveAt", \.reserveAt)
        try read("balancedExit", \.balancedExit); try read("saverExit", \.saverExit); try read("reserveExit", \.reserveExit)
        try read("gpuBalanced", \.gpuBalanced); try read("gpuSaver", \.gpuSaver); try read("gpuReserve", \.gpuReserve)
        try read("brightnessBalanced", \.brightnessBalanced); try read("brightnessSaver", \.brightnessSaver)
        try read("brightnessReserve", \.brightnessReserve)
        try read("confirmSeconds", \.confirmSeconds); try read("dwellSeconds", \.dwellSeconds)
        try read("sourceDebounceSeconds", \.sourceDebounceSeconds)
        try read("gpuDesk", \.gpuDesk); try read("brightnessDesk", \.brightnessDesk)
        try read("expiresAfterMinutes", \.expiresAfterMinutes)
    }
}

public enum OptimizeActivation: String, Codable, Sendable, CaseIterable {
    /// Nothing is proposed, and anything Optimize holds is given back.
    case disabled
    /// What it would do is worked out and shown. Nothing is changed.
    case preview
    /// It acts, on the approved controls only.
    case on
}

/// One evaluation: `applies` is false when the decision is only to be shown.
public struct OptimizeStep: Equatable, Sendable {
    public var decision: Decision
    public var applies: Bool
}

public struct OptimizeSettings: Equatable, Sendable {
    public var activation: OptimizeActivation = .preview
    public var thresholds = PolicyConfig()
    /// Nothing is approved on a fresh install.
    public var allowed: Set<OptimizeControl> = []
    public init() {}

    public func evaluate(_ input: PolicyInput, state: inout PolicyState) -> OptimizeStep {
        var i = input
        i.allowed = input.allowed.intersection(allowed)
        switch activation {
        case .disabled:
            state = PolicyState()
            let release = OptimizeControl.allCases.map { ProposedAction(control: $0, value: nil, reason: "Optimize is disabled", tradeoff: "none") }
            return OptimizeStep(decision: Decision(band: .normal, changed: false, announce: nil, actions: release, skipped: [],
                                                   reduceOwnWork: i.thermal == .serious || i.thermal == .critical,
                                                   why: "Optimize is disabled."), applies: true)
        case .preview:
            var scratch = PolicyState()                 // a preview never moves the real state
            return OptimizeStep(decision: Policy.evaluate(i, state: &scratch, config: thresholds.validated()), applies: false)
        case .on:
            return OptimizeStep(decision: Policy.evaluate(i, state: &state, config: thresholds.validated()), applies: true)
        }
    }
}

extension OptimizeSettings: Codable {
    private enum Keys: String, CodingKey { case activation, thresholds, allowed }
    /// Missing or unknown entries take their defaults, so an older or newer file still loads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        activation = (try c.decodeIfPresent(String.self, forKey: .activation)).flatMap(OptimizeActivation.init) ?? .preview
        thresholds = try c.decodeIfPresent(PolicyConfig.self, forKey: .thresholds) ?? PolicyConfig()
        allowed = Set((try c.decodeIfPresent([String].self, forKey: .allowed) ?? []).compactMap(OptimizeControl.init))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(activation, forKey: .activation)
        try c.encode(thresholds, forKey: .thresholds)
        try c.encode(allowed.map(\.rawValue).sorted(), forKey: .allowed)
    }
}

/// The ticked controls as 2.5.0 and earlier keep them. Written along with the file, so that going back
/// to such a version does not bring back a tick that was taken away since.
public enum OptimizeTicks {
    public static let key = "optimizeAllowed"
    public static func read(_ d: UserDefaults) -> Set<OptimizeControl>? {
        d.stringArray(forKey: key).map { Set($0.compactMap(OptimizeControl.init)) }
    }
    public static func write(_ ticks: Set<OptimizeControl>, _ d: UserDefaults) { d.set(ticks.map(\.rawValue).sorted(), forKey: key) }
}

public struct OptimizeSettingsStore: Sendable {
    public let url: URL
    public init(path: String) { url = URL(fileURLWithPath: path) }

    /// A file that cannot be read gives the defaults and a sentence; it is not overwritten here.
    /// Saved "On" comes back as Preview: Optimize never starts by itself.
    public func load() -> (settings: OptimizeSettings, problem: String?) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (OptimizeSettings(), nil) }
        do {
            var s = try JSONDecoder().decode(OptimizeSettings.self, from: Data(contentsOf: url))
            if s.activation == .on { s.activation = .preview }
            s.thresholds = s.thresholds.validated()
            return (s, nil)
        } catch { return (OptimizeSettings(), "The saved Optimize settings could not be read, so the defaults are shown.") }
    }
    /// Returns what was stored (the thresholds validated).
    @discardableResult
    public func save(_ settings: OptimizeSettings) throws -> OptimizeSettings {
        var s = settings
        s.thresholds = s.thresholds.validated()
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        try enc.encode(s).write(to: url, options: .atomic)
        return s
    }
}
