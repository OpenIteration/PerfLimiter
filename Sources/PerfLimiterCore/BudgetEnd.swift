// BudgetEnd.swift: the words for when a timed app budget ends, before and after it does.
import Foundation

public enum BudgetEnd {
    /// For the text in front of Apply. `end` is the clock time, already formatted. The helper's clock stands still in sleep.
    public static func preview(app: String, endsAt end: String?) -> String {
        end.map { "It ends by itself at about \($0), later if the Mac sleeps." } ?? "It stays until \(app) quits or you release it."
    }

    /// What was given back, what never changed, and what the app used.
    public static func note(reason: String, app: String, budget: String?, protected: Int, alertStays: Bool,
                            coresBefore: Double?, coresDuring: (cores: Double, seconds: Double)?) -> String {
        var s = [reason.isEmpty ? "The time you chose is over." : reason]
        s.append("Released: \(budget.map { "the CPU budget of \($0) for \(app)" } ?? "the CPU budget for \(app)").")
        if protected > 0 { s.append("Exceptions: \(protected) protected process\(protected == 1 ? " was" : "es were") never paused.") }
        if alertStays { s.append("The memory alert is still on.") }
        switch (coresBefore, coresDuring) {
        case let (before?, during?):
            s.append(String(format: "Average CPU: %.1f cores before the limit, %.1f in its last %.0f seconds.", before, during.cores, during.seconds))
        case let (nil, during?):
            s.append(String(format: "Average CPU in its last %.0f seconds: %.1f cores; there is no reading from before the limit.", during.seconds, during.cores))
        default:
            s.append("CPU use was not measured: the list was closed.")
        }
        return s.joined(separator: " ")
    }
}
