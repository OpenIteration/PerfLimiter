// What the CPU limits leave alone because it belongs to macOS, and the reason given when budgets end.
import Testing
import Darwin
@testable import PerfLimiterCore
import PerfLimiterShared

@Suite struct SystemProgramTests {
    /// A test load made of macOS's own programs (`yes`, for example) is never slowed down.
    @Test func programsInTheFoldersOfMacOSAreLeftAlone() throws {
        for p in ["/usr/bin/yes", "/bin/sleep", "/System/Applications/Chess.app/Contents/MacOS/Chess", ""] { #expect(ProcessTable.isSystemPath(p), "\(p)") }
        for p in ["/usr/local/bin/tool", "/Applications/A.app/Contents/MacOS/A", "/private/tmp/load"] { #expect(!ProcessTable.isSystemPath(p), "\(p)") }
        let own = try spawnOwn(["/bin/sleep", "30"]); defer { endOwn([own]) }
        #expect(soon { ProcessTable.path(own) == "/bin/sleep" ? true : nil } == true)
    }

    @Test func theReasonTellsALoginWindowFromAnotherPerson() throws {
        let me = RuleOwner(connection: 1, uid: 501)
        func reason(_ console: UInt32?) throws -> String? {
            var b = AppRuleBook(); _ = try b.begin(me, consoleUID: 501, now: 0).get()
            let why = b.tick(consoleUID: console, now: 1)
            #expect(b.session == 0)
            return why
        }
        #expect(try reason(nil) == "nobody is logged in at the screen")
        #expect(try reason(502) == "a different person is at the Mac")
    }
}
