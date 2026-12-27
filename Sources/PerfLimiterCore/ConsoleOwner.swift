// ConsoleOwner.swift — what happens to the Mac-wide limits when another person takes the screen
// (fast user switching). App budgets already end then (AppRules.swift); the Mac-wide limits, the
// fans and the GPU memory size do the same: they are handed back, and nothing turns them on again
// by itself. A login window alone changes nothing.
import Foundation

public struct ConsoleOwner: Equatable, Sendable {
    /// Whose the screen is, seen from one user. `nobody` = the login window.
    public enum Screen: Equatable, Sendable { case mine, nobody, another }
    public static func screen(of user: UInt32, console: UInt32?) -> Screen {
        guard let console else { return .nobody }
        return console == user ? .mine : .another
    }
    /// Whether the app of `user` may switch something on: only for the person at the screen. Root may
    /// always. System accounts below 501 never count as "at the screen", so they are not held to it
    /// while nobody else is.
    public static func maySwitchOn(user: UInt32, console: UInt32?) -> Bool {
        switch screen(of: user, console: console) {
        case .mine: return true
        case .nobody: return user < 501
        case .another: return user == 0
        }
    }

    /// Whether the app of `user` may switch off what `owner` has on. An app that is still running for
    /// somebody who is not at the screen (a check that ends, a profile, its settings being stored) must
    /// not end the limits of the person who is. Without a known owner, and for the owner, always.
    public static func maySwitchOff(user: UInt32, console: UInt32?, owner: UInt32?) -> Bool {
        guard let owner, owner != user, user != 0 else { return true }
        return screen(of: user, console: console) == .mine
    }

    /// Who was at the screen when the limits now held were switched on.
    public private(set) var uid: UInt32?
    public init() {}
    /// Limits resumed after a restart still belong to the person who switched them on.
    public init(uid: UInt32) { self.uid = uid }

    /// With a request that switches something on. The first one names the owner.
    public mutating func claim(console: UInt32?) { if uid == nil { uid = console } }

    /// True when a different person is at the screen: hand everything back. Forgets the owner then.
    public mutating func changed(console: UInt32?) -> Bool {
        guard let console, let uid, console != uid else { claim(console: console); return false }
        self.uid = nil
        return true
    }

    /// The limits were switched off.
    public mutating func clear() { uid = nil }
}

/// The app connections that are alive, by user. With two people logged in both can have PerfLimiter
/// open, but only the app of the limits' owner keeps them alive: they end when that person's last
/// app is gone, whoever else's apps are still there.
public struct AppSessions: Equatable, Sendable {
    private var count: [UInt32: Int] = [:]
    public init() {}

    public mutating func connected(_ uid: UInt32) { count[uid, default: 0] += 1 }

    /// True when the limits are to be given back: the owner's last app is gone, or no app is left at
    /// all. With no known owner only the latter counts.
    public mutating func disconnected(_ uid: UInt32, owner: UInt32?) -> Bool {
        if let n = count[uid] { count[uid] = n > 1 ? n - 1 : nil }
        return count.isEmpty || (uid == owner && count[uid] == nil)
    }

    /// Whether a heartbeat from this user's app may extend the authorization.
    public static func mayExtend(_ uid: UInt32, owner: UInt32?) -> Bool { owner == nil || uid == owner || uid == 0 }
}
