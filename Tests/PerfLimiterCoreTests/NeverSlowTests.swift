import Testing
@testable import PerfLimiterCore

private func p(_ pid: Int32, _ path: String, parent: Int32 = 1, name: String? = nil) -> ProcessRecord {
    ProcessRecord(id: ProcessIdentity(pid: pid, startSec: UInt64(pid), startUsec: 0), parent: parent, uid: 501,
                  name: name ?? String(path.split(separator: "/").last!), path: path)
}

@Suite struct NeverSlowTests {
    private let chrome = "/Applications/Google Chrome.app/Contents"
    private var mac: [ProcessRecord] {
        [p(10, chrome + "/MacOS/Google Chrome"),
         p(11, chrome + "/Frameworks/F.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)", parent: 10),
         p(12, "/Applications/Visual Studio Code.app/Contents/MacOS/Electron", name: "Electron"),
         p(13, "/opt/homebrew/bin/node", parent: 12), p(14, "/opt/homebrew/bin/worker", parent: 13),
         p(15, "/opt/homebrew/bin/node")]
    }
    private func covered(_ typed: [String], shown: [String: [String]] = [:]) -> [Int32] {
        NeverSlow.covered(mac, typed: typed) { shown[$0] ?? [] }.map(\.pid).sorted()
    }
    @Test func anAppCoversItsHelpers() { #expect(covered(["Google Chrome"]) == [10, 11]) }
    @Test func theNameOnScreenCountsAndSoDoesWhatTheAppStarted() {
        #expect(covered(["visual studio code"]) == [12, 13, 14])
        #expect(covered(["Code"], shown: ["/Applications/Visual Studio Code.app": ["Code"]]) == [12, 13, 14])
        #expect(covered(["Visual Studio Code.app"]) == [12, 13, 14])
    }
    @Test func aProgramNameStillWorks() {
        #expect(covered(["NODE"]) == [13, 14, 15])
        #expect(covered(["Google", ""]) == [])                              // whole names only
    }
    @Test func bundlesAlongAPath() {
        #expect(NeverSlow.bundles(of: "/A/X.app/Contents/Y.app/Contents/MacOS/Y") == ["/A/X.app", "/A/X.app/Contents/Y.app"])
        #expect(NeverSlow.bundles(of: "/usr/bin/x.app") == [])
    }
}
