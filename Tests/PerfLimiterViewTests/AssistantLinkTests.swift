// The pipe to DENBOX AI: what is started, from where and how, and what happens when the other side misbehaves. The programs here are small
// scripts in a temporary folder; the real DENBOX AI is neither started nor read.
import Testing
import Foundation
@testable import PerfLimiterCore
@testable import PerfLimiter

@Suite struct AssistantWireTests {
    @Test func aRequestIsOneLine() throws {
        let d = try AssistantWire.request("p1", .chat, ["key": "m1", "messages": [["role": "user", "content": "a\nb"]]])
        #expect(d.last == 0x0a && d.dropLast().firstIndex(of: 0x0a) == nil)
        let o = try #require(try JSONSerialization.jsonObject(with: d) as? [String: Any]); #expect(o["v"] as? Int == 1 && o["id"] as? String == "p1" && o["op"] as? String == "chat")
        #expect(throws: AssistantFault.self) { _ = try AssistantWire.request("p2", .chat, ["key": String(repeating: "x", count: 300_000)]) }
        #expect(throws: AssistantFault.self) { _ = try AssistantWire.request("p3", .chat, ["key": Double.nan]) }
    }
    @Test func onlyLinesOfThisProtocolCount() {
        func a(_ s: String) -> (id: String?, AssistantWire.Answer)? { AssistantWire.answer(Data(s.utf8)) }
        for bad in ["", "hello", "[]", "{}", #"{"v":2,"id":"p1","ok":{}}"#, #"{"v":1,"id":"p1"}"#, #"{"v":1,"id":"p1","ok":3}"#] { #expect(a(bad) == nil, "\(bad)") }
        if case .fault(let f)? = a(#"{"v":1,"id":null,"error":"No.","code":"parent"}"#)?.1 { #expect(f == AssistantFault("No.", code: "parent")) } else { Issue.record("no fault") }
        #expect(a(#"{"v":1,"id":"p1","event":{"text":"a"}}"#)?.id == "p1")
    }
    @Test func linesArriveInPieces() {
        var l = AssistantLines(); #expect(l.take(Data("ab".utf8)) == []); #expect(l.take(Data("c\nde\n\nf".utf8)) == [Data("abc".utf8), Data("de".utf8)]); #expect(l.take(Data("\n".utf8)) == [Data("f".utf8)])
        #expect(l.take(Data(count: (4 << 20) + 1)) == nil)
    }
}

@Suite struct AssistantEngineTests {
    /// A folder in the shape of DENBOX AI, with a shell script in the place of its Python.
    struct Fake {
        let root: URL, app: URL, data: URL
        init(link: Bool = true, setUp: Bool = true, id: String = "local.denbox.ai", script: String = "exit 0") throws {
            let fm = FileManager.default
            root = fm.temporaryDirectory.appendingPathComponent("assistant-\(UUID().uuidString)"); app = root.appendingPathComponent("DENBOX AI.app"); data = root.appendingPathComponent("data")
            let res = app.appendingPathComponent("Contents/Resources")
            for d in [res.appendingPathComponent("denbox"), res.appendingPathComponent("runtime/bin"), data] { try fm.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755]) }
            #expect(NSDictionary(dictionary: ["CFBundleIdentifier": id, "CFBundleShortVersionString": "0.20.0"]).write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true))
            if link { try Data().write(to: res.appendingPathComponent("denbox/assistantlink.py")) }
            let py = res.appendingPathComponent("runtime/bin/python3"); try Data(("#!/bin/sh\n" + script + "\n").utf8).write(to: py); try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: py.path)
            if setUp { try fm.createSymbolicLink(at: data.appendingPathComponent("denbox-runtime"), withDestinationURL: res.appendingPathComponent("runtime")) }
        }
        func look(intact: Bool = true) -> AssistantEngine.Found { AssistantEngine.look(places: [app], data: data, intact: { _ in intact }) }
        var place: AssistantEngine.Place { .init(app: app, data: data, version: "0.20.0") }
        func clean() { try? FileManager.default.removeItem(at: root) }
    }
    @Test func whatIsFound() throws {
        #expect(AssistantEngine.look(places: [URL(fileURLWithPath: "/nowhere/DENBOX AI.app")], data: URL(fileURLWithPath: "/nowhere")) == .missing)
        var f = try Fake(); #expect(f.look() == .ready(f.place)); if case .refused = f.look(intact: false) {} else { Issue.record("a damaged app was taken") }
        #expect(AssistantEngine.isIntact(f.app) == false, "it is not signed")
        // Somebody else could change it.
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: f.app.appendingPathComponent("Contents/Resources/denbox").path); if case .refused = f.look() {} else { Issue.record("\(f.look())") }; f.clean()
        f = try Fake(link: false); #expect(f.look() == .outdated("0.20.0")); f.clean()
        f = try Fake(setUp: false); #expect(f.look() == .setup); f.clean()
        f = try Fake(id: "com.example.other"); if case .refused = f.look() {} else { Issue.record("\(f.look())") }; f.clean()
        // The data folder of another copy.
        f = try Fake(setUp: false); try FileManager.default.createSymbolicLink(at: f.data.appendingPathComponent("denbox-runtime"), withDestinationURL: URL(fileURLWithPath: "/usr")); #expect(f.look() == .setup); f.clean()
    }
    @Test @MainActor func aRealProgramIsStartedPlainlyAndEnds() async throws {
        // It answers each line with what it was started with, and ends when the pipe closes.
        let f = try Fake(script: #"while read -r l; do printf '{"v":1,"id":"p1","ok":{"text":"%s|%s|%s|%s"}}\n' "$1" "$#" "$(pwd -P)" "$(env | cut -d= -f1 | sort | tr '\n' ' ')"; done; echo ended > ended"#); defer { f.clean() }
        let l = AssistantLink(); try l.open(f.place); let e = try await l.ask(.status, as: AssistantEnd.self), parts = (e.text ?? "").components(separatedBy: "|")
        #expect(parts.count == 4 && parts[0] == "-I" && parts[1] == "2" && parts[2].hasSuffix("/data"), "\(parts)")
        let names = Set(parts[3].split(separator: " ").map(String.init)); #expect(names.isSubset(of: ["HOME", "TMPDIR", "PATH", "LANG", "USER", "LOGNAME", "PWD", "SHLVL", "_", "OLDPWD", "__CF_USER_TEXT_ENCODING"]), "\(names)")
        l.close(); #expect(!l.isOpen)
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: f.data.appendingPathComponent("ended").path) { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(FileManager.default.fileExists(atPath: f.data.appendingPathComponent("ended").path))
    }
    /// A Mac that slept for an hour in the middle of a question still takes the answer. One that listens and hears nothing gives up.
    @Test @MainActor func sleepIsNotHeldAgainstTheAnswer() async throws {
        final class Silent: AssistantPipe { func send(_ d: Data) {}; func close() {} }
        let l = AssistantLink(start: { _, _, _ in Silent() }), place = AssistantEngine.Place(app: URL(fileURLWithPath: "/Example"), data: URL(fileURLWithPath: "/Example"), version: "1"); try l.open(place)
        let asked = Task { @MainActor () -> String in do { _ = try await l.ask(.status); return "answer" } catch { return (error as? AssistantFault)?.code ?? "?" } }
        while !l.isWorking { await Task.yield() }
        l.clock?.invalidate()
        var t = Date().addingTimeInterval(3600); l.late(now: t); #expect(l.isWorking, "one look after an hour")
        for _ in 0..<15 { t += 1; l.late(now: t) }; #expect(l.isWorking); for _ in 0..<5 { t += 1; l.late(now: t) }; #expect(!l.isWorking); #expect(await asked.value == "slow")
    }
    @Test @MainActor func theReasonOfARefusedStartIsKept() async throws {
        let f = try Fake(script: #"echo '{"v":1,"id":null,"error":"Only for PerfLimiter.","code":"parent"}'"#); defer { f.clean() }
        let l = AssistantLink(); var told: AssistantFault?; l.ended = { told = $0 }; try l.open(f.place)
        do { _ = try await l.ask(.hello); Issue.record("no fault") } catch { #expect((error as? AssistantFault)?.code == "parent") }
        #expect(told?.code == "parent" && !l.isOpen)
        do { _ = try await l.ask(.status); Issue.record("no fault") } catch { #expect((error as? AssistantFault)?.code == "parent") }
    }
    @Test @MainActor func aProgramThatEndsOrTalksNonsense() async throws {
        for script in ["read -r l; exit 1", "read -r l; echo nonsense; echo '{\"v\":1,\"id\":\"p9\",\"ok\":{}}'; exit 0", "read -r l; head -c 5000000 /dev/zero | tr '\\0' a; sleep 20"] {
            let f = try Fake(script: script), l = AssistantLink(); defer { l.close(); f.clean() }; try l.open(f.place)
            do { _ = try await l.ask(.chat); Issue.record("no fault") } catch { #expect((error as? AssistantFault)?.code == "ended", "\(error)") }
        }
    }
    @Test @MainActor func closingEndsWhatWaits() async throws {
        let f = try Fake(script: "while read -r l; do :; done"), l = AssistantLink(); defer { f.clean() }; try l.open(f.place)
        let t = Task { try await l.ask(.chat) }; try await Task.sleep(nanoseconds: 100_000_000); #expect(l.isWorking); l.close()
        do { _ = try await t.value; Issue.record("no fault") } catch { #expect((error as? AssistantFault)?.code == "stopped") }
    }
    @Test func eachActionHasItsPlaceInTheApp() {
        // What the assistant knows and what the control catalogue of the app knows must not drift apart.
        let ids = Set(ControlCatalog.entries.map(\.id)); for e in AssistantBook.entries { if let c = e.catalog { #expect(ids.contains(c), "\(e.id): \(c)") } }
    }
}
