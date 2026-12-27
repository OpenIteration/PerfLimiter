// RemovalFlow.swift — the order in which "Disable" and "Uninstall" take PerfLimiter apart.
//
// Restore comes first. Nothing is removed while a setting is still waiting to be restored, and
// each step runs only when the one before it worked. The steps themselves are passed in, so the
// order can be checked without touching the Mac.
import Foundation
import PerfLimiterShared

/// What handing everything back came to.
enum RestoreResult: Equatable {
    case restored
    /// There is no helper, so only the app's own changes had to be undone.
    case noHelper
    case pending([String])
    case helperSilent
    /// The helper's record of its changes cannot be read: something may still be changed.
    case recordUnreadable

    var line: String {
        switch self {
        case .restored: return "Restored. macOS manages this Mac."
        case .noHelper: return "Restored. No helper is installed, so macOS manages performance and fans."
        case .pending(let what): return "Not everything is restored yet: \(what.joined(separator: ", ")). Press Retry under “What PerfLimiter has changed”."
        case .helperSilent: return "The helper is not answering, so what it holds could not be checked."
        case .recordUnreadable: return "\(ManagerLine.recordUnreadable)."
        }
    }
}

struct RemovalChoices: Equatable {
    var removeHelper = true
    var deleteHistory = false
    /// The choices and preferences PerfLimiter saved for this user. Kept unless ticked.
    var removeSettings = false
    /// Uninstall also removes the helper in every case and shows the app in the Finder at the end.
    var uninstall = false
}

enum RemovalResult: Equatable {
    case done
    case restorePending([String])
    case helperSilent
    case recordUnreadable
    case helperKept(cancelled: Bool, message: String)
    case loginKept(String)

    var line: String {
        switch self {
        case .done: return "Done."
        case .restorePending(let what):
            return "Nothing was removed: \(what.joined(separator: ", ")) could not be restored yet. Press Retry under “What PerfLimiter has changed”, then try again."
        case .helperSilent:
            return "Nothing was removed: the helper is not answering, so it cannot be confirmed that everything is restored. Tick “Remove the helper” to restore and remove it with your password."
        case .recordUnreadable:
            return "Nothing was removed. \(ManagerLine.recordUnreadable)."
        case .helperKept(true, _):
            return "The password prompt was cancelled. The helper, the login item and the history are all still there."
        case .helperKept(false, let why):
            return "The helper could not be removed, so the login item and the history were left alone. \(why)"
        case .loginKept(let why):
            return "macOS did not remove the login item: \(why) Remove PerfLimiter in System Settings → General → Login Items, then try again."
        }
    }
}

struct RemovalSteps {
    var restore: (@escaping (RestoreResult) -> Void) -> Void
    var helperInstalled: () -> Bool
    /// Success, and what the script said.
    var removeHelper: (@escaping (Bool, String) -> Void) -> Void
    var removeLogin: () throws -> Void
    var deleteHistory: () -> Void
    var removeSettings: () -> Void

    func run(_ choices: RemovalChoices, done: @escaping (RemovalResult) -> Void) {
        let removeIt = choices.removeHelper || choices.uninstall
        restore { restored in
            switch restored {
            case .pending(let what): done(.restorePending(what)); return
            // The uninstall script restores by itself and refuses to remove anything if it cannot.
            case .helperSilent where !removeIt: done(.helperSilent); return
            case .recordUnreadable where !removeIt: done(.recordUnreadable); return
            default: break
            }
            let finish = {
                do { try removeLogin() } catch { done(.loginKept(error.localizedDescription)); return }
                if choices.deleteHistory { deleteHistory() }
                if choices.removeSettings { removeSettings() }
                done(.done)
            }
            guard removeIt, helperInstalled() else { finish(); return }
            removeHelper { ok, output in
                // -128 is AppleScript's "the person pressed Cancel".
                guard ok, !helperInstalled() else { done(.helperKept(cancelled: output.contains("-128"), message: output.trimmingCharacters(in: .whitespacesAndNewlines))); return }
                finish()
            }
        }
    }
}

/// What "Also remove my settings" takes away: the preferences domain and PerfLimiter's own files
/// in the user's Application Support folder. History is its own choice and is not touched here.
struct SettingsRemoval {
    static let files = ["journal.json", "optimize.json", "profiles.json", "goals.json", "goals-damaged.json", "goal-on.json", "trials.json", "local-ai.json"]
    var directory: URL
    var removePreferences: () -> Void

    /// `days`: the history stays, so how long it is kept stays too. Without it the next start would go back
    /// to 7 days and drop everything older.
    static func clear(_ defaults: UserDefaults, domain: String, keepingHistoryFor days: Int?) {
        defaults.removePersistentDomain(forName: domain)
        if let days, days != 7 { defaults.set(days, forKey: "historyRetentionDays") }
    }

    func run() {
        removePreferences()
        for name in Self.files { try? FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }
        // The folder goes too once nothing else (kept history) is in it.
        if (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
