// The Compare runs page: what a file, a refusal, a reset and a copy do, and what it looks like.
import Testing
import SwiftUI
import AppKit
@testable import PerfLimiter
@testable import PerfLimiterCore

private func own(_ cohort: String = "desk-1", chip: Int = 30) -> Data {
    Data(#"{"schema":"perflimiter.comparison.v1","source":"local-summary","scope":"chip-during-generation","targetKind":"mac-gpu-calibrated-percent","cohort":"\#(cohort)","rows":[{"gpuTargetPct":null,"runs":5,"decodeTps":100,"promptTps":1000,"chipW":40},{"gpuTargetPct":50,"runs":5,"decodeTps":96,"promptTps":800,"chipW":\#(chip)}]}"#.utf8)
}

@MainActor @Suite struct CompareRuns {
    private func board() -> NSPasteboard { NSPasteboard(name: .init("pl-test-\(UUID().uuidString)")) }

    @Test func itStartsEmptyAndTheExampleStaysApart() {
        let desk = RunDesk()
        #expect(desk.runs == nil && desk.choice == nil && desk.goal == .start)
        desk.showExample()
        #expect(desk.runs?.source == .example && desk.mine == nil && desk.choice?.chosen.row.target == 30)
    }
    @Test func aFileCountsOnlyOnceItsRowsAreSaidToBelongTogether() {
        let desk = RunDesk()
        desk.take(own())
        #expect(desk.waiting?.cohort == "desk-1" && desk.runs == nil)
        desk.confirm()
        #expect(desk.runs == nil)                              // the box is not ticked
        desk.comparable = true; desk.confirm()
        #expect(desk.runs?.cohort == "desk-1" && desk.waiting == nil && desk.choice?.chosen.row.target == 50)
        desk.take(own("desk-2"))
        #expect(!desk.comparable && desk.runs?.cohort == "desk-1")       // the next file is asked about again
        desk.dropWaiting()
        #expect(desk.runs?.cohort == "desk-1" && desk.waiting == nil)
    }
    @Test func aBadFileKeepsTheLastGoodComparison() {
        let desk = RunDesk()
        desk.take(own()); desk.comparable = true; desk.confirm()
        desk.goal.minGeneration = 97
        desk.take(Data("{".utf8))
        #expect(desk.problem?.contains("Nothing was changed") == true && desk.runs?.cohort == "desk-1" && desk.goal.minGeneration == 97)
        desk.take(own("waits")); desk.take(Data())
        #expect(desk.waiting?.cohort == "waits" && desk.problem != nil)
        desk.showExample()
        #expect(desk.mine?.cohort == "desk-1" && desk.problem == nil)
        desk.showMine()
        #expect(desk.runs?.cohort == "desk-1")
    }
    @Test func resetTouchesOnlyTheGoalAndClearForgetsAll() {
        let desk = RunDesk()
        desk.take(own()); desk.comparable = true; desk.confirm()
        desk.goal = RunGoal(minGeneration: 60, minPrompt: 70)
        desk.resetGoal()
        #expect(desk.goal == .start && desk.runs != nil)
        desk.goal.protectsPrompts = true; desk.take(own("x")); desk.clear()
        #expect(desk.runs == nil && desk.mine == nil && desk.waiting == nil && desk.goal == .start && desk.problem == nil)
    }
    @Test func onlyAMacTargetIsForTheSliderOfThisMac() throws {
        let text = String(decoding: own(), as: UTF8.self).replacingOccurrences(of: "mac-gpu-calibrated-percent", with: "windows-gpu-default-power-percent")
        let desk = RunDesk()
        desk.take(Data(text.utf8)); desk.comparable = true; desk.confirm()
        let set = try #require(desk.runs), choice = try #require(desk.choice)
        #expect(set.targetKind == .windows && !choice.staysAsIs)
        #expect(!RunDesk.next(set.targetKind, staysAsIs: choice.staysAsIs).contains("set the GPU slider"))
        #expect(RunDesk.next(.mac, staysAsIs: false).contains("set the GPU slider"))
        _ = render(CompareRunsPage(desk: desk), width: 600, name: "compare-runs-graphics-card", dark: false)
    }
    @Test func theCopyLeavesTheLabelOut() {
        let desk = RunDesk(), b = board()
        defer { b.releaseGlobally() }
        desk.copy(to: b)
        #expect(b.string(forType: .string) == nil)             // nothing open, nothing copied
        desk.take(own("private-label")); desk.comparable = true; desk.confirm(); desk.copy(to: b)
        let text = b.string(forType: .string) ?? ""
        #expect(text.contains("GPU 50 %") && !text.contains("private-label"))
        desk.copyTemplate(to: b)
        #expect(b.string(forType: .string) == RunFile.template)
    }
    @Test func onlyAnOrdinaryFileIsReadAndNeverMoreThanAllowed() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pl-runs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func size(_ url: URL) -> Int? { try? RunDesk.bytes(of: url).get().count }
        let good = dir.appendingPathComponent("a.json"), big = dir.appendingPathComponent("b.json"), pipe = dir.appendingPathComponent("c.json")
        try own().write(to: good); try Data(count: 3 << 20).write(to: big)
        #expect(mkfifo(pipe.path, 0o600) == 0)
        #expect(size(good) == own().count && size(big) == RunFile.mostBytes + 1)
        #expect(size(pipe) == nil && size(dir) == nil && size(dir.appendingPathComponent("none")) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 3)      // reading left nothing behind
    }
    /// The page is read-only by construction: its source names none of the app's ways to act.
    @Test func thePageHasNoWayToAct() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["Sources/PerfLimiter/CompareRunsViews.swift", "Sources/PerfLimiterCore/RunComparison.swift", "Sources/PerfLimiterCore/StrictJSON.swift"] {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            for word in ["AppModel", "HelperClient", "LimitConfig", "Process(", "URLSession", "NWConnection", "UserDefaults", "AppStorage", ".write(", "logEvent"] { #expect(!text.contains(word), "\(file): \(word)") }
        }
    }
    @Test(arguments: [true, false]) func itIsDrawn(dark: Bool) {
        let desk = RunDesk(), look = dark ? "dark" : "light"
        #expect(render(CompareRunsPage(desk: desk), width: 600, name: "compare-runs-empty-\(look)", dark: dark).height > 100)
        desk.showExample()
        #expect(render(CompareRunsPage(desk: desk), width: 600, name: "compare-runs-example-\(look)", dark: dark).width == 600)
        desk.goal = RunGoal(minGeneration: 95, minPrompt: 90)
        _ = render(CompareRunsPage(desk: desk), width: 600, name: "compare-runs-defaults-\(look)", dark: dark)
        desk.take(own()); desk.take(Data("{}".utf8))
        _ = render(CompareRunsPage(desk: desk), width: 600, name: "compare-runs-file-\(look)", dark: dark)
    }
    @Test func atTheLargestTextNothingIsWiderThanTheSheet() {
        let desk = RunDesk(); desk.showExample(); desk.goal.protectsPrompts = true
        #expect(render(CompareRunsPage(desk: desk).appAccessibility(TextSize.allCases.last!), width: 600, name: "compare-runs-largest").width == 600)
    }
}

/// The four pages scripts/demo-compare-runs.sh draws, and what each of them has to say.
@MainActor @Suite struct CompareRunsDemo {
    @Test(arguments: [false, true]) func pages(dark: Bool) {
        let desk = RunDesk()
        func draw(_ name: String) { _ = render(CompareRunsPage(desk: desk), width: 600, name: "\(name)-\(dark ? "dark" : "light")", dark: dark) }
        #expect(desk.choice == nil)
        draw("1-empty")
        desk.showExample()
        #expect(desk.goal == RunGoal(minGeneration: 95) && desk.choice?.chosen.row.target == 30)
        draw("2-example-95")
        desk.goal = RunGoal(minGeneration: 95, minPrompt: 85)
        #expect(desk.choice?.chosen.row.target == 50)
        draw("3-long-prompts-85")
        desk.goal = RunGoal(minGeneration: 95, minPrompt: 90)
        #expect(desk.choice != nil && desk.choice?.chosen.row.target == nil)      // limits off
        draw("4-long-prompts-90")
    }
}
