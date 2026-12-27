// Resources/install-helper.sh, read as text. The script is never run here: it installs into /Library.
import Testing
import Foundation
import Darwin

@Suite struct InstallScript {
    /// The script's commands, without comments and indentation.
    private func commands(_ script: String = "Resources/install-helper.sh") throws -> [String] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(script)
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// launchd refuses a marked file, so every file copied out of the app loses the mark before it is loaded.
    @Test func everyInstalledFileLosesTheQuarantineMarkBeforeLaunchdLoadsIt() throws {
        let code = try commands()
        let load = try #require(code.firstIndex { $0.hasPrefix("launchctl bootstrap") })
        let copies = code.indices.filter { code[$0].hasPrefix("install ") && !code[$0].hasPrefix("install -d") }
        #expect(copies.count == 3)                                       // helper, launchd plist, plctl
        for i in copies {
            let installed = String(code[i].split(separator: " ").last!)
            #expect(code[i..<load].contains("unquarantine \(installed)"), "\(installed) keeps the mark")
        }
    }

    /// The script's own removal, run by itself on a scratch file.
    @Test func theRemovalTakesTheMarkOffAndAcceptsAFileWithoutOne() throws {
        let definition = try #require(try commands().first { $0.hasPrefix("unquarantine()") })
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pl-mark-\(UUID().uuidString)")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let mark = "com.apple.quarantine", value = "0083;00000000;Safari;"
        #expect(setxattr(file.path, mark, value, value.utf8.count, 0, 0) == 0)
        #expect(getxattr(file.path, mark, nil, 0, 0, 0) > 0)
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/bash")
        shell.arguments = ["-euc", definition + "\nunquarantine \"$1\"\nunquarantine \"$1\"", "test", file.path]
        try shell.run()
        shell.waitUntilExit()
        #expect(shell.terminationStatus == 0)
        #expect(getxattr(file.path, mark, nil, 0, 0, 0) == -1)
    }
    /// Runs the scripts' own waiting line in a shell where `launchctl` and `sleep` are stand-ins and
    /// nothing else can be found, so no real launchctl is ever asked.
    @Test(arguments: ["Resources/install-helper.sh", "Resources/uninstall.sh", "scripts/uninstall.sh"])
    func bootoutIsWaitedForUntilTheJobIsGone(script: String) throws {
        let all = try commands(script)
        let wait = try #require(all.first { $0.hasPrefix("wait_unloaded()") })
        let bootout = try #require(all.firstIndex { $0.hasPrefix("launchctl bootout") })
        #expect(all[bootout + 1] == "wait_unloaded")
        func asked(goneAfter: Int) throws -> (status: Int32, output: String) {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ["-euc", """
                PATH=/nonexistent; LABEL=x; n=0
                launchctl() { n=$((n+1)); [ "$n" -le \(goneAfter) ]; }
                sleep() { :; }
                \(wait)
                wait_unloaded
                echo "$n"
                """]
            p.standardOutput = out
            try p.run(); p.waitUntilExit()
            return (p.terminationStatus, String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
        #expect(try asked(goneAfter: 0) == (0, "1\n"))
        #expect(try asked(goneAfter: 7) == (0, "8\n"))
        #expect(try asked(goneAfter: 1000) == (0, "100\n"))     // gives up, and the script goes on
    }

    @Test func bothUninstallScriptsAreTheSame() throws {
        #expect(try commands("Resources/uninstall.sh") == commands("scripts/uninstall.sh"))
    }

    /// The uninstaller's restore step, run by itself: its folders are scratch folders, the helper is a
    /// stand-in and `launchctl` only notes that it was asked. `removed` is what the script would do next.
    private func restoreStep(helper: String?, executable: Bool = true, journal: Bool = true) throws -> (status: Int32, removed: Bool, loaded: Bool, said: String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pl-uninstall-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        if let helper {
            let file = dir.appendingPathComponent("x")
            try Data("#!/bin/bash\n\(helper)\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: file.path)
        }
        if journal { try Data("{}".utf8).write(to: dir.appendingPathComponent("journal.json")) }
        let all = try commands("Resources/uninstall.sh")
        let from = try #require(all.firstIndex { $0.hasPrefix("HELPER=") }), to = try #require(all.firstIndex { $0.hasPrefix("rm ") })
        #expect(!all[..<from].contains { $0.hasPrefix("rm ") })
        let step = all[from..<to].joined(separator: "\n")
            .replacingOccurrences(of: "\"/Library/PrivilegedHelperTools/", with: "\"\(dir.path)/")
            .replacingOccurrences(of: "\"/Library/Application Support/PerfLimiter\"", with: "\"\(dir.path)\"")
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-uc", "PATH=/nonexistent; LABEL=x; launchctl() { echo LOADED >&3; }; exec 3>&1\n\(step)\necho REMOVED"]
        p.standardOutput = out; p.standardError = out
        try p.run()
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return (p.terminationStatus, said.contains("REMOVED"), said.contains("LOADED"), said)
    }

    @Test func filesAreRemovedOnlyAfterACompleteRestore() throws {
        let done = try restoreStep(helper: "exit 0")
        #expect(done.status == 0 && done.removed && !done.loaded)
        for (body, status) in [("exit 1", 1), ("exit 3", 3), ("exit 4", 4), ("kill -9 $$", 137), ("kill -ILL $$", 132)] as [(String, Int32)] {
            let r = try restoreStep(helper: body)
            #expect(r.status == status && !r.removed && r.loaded && r.said.contains("Nothing was removed"), "\(body): \(r)")
        }
        let unreadable = try restoreStep(helper: "exit 4")
        #expect(unreadable.said.contains("journal.json") && !unreadable.said.contains("press Retry"))
    }

    @Test func aMissingHelperWithARecordStopsTheUninstall() throws {
        for r in [try restoreStep(helper: nil), try restoreStep(helper: "exit 0", executable: false)] {
            #expect(r.status == 5 && !r.removed && r.said.contains("Install the helper again"))
        }
        let nothingLeft = try restoreStep(helper: nil, journal: false)
        #expect(nothingLeft.status == 0 && nothingLeft.removed)
    }

    /// The line that makes the folder for plctl, on scratch folders (without the owner, which needs root).
    @Test func anExistingBinFolderKeepsItsPermissions() throws {
        let line = try #require(try commands().first { $0.contains("-d /usr/local/bin") })
        #expect(line.hasPrefix("[ -d /usr/local/bin ] ||"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pl-bin-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let here = line.replacingOccurrences(of: "/usr/local/bin", with: "\"$1\"").replacingOccurrences(of: "-o root -g wheel ", with: "")
        func permissions() throws -> Int {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash"); p.arguments = ["-euc", here, "test", dir.path]
            try p.run(); p.waitUntilExit()
            #expect(p.terminationStatus == 0)
            return try #require(try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int)
        }
        #expect(try permissions() == 0o755)
        try FileManager.default.setAttributes([.posixPermissions: 0o775], ofItemAtPath: dir.path)
        #expect(try permissions() == 0o775)
    }
}
