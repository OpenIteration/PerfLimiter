// HelperClient.swift — XPC connection to the root helper, plus install / uninstall.
import Foundation
import CryptoKit
import PerfLimiterShared

/// Not final: the tests put a pretend helper in its place.
class HelperClient {
    private var connection: NSXPCConnection?
    private let lock = NSLock()
    var onDisconnect: (() -> Void)?

    /// A picture run that must not even talk to an installed helper.
    /// A run that only draws the screens into picture files: it reads what it draws at once.
    static let pictures = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] != nil
    static let isolated = readOnly && ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_ISOLATED"] == "1"

    private func proxy(_ onError: @escaping (Error) -> Void) -> PerfLimiterHelperProtocol? {
        if Self.isolated { return nil }
        lock.lock(); defer { lock.unlock() }
        if connection == nil {
            let c = NSXPCConnection(machServiceName: PL.machService, options: .privileged)
            c.remoteObjectInterface = NSXPCInterface(with: PerfLimiterHelperProtocol.self)
            c.invalidationHandler = { [weak self] in
                self?.lock.lock(); self?.connection = nil; self?.lock.unlock()
                DispatchQueue.main.async { self?.onDisconnect?() }
            }
            c.interruptionHandler = { [weak self] in DispatchQueue.main.async { self?.onDisconnect?() } }
            c.resume()
            connection = c
        }
        return connection?.remoteObjectProxyWithErrorHandler(onError) as? PerfLimiterHelperProtocol
    }

    func status(_ done: @escaping (HelperStatus?) -> Void) {
        let once = Once(done)
        proxy { _ in once(nil) }?.status { once(HelperStatus.from($0)) }
    }
    /// A run that only renders pictures of the app (documentation snapshots) must never change
    /// anything on the Mac: every writing call below does nothing in such a run.
    static let readOnly = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] != nil || AppModel.measureMode
    private static func blocked(_ what: String) {
        let stack = Thread.callStackSymbols.dropFirst(2).prefix(14).joined(separator: "\n")
        FileHandle.standardError.write(Data("READ-ONLY RUN: ignored \(what)\n\(stack)\n".utf8))
    }

    func apply(_ c: LimitConfig, _ done: @escaping (HelperStatus?) -> Void) {
        if Self.readOnly { Self.blocked("apply cpu=\(c.cpuLevel) gpu=\(c.gpuLevel) enabled=\(c.enabled)"); done(nil); return }
        let once = Once(done)
        proxy { _ in once(nil) }?.apply(config: c.json()) { once(HelperStatus.from($0)) }
    }
    func releaseAll(_ done: @escaping (HelperStatus?) -> Void) {
        if Self.readOnly { Self.blocked("releaseAll"); done(nil); return }
        let once = Once(done)
        proxy { _ in once(nil) }?.releaseAll { once(HelperStatus.from($0)) }
    }
    func beginSession(minutes: Int, _ done: @escaping (UInt64) -> Void) {
        if Self.readOnly { Self.blocked("beginSession"); done(0); return }
        let once = Once(done)
        proxy { _ in once(0) }?.beginSession(minutes: minutes) { once($0) }
    }
    func retryRestore(_ done: @escaping (HelperStatus?) -> Void) {
        if Self.readOnly { done(nil); return }
        let once = Once(done)
        proxy { _ in once(nil) }?.retryRestore { once(HelperStatus.from($0)) }
    }
    func giveUpRestore(_ key: FieldKey, _ done: @escaping (HelperStatus?) -> Void) {
        if Self.readOnly { done(nil); return }
        let once = Once(done)
        proxy { _ in once(nil) }?.giveUpRestore(field: key.field, scope: key.scope) { once(HelperStatus.from($0)) }
    }
    func controlAction(_ key: FieldKey, _ action: String, _ done: @escaping (HelperStatus?) -> Void) {
        if Self.readOnly { done(nil); return }
        let once = Once(done)
        proxy { _ in once(nil) }?.controlAction(field: key.field, scope: key.scope, action: action) { once(HelperStatus.from($0)) }
    }
    func heartbeat(_ done: @escaping (Bool) -> Void) {
        if Self.readOnly { done(true); return }            // must not renew anyone's authorization
        let once = Once(done)
        proxy { _ in once(false) }?.heartbeat { once($0) }
    }
    func telemetry(_ done: @escaping (TelemetrySample?) -> Void) {
        if Self.isolated { done(nil); return }             // the app reads for itself instead
        let once = Once(done)
        proxy { _ in once(nil) }?.telemetry { once(try? JSONDecoder().decode(TelemetrySample.self, from: $0)) }
    }
    /// App budgets. Only ask when `HelperStatus.appBudgets` is set: older helpers do not know these calls.
    func beginAppRules(automatic: Bool, _ done: @escaping (UInt64, String) -> Void) {
        if Self.readOnly { Self.blocked("beginAppRules"); done(0, "Read-only run."); return }
        let once = Once<(UInt64, String)> { done($0.0, $0.1) }
        proxy { _ in once((0, "")) }?.beginAppRules(automatic: automatic) { once(($0, $1)) }
    }
    func setAppRules(_ r: AppRulesRequest, _ done: @escaping (AppRulesStatus?) -> Void) {
        if Self.readOnly { Self.blocked("setAppRules"); done(nil); return }
        let once = Once(done); guard let d = try? JSONEncoder().encode(r) else { once(nil); return }
        proxy { _ in once(nil) }?.setAppRules(request: d) { once(try? JSONDecoder().decode(AppRulesStatus.self, from: $0)) }
    }
    func appRules(_ done: @escaping (AppRulesStatus?) -> Void) {
        let once = Once(done)
        proxy { _ in once(nil) }?.appRules { once(try? JSONDecoder().decode(AppRulesStatus.self, from: $0)) }
    }
    func powermetrics(_ done: @escaping (String) -> Void) {
        let once = Once(done)
        proxy { e in once("Helper unavailable: \(e.localizedDescription)") }?.powermetricsSnapshot { once($0) }
    }
    /// macOS is about to restart, shut down or log out. Sent ahead of the goodbye, on the same connection.
    func sayPoweringOff() {
        if Self.readOnly { return }
        proxy { _ in }?.appWillPowerOff { _ in }
    }
    /// Used from applicationWillTerminate, before the goodbye: waits (briefly) until the helper has
    /// taken the setting. The reply comes on the connection's own queue, so waiting here is safe.
    func applyAndWait(_ c: LimitConfig) {
        if Self.readOnly { Self.blocked("apply at quit"); return }
        let sem = DispatchSemaphore(value: 0)
        proxy { _ in sem.signal() }?.apply(config: c.json()) { _ in sem.signal() }
        _ = sem.wait(timeout: .now() + 2.0)
    }
    /// Synchronous goodbye used from applicationWillTerminate.
    func sayGoodbye() {
        if Self.readOnly { return }
        let sem = DispatchSemaphore(value: 0)
        proxy { _ in sem.signal() }?.appWillQuit { _ in sem.signal() }
        _ = sem.wait(timeout: .now() + 1.0)
    }
    func shutdownHelper(_ done: @escaping () -> Void) {
        let once = Once<Bool>({ _ in done() })
        proxy { _ in once(false) }?.shutdown { once($0) }
    }
}

/// Calls the wrapped closure at most once (XPC may call both the reply and the error handler).
final class Once<T> {
    private var f: ((T) -> Void)?
    private let lock = NSLock()
    init(_ f: @escaping (T) -> Void) { self.f = f }
    func callAsFunction(_ v: T) {
        lock.lock(); let g = f; f = nil; lock.unlock()
        if let g { DispatchQueue.main.async { g(v) } }
    }
}

enum HelperInstaller {
    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: PL.helperPath) && FileManager.default.fileExists(atPath: PL.daemonPlistPath)
    }
    /// What "Not now" was said to: this helper build. Two builds can carry the same version number.
    static func updateMark(version: String, helper: Data?) -> String {
        guard let helper else { return version }
        return version + " " + SHA256.hash(data: helper).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    static let bundledUpdateMark = updateMark(version: PL.helperVersion, helper: FileManager.default.contents(
        atPath: Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchServices/com.perflimiter.helper").path))
    static var bundledHelperVersionMatches: Bool {
        // The installed helper is a byte-for-byte copy of the bundled one.
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchServices/com.perflimiter.helper")
        guard let a = FileManager.default.contents(atPath: bundled.path),
              let b = FileManager.default.contents(atPath: PL.helperPath) else { return false }
        return a == b
    }

    /// Runs a bundled script as root behind one macOS administrator prompt.
    static func runPrivileged(script: String, prompt: String, completion: @escaping (Bool, String) -> Void) {
        guard let path = Bundle.main.path(forResource: script, ofType: "sh") else {
            completion(false, "Missing \(script).sh in the app bundle."); return
        }
        let bundle = Bundle.main.bundlePath
        let shell = "/bin/bash \(quoted(path)) \(quoted(bundle))"
        let apple = "do shell script \(appleQuoted(shell)) with prompt \(appleQuoted(prompt)) with administrator privileges"
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", apple]
            let pipe = Pipe()
            p.standardOutput = pipe; p.standardError = pipe
            do { try p.run() } catch { DispatchQueue.main.async { completion(false, error.localizedDescription) }; return }
            let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            DispatchQueue.main.async { completion(p.terminationStatus == 0, out) }
        }
    }
    static func install(_ done: @escaping (Bool, String) -> Void) {
        runPrivileged(script: "install-helper",
                      prompt: "PerfLimiter needs to install its helper so it can set CPU and GPU limits without asking again.",
                      completion: done)
    }
    static func uninstall(_ done: @escaping (Bool, String) -> Void) {
        runPrivileged(script: "uninstall", prompt: "PerfLimiter will remove its helper and restore normal performance.",
                      completion: done)
    }
    private static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    private static func appleQuoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
