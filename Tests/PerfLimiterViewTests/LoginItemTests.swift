// Open at login: a fresh Mac, yes, no, macOS asking for approval, and removal in System Settings.
// A pretend login service and throwaway preferences; nothing on this Mac is registered.
import Testing
import Foundation
@testable import PerfLimiter

private struct Refused: Error {}
private final class Pretend: LoginService {
    var status: LoginStatus = .off
    var calls: [String] = []
    var failRegister = false, needsApproval = false
    func register() throws {
        calls.append("register")
        if needsApproval { status = .needsApproval; throw Refused() }
        if failRegister { throw Refused() }
        status = .on
    }
    func unregister() throws { calls.append("unregister"); status = .off }
}

private func fresh(_ body: (Pretend, UserDefaults, LoginItem) throws -> Void) rethrows {
    let name = "pl-test-login-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let service = Pretend()
    try body(service, defaults, LoginItem(service: service, defaults: defaults))
}

@Suite struct OpenAtLogin {
    @Test func aFreshMacIsAskedAndLookingChangesNothing() {
        fresh { service, defaults, item in
            #expect(item.needsAsking && service.calls.isEmpty && !defaults.bool(forKey: LoginItem.settledKey))
        }
    }
    @Test func yesRegistersOnceAndOffRemovesIt() throws {
        try fresh { service, _, item in
            try item.set(open: true); try item.set(open: true)
            #expect(service.calls == ["register"] && service.status == .on && !item.needsAsking)
            try item.set(open: false)
            #expect(service.calls == ["register", "unregister"] && !item.needsAsking)
        }
    }
    @Test func noIsRememberedAndRegistersNothing() throws {
        try fresh { service, _, item in
            item.skip()
            #expect(service.calls.isEmpty && !item.needsAsking)
        }
        try fresh { service, _, item in
            try item.set(open: false)
            #expect(service.calls.isEmpty && !item.needsAsking)
        }
    }
    @Test func aFailedRegistrationLeavesTheQuestionOpen() {
        fresh { service, _, item in
            service.failRegister = true
            #expect(throws: Refused.self) { try item.set(open: true) }
            #expect(item.needsAsking)
        }
    }
    @Test func waitingForApprovalCountsAsAsked() throws {
        try fresh { service, _, item in
            service.needsApproval = true
            try item.set(open: true)
            #expect(service.status == .needsApproval && !item.needsAsking)
        }
    }
    @Test func removedInSystemSettingsIsNotPutBack() throws {
        try fresh { service, _, item in
            try item.set(open: true)
            service.status = .off                    // the person revoked it there
            #expect(!item.needsAsking && service.calls == ["register"])
        }
    }
    @Test func onlyAnInstalledCopyStartsTicked() {
        #expect(LoginItem.preselect(bundlePath: "/Applications/PerfLimiter.app", home: "/Users/x"))
        #expect(LoginItem.preselect(bundlePath: "/Users/x/Applications/PerfLimiter.app", home: "/Users/x"))
        #expect(!LoginItem.preselect(bundlePath: "/Users/x/Downloads/PerfLimiter.app", home: "/Users/x"))
        #expect(!LoginItem.preselect(bundlePath: "/ApplicationsOld/PerfLimiter.app", home: "/Users/x"))
    }

    /// The program that runs these tests was once left in the login items and opened a Terminal window at every login.
    @Test func onlyTheAppItselfOpensAtLogin() {
        #expect(SystemLoginService.isApp(path: "/Applications/PerfLimiter.app", id: "com.perflimiter.app"))
        #expect(!SystemLoginService.isApp(path: "/Library/Developer/CommandLineTools/usr/libexec/swift/pm", id: "com.apple.swiftpm-testing-helper"))
        #expect(!SystemLoginService.isApp(path: "/tmp/panel", id: nil))
        #expect(throws: SystemLoginService.NotTheApp.self) { try SystemLoginService().register() }
        #expect(SystemLoginService().status == .off)
    }
}
