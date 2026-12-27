// GoalRun.swift: a goal that was started, and what giving it back means. It is written down before
// anything is changed, so that a crash cannot lose the setting from before. Only what the goal changed
// and nobody has changed since goes back; everything else is not its business. Pure.
import Foundation

public enum GoalEnding: String, Codable, Equatable, Sendable {
    case timeUp, stopped, changedByHand, limitsOff, replaced, released, quit, helperLost, otherPerson, adapter, interrupted, awakeOver

    public var words: String {
        switch self {
        case .timeUp: return "Its time was up."
        case .stopped: return "You stopped it."
        case .changedByHand: return "You changed the limits yourself, and that stays."
        case .limitsOff: return "The limits were switched off, and they stay off."
        case .replaced: return "You chose something else."
        case .released: return "Everything was released."
        case .quit: return "PerfLimiter was closed."
        case .helperLost: return "The helper stopped answering."
        case .otherPerson: return "Another person took the screen."
        case .adapter: return "The power adapter was connected."
        case .interrupted: return "PerfLimiter stopped before the goal had ended."
        case .awakeOver: return "Keep awake has ended, and that was all it changed."
        }
    }
    /// Somebody asked for this just now. Otherwise a control they took back in the meantime is not touched.
    public var byPerson: Bool { [.stopped, .changedByHand, .replaced, .released].contains(self) }
}

public struct GoalRun: Codable, Equatable, Sendable {
    /// As it was approved. Only its name may still change.
    public var goal: Goal
    /// Without Keep awake, whose end is put into words when it is shown: "tomorrow" is only true today.
    public private(set) var changes: [GoalChange]
    public let startedAt: Date
    public let endsAt: Date?
    /// The limits it goes back to, and as it set them.
    public private(set) var before: Levels
    public let left: Levels
    /// Names the goal put on "Never pause".
    public let addedNeverPause: [String]
    public let usesHelper: Bool
    /// The Keep awake that is the goal's own; nil when it has none.
    public var awakeUntil: Date?

    public init(_ p: GoalPlan, before: Levels, at now: Date) {
        goal = p.goal; changes = p.changes.filter { $0.what != GoalChange.awake }; startedAt = now; endsAt = p.endsAt
        self.before = before; left = p.levels; addedNeverPause = p.addsNeverPause; usesHelper = p.usesHelper
    }

    public var changedLevels: Bool { left != before }

    /// The profile under the goal is gone: it goes back to the person's own levels, and is counted from them.
    public mutating func lie(over own: Levels, in s: GoalSituation) {
        before = own
        changes = GoalPlanner.levelChanges(from: own, to: left, s) + changes.filter { $0.what.hasPrefix(GoalChange.neverPause) }
    }

    /// The limits are no longer as the goal set them. Limits it never touched are not its business.
    public func changed(_ now: Levels) -> GoalEnding? {
        guard changedLevels, now != left else { return nil }
        return left.on && !now.on ? .limitsOff : .changedByHand
    }

    /// What the limits go back to from `now`.
    public func handingBack(from now: Levels) -> Levels {
        guard changedLevels else { return now }
        if now == left { return before }
        // Switched off (or on) since: that stays, and the sliders nobody moved go back to where they were.
        if now.linked, left.linked, now.on == left.on { return now }                  // the one slider for both was moved
        if now.linked, !left.linked, now.on == left.on {
            // Linking makes the GPU follow the CPU. A CPU level that is still the goal's goes back, and the link stays.
            return now.cpu == left.cpu ? Levels(on: before.on, cpu: before.cpu, gpu: before.cpu, linked: true) : now
        }
        let sliders = (cpu: now.cpu == left.cpu ? before.cpu : now.cpu, gpu: now.gpu == left.gpu ? before.gpu : now.gpu)
        /// A link nobody touched comes back, but never turns a level moved by hand into a limit nobody chose.
        func levels(_ on: Bool, _ cpu: Int, _ gpu: Int) -> Levels {
            Levels(on: on, cpu: cpu, gpu: gpu, linked: (now.linked == left.linked ? before.linked : now.linked) && cpu == gpu)
        }
        if now.on != left.on { return levels(now.on, sliders.cpu, sliders.gpu) }
        // A limit moved by hand stays in force, so the other one goes back to what was in force before,
        // not to a slider position that was waiting with the limits off.
        let was = before.effective, is_ = now.effective, had = left.effective
        let cpu = is_.cpu == had.cpu ? was.cpu : is_.cpu, gpu = is_.gpu == had.gpu ? was.gpu : is_.gpu
        guard before.on || cpu < 100 || gpu < 100 else { return levels(false, sliders.cpu, sliders.gpu) }
        return levels(now.on, cpu, gpu)
    }

    /// The goal's own sliders or names are still there.
    public func isLeft(in now: Levels, neverPause: [String]) -> Bool {
        (left.cpu != before.cpu || left.gpu != before.gpu) && now.cpu == left.cpu && now.gpu == left.gpu || self.neverPause(from: neverPause) != neverPause
    }

    /// The names that go off the list again: only those the goal added and that are still on it.
    public func neverPause(from now: [String]) -> [String] {
        let mine = Set(addedNeverPause)
        return now.filter { !mine.contains($0) }
    }

    /// One sentence for the page and the history. App names stay out of the history.
    public func ended(_ why: GoalEnding) -> String { "“\(goal.name)” ended. \(why.words)" }
}
