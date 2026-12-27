// ConsoleUser.swift: who is at the screen. Only read.
import Foundation
import SystemConfiguration

/// The person logged in at the screen right now; nil at the login window and for system accounts.
public func consoleUser() -> uid_t? {
    var id: uid_t = 0
    guard let name = SCDynamicStoreCopyConsoleUser(nil, &id, nil) as String?, name != "loginwindow", !name.isEmpty, id >= 501 else { return nil }
    return id
}
