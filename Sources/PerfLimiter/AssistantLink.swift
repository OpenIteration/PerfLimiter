// AssistantLink.swift: finds DENBOX AI, makes sure it is the complete app of that name, starts its model program and talks with it through
// the pipe of that start (docs/ASSISTANT_LINK.md in DENBOX AI). There is no port and no service: when the pipe closes, the program ends.
// It gets text and gives text. Nothing here reaches the helper or a control of this Mac.
import AppKit
import Security
import PerfLimiterCore

enum AssistantEngine {
    struct Place: Equatable, Sendable { var app: URL, data: URL, version: String }
    enum Found: Equatable, Sendable {
        case ready(Place)
        case missing
        /// A DENBOX AI from before the assistant.
        case outdated(String)
        case refused(String)
        /// Never opened, or its data belongs to another copy.
        case setup
    }
    static let bundleID = "local.denbox.ai", website = URL(string: "https://openiteration.github.io/DENBOX-AI-Website/")!
    static var places: [URL] {
        let fm = FileManager.default
        return [URL(fileURLWithPath: "/Applications/DENBOX AI.app"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/DENBOX AI.app")]
    }
    static var data: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DENBOX AI") }

    /// Looks in the two folders apps live in, and at the one app the person chose. Nothing else is searched.
    nonisolated static func look(chosen: URL? = nil, places: [URL] = places, data: URL = data, intact: (URL) -> Bool = isIntact) -> Found {
        let fm = FileManager.default
        guard let app = ([chosen].compactMap { $0 } + places).first(where: { fm.fileExists(atPath: $0.path) }) else { return .missing }
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")), info["CFBundleIdentifier"] as? String == bundleID else { return .refused("“\(app.lastPathComponent)” is not DENBOX AI.") }
        let version = info["CFBundleShortVersionString"] as? String ?? "?", res = app.appendingPathComponent("Contents/Resources")
        guard fm.fileExists(atPath: res.appendingPathComponent("denbox/assistantlink.py").path) else { return .outdated(version) }
        for part in ["", "Contents", "Contents/Resources", "Contents/Resources/denbox", "Contents/Resources/denbox/assistantlink.py", "Contents/Resources/runtime", "Contents/Resources/runtime/bin"] {
            guard isOurs(part.isEmpty ? app.path : app.path + "/" + part) else { return .refused("Other people on this Mac could change DENBOX AI, so PerfLimiter does not start it. Install it again from its website.") }
        }
        guard intact(app) else { return .refused("DENBOX AI is damaged or was changed: its signature does not fit. Install it again from its website.") }
        let runtime = data.appendingPathComponent("denbox-runtime").resolvingSymlinksInPath().path, own = res.appendingPathComponent("runtime").resolvingSymlinksInPath().path
        guard runtime == own, fm.isExecutableFile(atPath: own + "/bin/python3") else { return .setup }
        return .ready(Place(app: app, data: data, version: version))
    }
    /// Belongs to this person or the system, is no link, and nobody else can write to it.
    nonisolated static func isOurs(_ path: String) -> Bool {
        var s = stat()
        guard lstat(path, &s) == 0, s.st_mode & S_IFMT != S_IFLNK else { return false }
        return (s.st_uid == getuid() || s.st_uid == 0) && s.st_mode & 0o002 == 0 && (s.st_mode & 0o020 == 0 || s.st_gid == 80 || s.st_gid == 0)
    }
    /// The whole app is as it was signed, and calls itself DENBOX AI. It is signed ad hoc: this shows that it is complete, not who made it.
    nonisolated static func isIntact(_ app: URL) -> Bool {
        var code: SecStaticCode?, need: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("identifier \"\(bundleID)\"" as CFString, [], &need) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), need) == errSecSuccess
    }
}

/// The two ends of the pipe. The tests put something else in its place.
protocol AssistantPipe: AnyObject { func send(_ d: Data); func close() }
typealias AssistantStart = @Sendable (AssistantEngine.Place, _ line: @escaping @Sendable (Data) -> Void, _ end: @escaping @Sendable () -> Void) throws -> AssistantPipe

final class AssistantProgram: AssistantPipe, @unchecked Sendable {
    private let p = Process(), input = Pipe(), out = Pipe(), queue = DispatchQueue(label: "perflimiter.assistant.pipe")
    private var lines = AssistantLines(), closed = false

    init(_ at: AssistantEngine.Place, line: @escaping @Sendable (Data) -> Void, end: @escaping @Sendable () -> Void) throws {
        p.executableURL = at.data.appendingPathComponent("denbox-runtime/bin/python3")
        p.arguments = ["-I", at.app.appendingPathComponent("Contents/Resources/denbox/assistantlink.py").path]
        p.currentDirectoryURL = at.data
        let mine = ProcessInfo.processInfo.environment
        p.environment = ["HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": mine["LANG"] ?? "en_US.UTF-8", "USER": NSUserName(), "LOGNAME": NSUserName()]
        p.standardInput = input; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        // Writing to a program that has just ended must be an error, not the end of PerfLimiter.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard let self else { h.readabilityHandler = nil; return }
            self.queue.async {
                if d.isEmpty { h.readabilityHandler = nil; self.finish(end); return }
                guard let all = self.lines.take(d) else { self.finish(end); return }
                all.forEach(line)
            }
        }
        try p.run()
    }
    private func finish(_ end: @Sendable () -> Void) { if !closed { shut() }; end() }
    private func shut() { closed = true; try? input.fileHandleForWriting.close(); out.fileHandleForReading.readabilityHandler = nil }
    func send(_ d: Data) { queue.async { [self] in if !closed { try? input.fileHandleForWriting.write(contentsOf: d) } } }
    /// Closing the pipe is the request to end. What does not end within a few seconds is ended.
    func close() {
        queue.async { [self] in
            if !closed { shut() }
            queue.asyncAfter(deadline: .now() + 6) { [p] in if p.isRunning { p.terminate() } }
        }
    }
}

/// Questions and answers over one pipe.
@MainActor final class AssistantLink {
    private struct Waiting { var done: CheckedContinuation<Data, Error>, event: (Data) -> Void, left: Double? }
    private var pipe: AssistantPipe?, waiting: [String: Waiting] = [:], number = 0, run = 0, why: AssistantFault?
    private let start: AssistantStart
    /// Looks once a second. A test that brings its own time stops it, or the two clocks would mix.
    private(set) var clock: Timer?
    private var looked = Date()
    /// The program ended without being asked to.
    var ended: (AssistantFault) -> Void = { _ in }
    init(start: @escaping AssistantStart = { try AssistantProgram($0, line: $1, end: $2) }) { self.start = start }

    var isOpen: Bool { pipe != nil }
    var isWorking: Bool { !waiting.isEmpty }
    func open(_ at: AssistantEngine.Place) throws {
        guard pipe == nil else { return }
        run += 1; why = nil
        let mine = run
        pipe = try start(at, { [weak self] d in DispatchQueue.main.async { MainActor.assumeIsolated { self?.line(d, run: mine) } } }, { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.gone(run: mine) } } })
    }
    func close() {
        guard let p = pipe else { return }
        pipe = nil; run += 1; p.close(); fail(AssistantFault("The connection to DENBOX AI was closed.", code: "stopped"))
    }
    func next() -> String { number += 1; return "p\(number)" }

    func ask(_ op: AssistantOp, _ fields: [String: Any] = [:], id: String? = nil, event: @escaping (Data) -> Void = { _ in }) async throws -> Data {
        guard let pipe else { throw why ?? AssistantFault("DENBOX AI is not connected.", code: "ended") }
        let id = id ?? next(), line = try AssistantWire.request(id, op, fields)
        return try await withCheckedThrowingContinuation { c in
            waiting[id] = Waiting(done: c, event: event, left: op.takesLong ? nil : op.patience)
            watch(); pipe.send(line)
        }
    }
    func ask<T: Decodable>(_ op: AssistantOp, _ fields: [String: Any] = [:], as type: T.Type, id: String? = nil, event: @escaping (AssistantEvent) -> Void = { _ in }) async throws -> T {
        let d = try await ask(op, fields, id: id) { if let e = try? JSONDecoder().decode(AssistantEvent.self, from: $0) { event(e) } }
        do { return try JSONDecoder().decode(T.self, from: d) } catch { throw AssistantFault("DENBOX AI answered in a way this version does not understand. Update the older of the two apps.", code: "protocol") }
    }

    private func line(_ d: Data, run r: Int) {
        guard r == run, let (id, a) = AssistantWire.answer(d) else { return }
        guard let id else { if case .fault(let f) = a { why = f }; return }
        guard let w = waiting[id] else { return }
        switch a {
        case .event(let e): w.event(e)
        case .done(let v): waiting[id] = nil; w.done.resume(returning: v)
        case .fault(let f): waiting[id] = nil; w.done.resume(throwing: f)
        }
    }
    private func gone(run r: Int) {
        guard r == run, let p = pipe else { return }
        pipe = nil; p.close()
        let f = why ?? AssistantFault("The model program of DENBOX AI ended. Nothing on your Mac was changed by that.", code: "ended")
        why = f; fail(f); ended(f)
    }
    private func fail(_ f: AssistantFault) { let all = waiting; waiting = [:]; clock?.invalidate(); clock = nil; all.values.forEach { $0.done.resume(throwing: f) } }
    /// Only while something is waited for.
    private func watch() {
        guard clock == nil else { return }
        looked = Date(); clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.late() } }
    }
    /// Time in which this app could not listen, because the Mac slept or stood still, is not held against the answer: one look counts two seconds at most.
    func late(now: Date = Date()) {
        let passed = min(max(now.timeIntervalSince(looked), 0), 2); looked = now
        for (id, w) in waiting { if let l = w.left { waiting[id]?.left = l - passed; if l <= passed { waiting[id] = nil; w.done.resume(throwing: AssistantFault("DENBOX AI did not answer in time. Try again.", code: "slow")) } } }
        if waiting.isEmpty { clock?.invalidate(); clock = nil }
    }
}
