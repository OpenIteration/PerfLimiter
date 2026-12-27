// The open-at-login question, against a pretend login service: nothing on this Mac is registered.
import Testing
import Foundation
@testable import PerfLimiter

private final class Service: LoginService {
    struct Refused: Error {}
    var status = LoginStatus.off, calls: [String] = []
    var refuses = false, needsApproval = false
    func register() throws {
        calls.append("register")
        if refuses { throw Refused() }
        status = needsApproval ? .needsApproval : .on
        if needsApproval { throw Refused() }
    }
    func unregister() throws { calls.append("unregister"); status = .off }
}

private func item(_ s: Service) -> (LoginItem, UserDefaults) {
    let name = "login-test-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return (LoginItem(service: s, defaults: d), d)
}

@Suite struct LoginChoice {
    @Test func aFirstStartThatIsSkippedRegistersNothingAndIsNotAskedAgain() {
        let s = Service(), (login, _) = item(s)
        #expect(login.needsAsking && s.calls.isEmpty)          // looking is not a write
        login.skip()
        #expect(!login.needsAsking && s.calls.isEmpty && s.status == .off)
    }
    @Test func sayingYesRegistersOnceAndNoRegistersNothing() throws {
        let yes = Service(), (a, _) = item(yes)
        try a.set(open: true); try a.set(open: true)
        #expect(yes.calls == ["register"] && yes.status == .on && !a.needsAsking)
        let no = Service(), (b, _) = item(no)
        try b.set(open: false)
        #expect(no.calls.isEmpty && !b.needsAsking)
    }
    @Test func aFailedRegistrationLeavesTheQuestionOpen() {
        let s = Service(); s.refuses = true
        let (login, _) = item(s)
        #expect(throws: Service.Refused.self) { try login.set(open: true) }
        #expect(login.needsAsking && s.status == .off)
    }
    @Test func waitingForApprovalInSystemSettingsCountsAsAnswered() throws {
        let s = Service(); s.needsApproval = true
        let (login, _) = item(s)
        try login.set(open: true)
        #expect(s.status == .needsApproval && !login.needsAsking)
    }
    @Test func takingItBackInSystemSettingsIsNotUndone() throws {
        let s = Service(), (login, _) = item(s)
        try login.set(open: true)
        s.status = .off                                        // removed by the person, outside the app
        #expect(!login.needsAsking && s.calls == ["register"])
        try login.set(open: false)
        #expect(s.calls == ["register"])
    }
    @Test func anUpgradeFromAnEarlierVersionIsNotAskedAgain() {
        let s = Service(), (login, d) = item(s)
        d.set(true, forKey: LoginItem.settledKey)
        #expect(!login.needsAsking && s.calls.isEmpty)
    }
}
