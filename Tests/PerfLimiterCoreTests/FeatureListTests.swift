// docs/features.md names a file and a test for everything the app does. A name that no longer exists
// would claim a check nobody runs.
import Testing
import Foundation

@Suite struct FeatureList {
    @Test func everyFileAndTestItNamesExists() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func swift(in folder: String) throws -> [URL] {
            let all = try #require(FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            return all.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        }
        let list = try String(contentsOf: root.appendingPathComponent("docs/features.md"), encoding: .utf8)
        func named(_ pattern: String) throws -> Set<String> {
            let found = try NSRegularExpression(pattern: pattern).matches(in: list, range: NSRange(list.startIndex..., in: list))
            return Set(found.compactMap { Range($0.range(at: 1), in: list).map { String(list[$0]) } })
        }
        let code = Set(try swift(in: "Sources").map(\.lastPathComponent)), tests = try swift(in: "Tests")
        let suites = try tests.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        let files = try named("`([A-Za-z+]+\\.swift)`"), checks = try named("`([A-Za-z]+Tests)`")
        #expect(files.count > 50 && checks.count > 50)
        #expect(files.subtracting(code).isEmpty)
        let known = Set(tests.map { $0.deletingPathExtension().lastPathComponent })
        #expect(checks.filter { !known.contains($0) && !suites.contains("struct \($0) ") }.isEmpty)
    }
}
