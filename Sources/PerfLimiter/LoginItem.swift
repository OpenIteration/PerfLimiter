// LoginItem.swift — open at login: asked once, registered only when the person says yes.
//
// Earlier versions registered the login item by themselves at their first start. Nothing is
// registered now until "Continue" is pressed with the box ticked, or the switch in Settings is
// turned on. What the app shows is always what macOS reports, not what was asked for.
import Foundation
import ServiceManagement

enum LoginStatus: Equatable {
    case off
    case on
    /// Registered, but macOS will not start the app until the person allows it.
    case needsApproval

    var registered: Bool { self != .off }
    var line: String {
        switch self {
        case .off: return "PerfLimiter does not open at login."
        case .on: return "PerfLimiter opens at login."
        case .needsApproval: return "Not yet: macOS is waiting for you to allow PerfLimiter in System Settings → General → Login Items."
        }
    }
}

protocol LoginService {
    var status: LoginStatus { get }
    func register() throws
    func unregister() throws
}

struct SystemLoginService: LoginService {
    struct NotTheApp: LocalizedError { var errorDescription: String? { "Only the PerfLimiter app itself can open at login." } }
    /// macOS registers whatever program is running. A test runner or a bare copy would then open at every login.
    static func isApp(path: String, id: String?) -> Bool { path.hasSuffix(".app") && id == "com.perflimiter.app" }
    private var isApp: Bool { Self.isApp(path: Bundle.main.bundlePath, id: Bundle.main.bundleIdentifier) }

    var status: LoginStatus {
        guard isApp else { return .off }
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        default: return .off           // never registered, or removed
        }
    }
    func register() throws { guard isApp else { throw NotTheApp() }; try SMAppService.mainApp.register() }
    func unregister() throws { guard isApp else { throw NotTheApp() }; try SMAppService.mainApp.unregister() }
    static func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// For picture runs: a fixed state, and nothing on the Mac is read or written.
final class PictureLoginService: LoginService {
    private(set) var status: LoginStatus
    init(_ status: LoginStatus) { self.status = status }
    /// PERFLIMITER_SNAPSHOT_LOGIN=ask|ask-away|off|on|approval: what a picture shows.
    static func fromEnvironment() -> PictureLoginService {
        let v = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_LOGIN"]
        return PictureLoginService(v == "on" ? .on : v == "approval" ? .needsApproval : .off)
    }
    func register() throws { status = .on }
    func unregister() throws { status = .off }
}

struct LoginItem {
    /// Every earlier version set this at its first start. It now means "the question is settled",
    /// so a Mac that already had PerfLimiter is not asked again.
    static let settledKey = "didSetupLoginItem"

    let service: LoginService
    let defaults: UserDefaults

    var needsAsking: Bool { !defaults.bool(forKey: Self.settledKey) && !service.status.registered }

    /// The first-run answer and the switch in Settings. Only `open == true` registers anything.
    /// A refusal is remembered. A failed registration leaves the question open.
    func set(open: Bool) throws {
        do {
            if open {
                if service.status != .on { try service.register() }
            } else if service.status.registered {
                try service.unregister()
            }
        } catch {
            // macOS can report "not permitted" and still list the item, waiting for approval.
            if !(open && service.status.registered) { throw error }
        }
        defaults.set(true, forKey: Self.settledKey)
    }

    /// "Not now" on the first-run card: nothing is registered or removed.
    func skip() { defaults.set(true, forKey: Self.settledKey) }

    /// The box starts ticked only when the app is where a login item keeps working.
    static func preselect(bundlePath: String, home: String) -> Bool {
        bundlePath.hasPrefix("/Applications/") || bundlePath.hasPrefix(home + "/Applications/")
    }
}
