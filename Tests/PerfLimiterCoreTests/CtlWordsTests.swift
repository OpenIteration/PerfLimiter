// What `plctl` prints, and the parts of the measuring scripts that refuse. The scripts are read as text
// and only single functions of them run, on scratch folders and typed-in numbers: nothing is measured.
import Testing
import Foundation
@testable import PerfLimiterCore
import PerfLimiterShared

private func source(_ path: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
}

@Suite struct CommandLineWords {
    @Test func theFirstLineIsNoAllClearWhileSomethingMayStillBeChanged() {
        var s = HelperStatus()
        #expect(CtlWords.limits(s) == "OFF — macOS manages")
        s.recordUnreadable = true
        #expect(CtlWords.limits(s) == "OFF — a setting may still be changed")
        s.fields = [FieldStatus(key: FieldKey("power.mode", scope: "ac"), title: "Low Power Mode", unit: "", capability: .direct, method: "pmset",
                                original: nil, requested: nil, applied: nil, state: .restorePending, note: "", lastCheck: nil)]
        #expect(CtlWords.limits(s) == "OFF — restore pending: Low Power Mode")
        s.applied = true
        #expect(CtlWords.limits(s) == "ON")
    }
    @Test func whatIsHeldIsStillNamed() {
        var s = HelperStatus()
        s.config.fanRPM = 3000; s.config.gpuMemoryMB = 40_960
        #expect(CtlWords.limits(s) == "OFF — held: fans, GPU memory 40 GB")
        s.config.overclock = true
        #expect(CtlWords.limits(s) == "OFF — Sustained performance is on")
    }

    private func columns(_ s: TelemetrySample, fromHelper: Bool = false) -> [String] {
        CtlWords.watchLine(s, seconds: 1, fromHelper: fromHelper).split(separator: " ").map(String.init)
    }
    @Test func watchTellsNoReadingAndAnEstimateFromAMeasuredFigure() {
        var s = TelemetrySample()
        s.gpuPowerRead = true; s.anePowerRead = false
        #expect(columns(s) == ["1s", "0.0", "0.0", "-", "0.0", "0.0", "?", "-", "0", "0", "-", "-", "-"])
        s.cpuPowerW = 12.3; s.cpuPowerEstimated = true; s.socTempC = 50; s.socPowerW = 20; s.systemPowerW = 30
        var c = columns(s)
        #expect(c[3] == "~12.3" && Array(c[10...]) == ["50.0", "20.0", "30.0"])
        s.cpuPowerEstimated = false
        c = columns(s)
        #expect(c[3] == "12.3")
    }
    @Test func watchSaysNoneOnlyWhenTheHelperSaidSo() {
        var s = TelemetrySample()
        #expect(columns(s)[6] == "?" && columns(s, fromHelper: true)[6] == "none")
        s.gpuCapW = 26.4
        #expect(columns(s, fromHelper: true)[6] == "26.4")
    }
    @Test func theColumnsStandUnderTheirNames() {
        #expect(CtlWords.watchLine(TelemetrySample(), seconds: 1, fromHelper: true).count == CtlWords.watchHeader.count)
    }

    @Test func theHelpAndTheAnswersPromiseWhatHappens() throws {
        let text = try source("Sources/plctl/main.swift")
        let help = try #require(text.components(separatedBy: "\ndefault:\n").last)
        for words in ["performance on [--fans] [--gpu-memory] [--minutes M]", "watch [s] [--helper]", "1 to 720", "macOS starts it again"] {
            #expect(help.contains(words), "the help does not say: \(words)")
        }
        #expect(!help.contains("High Power Mode, full fans and more GPU memory"))
        #expect(!text.contains("released everything and stopped"))
    }
}

@Suite struct MeasuringScripts {
    /// One function of a script, from its name to the closing brace at the start of a line.
    private func function(_ name: String, of path: String) throws -> String {
        let text = try source(path)
        let start = try #require(text.range(of: "\n\(name)() {\n"))
        let end = try #require(text.range(of: "\n}\n", range: start.upperBound..<text.endIndex))
        return String(text[start.lowerBound..<end.upperBound])
    }
    private func bash(_ code: String, _ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", code, "test"] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        return p.terminationStatus
    }

    @Test func aFolderWithOtherFilesIsNeverEmptied() throws {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent("pl-prepare-\(UUID().uuidString)")
        try files.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: dir) }
        func names() throws -> [String] { try files.contentsOfDirectory(atPath: dir.path).sorted() }
        func write(_ name: String) throws { try Data("x".utf8).write(to: dir.appendingPathComponent(name)) }
        let mark = ".made-by-measure-app"
        let code = "set -euo pipefail\nROOT=/nowhere\nMARK=\(mark)\n" + (try function("claim", of: "scripts/measure-app.sh")) + "claim \"$1\""

        try write(".hidden")
        #expect(try bash(code, [dir.path]) == 1)
        #expect(try names() == [".hidden"])
        try files.removeItem(at: dir.appendingPathComponent(".hidden"))

        #expect(try bash(code, [dir.path]) == 0)                 // empty: it becomes the script's own
        #expect(try names() == [mark])
        try write("Package.swift"); try write(".build"); try write("measure")
        #expect(try bash(code, [dir.path]) == 0)                 // its own: replaced, the build products stay
        #expect(try names() == [".build", mark, "measure"].sorted())
    }
    /// The only deletion in `prepare` before the copy goes through the check, and a wrong tag stops first.
    @Test func prepareChecksTheTagAndTheFolderBeforeItEmptiesAnything() throws {
        let body = try function("prepare", of: "scripts/measure-app.sh"), claim = try function("claim", of: "scripts/measure-app.sh")
        let own = try #require(body.range(of: "claim \"$1\" \"$tag\") || exit 1")), copy = try #require(body.range(of: "archive \"$tag\""))
        #expect(own.lowerBound < copy.lowerBound)
        let tag = try #require(claim.range(of: "rev-parse --verify")), mark = try #require(claim.range(of: "[ ! -f \"$dir/$MARK\" ]"))
        let empties = try #require(claim.range(of: "rm -rf"))
        #expect(tag.lowerBound < mark.lowerBound && mark.lowerBound < empties.lowerBound)
        #expect(!body[..<copy.lowerBound].contains("rm -"))
    }

    @Test func badArgumentsEndWithTwo() throws {
        let code = "set -u\nUSAGE=use\nRUNS=${RUNS_GIVEN:-3} WARMUP=0 SETTLE=0\n" + (try function("arguments", of: "scripts/measure-overhead.sh")) + "arguments \"$@\""
        #expect(try bash(code, ["3", "idle", "1"]) == 0)
        for bad in [[], ["3"], ["3", "idle"], ["0", "idle", "1"], ["x", "idle", "1"]] {
            #expect(try bash(code, bad) == 2, "\(bad)")
        }
        #expect(try bash("RUNS_GIVEN=0\n" + code, ["3", "idle", "1"]) == 2)
        #expect(try source("scripts/measure-overhead.sh").contains("\narguments \"$@\" || exit 2\n"))
    }
}
