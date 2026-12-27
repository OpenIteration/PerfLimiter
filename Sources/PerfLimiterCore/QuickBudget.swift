// QuickBudget.swift — the one-step "at most one core" budget for a while, for one app or several.
// It is an ordinary app budget with a time limit; nothing here has its own way of slowing an app.
import Foundation

public enum QuickBudget {
    public static let cores = 1.0
    public static let lengths: [(title: String, seconds: Double)] = [("15 minutes", 900), ("1 hour", 3600)]
    public static let honest = "The app is paused often enough to use about one core at most. It can feel slow, sound and video can break up, and this cannot guarantee that memory use goes down. It ends by itself."

    public struct Choice: Equatable, Sendable {
        public var key: String, name: String
        /// What it uses now, in cores; nil = not measured.
        public var usingCores: Double?
        /// Why it can never have a budget, if so.
        public var protected: String?
        public var hasBudget: Bool
        public init(key: String, name: String, usingCores: Double?, protected: String?, hasBudget: Bool) {
            self.key = key; self.name = name; self.usingCores = usingCores; self.protected = protected; self.hasBudget = hasBudget
        }
    }

    /// Why this app cannot be offered one, or nil. An app with a budget is left as the person set it.
    public static func refusal(_ c: Choice, helperCanBudget: Bool) -> String? {
        if let why = c.protected { return why }
        if !helperCanBudget { return "App budgets need the helper, which cannot take one just now." }
        if c.hasBudget { return "It already has a budget. Change that one instead." }
        return nil
    }

    public struct Row: Equatable, Sendable { public var key: String; public var text: String; public var applies: Bool }

    /// What applying to the chosen apps would do, one line each, in the order given. Apps beyond
    /// the number that can have a budget at once are named as left out.
    public static func preview(_ apps: [Choice], chosen: Set<String>, helperCanBudget: Bool, budgetsInUse: Int) -> [Row] {
        var free = max(0, AppRuleBook.maxRules - budgetsInUse)
        return apps.filter { chosen.contains($0.key) }.map { c in
            if let why = refusal(c, helperCanBudget: helperCanBudget) { return Row(key: c.key, text: "\(c.name): left as it is. \(why)", applies: false) }
            guard free > 0 else { return Row(key: c.key, text: "\(c.name): left as it is. At most \(AppRuleBook.maxRules) apps can have a budget at once.", applies: false) }
            free -= 1
            let now = c.usingCores.map { String(format: "uses %.1f cores now", $0) } ?? "use not measured yet"
            return Row(key: c.key, text: "\(c.name): \(now), then at most 1 core", applies: true)
        }
    }
}
