// Looks at real processes, only ones these tests start themselves.
import Testing
import Foundation
import Darwin
@testable import PerfLimiterCore
import PerfLimiterShared

/// Starts a program; `newSession` cuts it off from the terminal the tests may run in.
func spawnOwn(_ args: [String], newSession: Bool = false) throws -> pid_t {
    var attr: posix_spawnattr_t?, acts: posix_spawn_file_actions_t?
    posix_spawnattr_init(&attr); posix_spawn_file_actions_init(&acts)
    defer { posix_spawnattr_destroy(&attr); posix_spawn_file_actions_destroy(&acts) }
    if newSession { posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID)) }
    for f: Int32 in 0...2 { posix_spawn_file_actions_addopen(&acts, f, "/dev/null", O_RDWR, 0) }
    var argv: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }; argv.append(nil)
    defer { argv.forEach { free($0) } }
    var pid: pid_t = 0
    let r = posix_spawn(&pid, args[0], &acts, &attr, &argv, environ)
    try #require(r == 0)
    return pid
}
func endOwn(_ pids: [pid_t]) { for p in pids where p > 1 { kill(p, SIGKILL) }; for p in pids { var s: Int32 = 0; waitpid(p, &s, 0) } }
func children(of p: pid_t) -> [pid_t] {
    var b = [pid_t](repeating: 0, count: 64)
    let n = b.withUnsafeMutableBytes { proc_listchildpids(p, $0.baseAddress, Int32($0.count)) }
    return Array(b.prefix(Int(max(n, 0))))
}
/// Waits until `value` gives something, at most five seconds.
func soon<T>(_ value: () -> T?) -> T? {
    for _ in 0..<250 { if let v = value() { return v }; usleep(20_000) }
    return nil
}

@Suite(.serialized) struct LiveJobControlTests {
    @Test func theRuleFollowsTheTerminal() {
        let none = JobControl.noTerminal
        #expect(!JobControl.watched(terminal: none, group: 5, foreground: 0, parent: (none, 1)))          // an app
        #expect(JobControl.watched(terminal: 7, group: 30, foreground: 30, parent: (7, 20)))              // the command in front
        #expect(JobControl.watched(terminal: 7, group: 30, foreground: 30, parent: (7, 30)))              // what that command started
        #expect(JobControl.watched(terminal: 7, group: 30, foreground: 40, parent: (7, 20)))              // `command &`
        #expect(!JobControl.watched(terminal: 7, group: 30, foreground: 40, parent: (7, 30)))             // what a background job started
        #expect(!JobControl.watched(terminal: 7, group: 30, foreground: 40, parent: (none, 1)))           // left behind, nobody waits
        #expect(JobControl.watched(terminal: 7, group: 30, foreground: 40, parent: nil))
    }

    @Test func aCommandInATerminalIsNotPausable() throws {
        // `script` gives its child a terminal of its own, in front.
        let script = try spawnOwn(["/usr/bin/script", "-q", "/dev/null", "/bin/sleep", "20"])
        var all = [script]; defer { endOwn(all) }
        let sleep = try #require(soon { children(of: script).first })
        all.insert(sleep, at: 0)
        #expect(soon { ProcessTable.watchedByShell(sleep) ? true : nil } == true)
        let alone = try spawnOwn(["/bin/sleep", "20"], newSession: true)
        all.append(alone)
        #expect(!ProcessTable.watchedByShell(alone))
    }
}

private final class MemoryLedger: HoldLedger {
    var disk: [HoldEntry] = []
    func write(_ e: [HoldEntry]) -> Bool { disk = e; return true }
    func read() -> [HoldEntry]? { disk }
}

@Suite(.serialized) struct LiveBackgroundTests {
    @Test func aPrioritySomebodyElseGaveStays() throws {
        let pid = try spawnOwn(["/bin/sleep", "20"]); defer { endOwn([pid]) }
        let id = try #require(ProcessTable.identity(of: pid))
        try #require(setpriority(PRIO_DARWIN_PROCESS, id_t(pid), PRIO_DARWIN_BG) == 0)     // as `taskpolicy -b -p` does
        #expect(SignalActuator().isBackground(pid))
        let k = HoldKeeper(actuator: SignalActuator(), ledger: MemoryLedger(), guarded: { true })
        k.admit([id], background: [id]); k.releaseAll()
        #expect(ProcessTable.isBackground(pid))
    }

    @Test func aProgramStartedWhileConfinedGetsItsPriorityBack() throws {
        let p = Process(), input = Pipe(), output = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", "echo ready; read go; /bin/sleep 20 & wait"]
        p.standardInput = input; p.standardOutput = output
        try p.run()
        var child: pid_t = 0
        defer { endOwn([child]); p.terminate(); p.waitUntilExit() }
        let parent = try #require(ProcessTable.identity(of: p.processIdentifier))
        let k = HoldKeeper(actuator: SignalActuator(), ledger: MemoryLedger(), guarded: { true })
        _ = output.fileHandleForReading.availableData                           // the shell is up and waiting
        let admitted = k.admit([parent], background: [parent])
        try #require(admitted == [parent] && ProcessTable.isBackground(parent.pid))
        input.fileHandleForWriting.write(Data("go\n".utf8))
        child = try #require(soon { children(of: parent.pid).first })
        func background() -> Bool { ProcessTable.offspring(of: [parent]).contains { $0.id.pid == child && $0.background } }
        #expect(soon { background() ? true : nil } == true)                     // macOS passed it on
        k.releaseAll()
        #expect(!background())
    }
}
