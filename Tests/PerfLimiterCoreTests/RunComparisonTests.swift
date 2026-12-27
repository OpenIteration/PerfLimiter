// Compare runs: the file format, the choice and the words. The vectors in shared/comparison/v1 are
// the ones every app that reads the format has to pass.
import Testing
import Foundation
@testable import PerfLimiterCore

private let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("shared/comparison/v1")
private func shared(_ name: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }
private func d(_ s: String) -> Decimal { Decimal(string: s)! }

/// A valid local file with one thing changed.
private func file(_ rows: String = #"{"gpuTargetPct": null, "runs": 3, "decodeTps": 100, "promptTps": 1000, "chipW": 40}, {"gpuTargetPct": 50, "runs": 3, "decodeTps": 96, "promptTps": 800, "chipW": 30}"#,
                  schema: String = "perflimiter.comparison.v1", source: String = "local-summary", scope: String = "chip-during-generation",
                  cohort: String = "mine-1", kind: String? = "mac-gpu-calibrated-percent", extra: String = "") -> Data {
    Data("""
    {"schema": "\(schema)", "source": "\(source)", "scope": "\(scope)", "cohort": "\(cohort)", \(kind.map { "\"targetKind\": \"\($0)\"," } ?? "") \(extra) "rows": [\(rows)]}
    """.utf8)
}
private func file(_ rows: [String]) -> Data { file(rows.joined(separator: ",")) }
private func problem(_ data: Data) -> String? { if case .failure(let p) = RunFile.read(data) { p.text } else { nil } }
private func row(_ target: String, runs: String = "3", decode: String = "96", prompt: String = "800", chip: String = "30", more: String = "") -> String {
    #"{"gpuTargetPct": \#(target), "runs": \#(runs), "decodeTps": \#(decode), "promptTps": \#(prompt), "chipW": \#(chip)\#(more)}"#
}
private let base = row("null", decode: "100", prompt: "1000", chip: "40")

@Suite struct RunFileReading {
    @Test func theExampleFileIsTheBuiltInExample() throws {
        #expect(try RunFile.read(shared("example.json")).get() == RunExample.set)
        #expect(RunExample.set.rows.map(\.target) == [nil, 50, 30, 10])
    }
    @Test func theTemplateIsTheSharedOneAndIsRefusedUntilFilledIn() throws {
        #expect(try shared("template.json") == Data(RunFile.template.utf8))
        #expect(problem(Data(RunFile.template.utf8))?.contains("“runs” must be a whole number") == true)
        let filled = RunFile.template.replacingOccurrences(of: ": 0,", with: ": 3,").replacingOccurrences(of: ": 0}", with: ": 3}")
        #expect(try RunFile.read(Data(filled.utf8)).get().rows.count == 2)
    }
    /// The filled-in file in the guide is accepted, and does what the guide says it does.
    @Test func theGuideShowsAFileThatWorks() throws {
        let guide = try String(contentsOf: folder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/compare-runs.md"), encoding: .utf8)
        let json = try #require(guide.components(separatedBy: "```json\n").dropFirst().first?.components(separatedBy: "```").first)
        let set = try RunFile.read(Data(json.utf8)).get()
        #expect(RunSelection.choose(from: set, goal: RunGoal(minGeneration: 95)).chosen.row.target == 50)
        #expect(RunSelection.choose(from: set, goal: RunGoal(minGeneration: 95, minPrompt: 85)).chosen.row.target == nil)
    }
    @Test func ownRowsMayComeInAnyOrder() throws {
        let set = try RunFile.read(file([row("10"), base, row("100"), row("0")].joined(separator: ","))).get()
        #expect(set.rows.map(\.target) == [nil, 100, 10, 0] && set.source == .local && set.cohort == "mine-1")
    }
    @Test func windowsTargetsKeepTheirOwnName() throws {
        let set = try RunFile.read(file(kind: "windows-gpu-default-power-percent")).get()
        #expect(set.targetKind == .windows && set.targetKind.title.contains("graphics card") && !set.targetKind.title.contains("Mac"))
    }

    @Test(arguments: [
        ("nothing", ""), ("not JSON", "hello"), ("a list", "[]"), ("cut off", #"{"schema": "perflimiter.comparison.v1", "source""#),
        ("text after the end", String(decoding: file(), as: UTF8.self) + "x"), ("two files", String(decoding: file() + file(), as: UTF8.self)),
        ("deep nesting", String(repeating: "[", count: 100_000)),
    ])
    func whatIsNotOneWholeFileIsRefused(name: String, text: String) { #expect(problem(Data(text.utf8)) != nil, "\(name)") }

    @Test func theHeadIsChecked() {
        #expect(problem(file(schema: "perflimiter.comparison.v2"))?.contains("v2") == true)
        #expect(problem(file(source: "somebody"))?.contains("source") == true)
        for scope in ["whole-mac", "gpu-during-generation", ""] { #expect(problem(file(scope: scope))?.contains("scope") == true) }
        for cohort in ["", "a b", "/Users/me/x", "..\\\\x", "é", String(repeating: "a", count: 65)] { #expect(problem(file(cohort: cohort))?.contains("cohort") == true, "\(cohort)") }
        #expect(problem(file(cohort: String(repeating: "a", count: 64))) == nil)
        #expect(problem(file(kind: nil))?.contains("targetKind") == true)
        #expect(problem(file(kind: "watts"))?.contains("targetKind") == true)
        #expect(problem(file(extra: #""model": "secret","#))?.contains("“model” in the file") == true)
    }
    @Test func aFileMayNotSayTheSameThingTwice() {
        #expect(problem(file(extra: #""cohort": "other","#))?.contains("twice") == true)
        #expect(problem(file(extra: #""c\u006fhort": "other","#))?.contains("twice") == true)       // the same name, written differently
        #expect(problem(file(base + "," + row("50", more: #", "chipW": 1"#)))?.contains("twice") == true)
        #expect(problem(file([base, row("50"), row("50", chip: "20")].joined(separator: ",")))?.contains("GPU 50 % is there twice") == true)
        #expect(problem(file([base, base].joined(separator: ",")))?.contains("two baselines") == true)
    }
    @Test func aBaselineIsNeeded() {
        #expect(problem(file(row("50")))?.contains("baseline is missing") == true)
        #expect(problem(file(""))?.contains("rows") == true)
        #expect(problem(file(row("null", decode: "0")))?.contains("above zero") == true)
        #expect(problem(file(#"{"runs": 3, "decodeTps": 1, "promptTps": 1, "chipW": 1}"#))?.contains("gpuTargetPct") == true)
        #expect(problem(file(base)) == nil)                                                         // alone it is valid; there is just nothing to choose
    }
    @Test(arguments: ["0", "-1", "1e999", "1e10", "1e-7", "NaN", "Infinity", "null", "true", "\"96\"", "[96]", "01", "1.", ".5", "+5", "0x10", "1234567890123456789012345"])
    func figuresAreFiniteNumbersAboveZero(bad: String) {
        for r in [row("50", decode: bad), row("50", prompt: bad), row("50", chip: bad)] { #expect(problem(file(base + "," + r)) != nil, "\(bad)") }
    }
    @Test(arguments: ["0", "-3", "2.5", "3.0", "1e1", "1000001", "99999999999999999999", "null", "true", "\"3\""])
    func runsAreAWholeNumber(bad: String) { #expect(problem(file(base + "," + row("50", runs: bad)))?.contains("runs") == true) }
    @Test(arguments: ["-1", "101", "50.5", "50.0", "\"50\"", "true"])
    func targetsAreWholePercent(bad: String) { #expect(problem(file(base + "," + row(bad)))?.contains("gpuTargetPct") == true) }
    @Test func aMisspeltOrMissingFieldIsNamed() {
        #expect(problem(file(base + "," + row("50", more: #", "chipWspread": 1"#)))?.contains("“chipWspread” in row 2") == true)
        #expect(problem(file(base + #","# + #"{"gpuTargetPct": 50, "runs": 3, "decodeTps": 96, "chipW": 30}"#))?.contains("Row 2: “promptTps”") == true)
        #expect(problem(file(base + "," + row("50", more: #", "chipWSpread": -1"#)))?.contains("chipWSpread") == true)
    }
    @Test func sizeIsLimited() {
        let all: [String] = [base] + (0...100).map { row("\($0)") }, tooMany: [String] = all + [row("5")]
        #expect(problem(file(all)) == nil)                      // 102 rows, every target
        #expect(problem(file(tooMany.joined(separator: ",")))?.contains("more than 102") == true)
        var big = file(); big.append(Data(repeating: 32, count: RunFile.mostBytes - big.count))
        #expect(problem(big) == nil)
        big.append(32)
        #expect(problem(big)?.contains("1 MB") == true)
    }
    @Test func messagesDoNotPassOnControlCharactersOrLongTexts() {
        let odd = problem(file(extra: "\"a\\u0007\\u202e\(String(repeating: "x", count: 500))\": 1,")) ?? ""
        #expect(odd.count < 140 && !odd.unicodeScalars.contains("\u{7}") && !odd.unicodeScalars.contains("\u{202e}"))
    }
    @Test func otherFiguresCannotBorrowTheExamplesName() {
        #expect(problem(file(source: "published-example", cohort: "m4max-48gb-ac-example"))?.contains("figures differ") == true)
    }
}

@Suite struct RunChoosing {
    private struct Cases: Decodable {
        struct Example: Decodable { var minGeneration: Int; var minPrompt: Int?; var expected: Int? }
        struct Own: Decodable { var name: String; var minGeneration: Int; var minPrompt: Int?; var expected: Int?; var rows: [[Decimal?]] }
        var example: [Example]; var rows: [Own]
    }
    @Test func theSharedVectors() throws {
        let cases = try JSONDecoder().decode(Cases.self, from: shared("cases.json"))
        #expect(cases.example.count == 6 && cases.rows.count >= 7)
        for c in cases.example {
            #expect(RunSelection.choose(from: RunExample.set, goal: RunGoal(minGeneration: c.minGeneration, minPrompt: c.minPrompt)).chosen.row.target == c.expected, "\(c)")
        }
        // Read back through the text, as an app would: JSONDecoder's own Decimal goes through Double.
        let raw = try #require(JSONSerialization.jsonObject(with: shared("cases.json")) as? [String: Any])["rows"] as? [[String: Any]] ?? []
        for (c, o) in zip(cases.rows, raw) {
            let rows = (o["rows"] as? [[Any]] ?? []).map { r in row(r[0] is NSNull ? "null" : "\(r[0])", runs: "\(r[1])", decode: "\(r[2])", prompt: "\(r[3])", chip: "\(r[4])") }
            let set = try RunFile.read(file(rows.joined(separator: ","))).get()
            #expect(RunSelection.choose(from: set, goal: RunGoal(minGeneration: c.minGeneration, minPrompt: c.minPrompt)).chosen.row.target == c.expected, "\(c.name)")
        }
    }
    @Test func everyRowSaysWhy() {
        let c = RunSelection.choose(from: RunExample.set, goal: RunGoal(minGeneration: 95, minPrompt: 85))
        #expect(c.verdicts.map(\.reason) == [.higherPower, .chosen, .missesPrompt, .missesBoth])
        #expect(RunSelection.choose(from: RunExample.set, goal: .start).verdicts.map(\.reason) == [.higherPower, .higherPower, .chosen, .missesGeneration])
    }
    @Test func aTieSaysSo() throws {
        let set = try RunFile.read(file([base, row("60", chip: "30"), row("20", chip: "30")].joined(separator: ","))).get()
        #expect(RunSelection.choose(from: set, goal: RunGoal(minGeneration: 50)).verdicts.map(\.reason) == [.higherPower, .chosen, .samePower])
    }
    @Test func stayingAsIsHasTwoReasons() throws {
        let none = RunSelection.choose(from: RunExample.set, goal: RunGoal(minGeneration: 95, minPrompt: 90))
        #expect(none.staysAsIs && none.onlyBaselineQualifies && RunWords.headline(none) == "Keep current defaults for this goal.")
        let set = try RunFile.read(file(base + "," + row("70", chip: "41"))).get()
        let worse = RunSelection.choose(from: set, goal: .start)
        #expect(worse.staysAsIs && !worse.onlyBaselineQualifies)
        #expect(RunWords.detail(none, baseline: set.baseline) != RunWords.detail(worse, baseline: set.baseline))
    }
    @Test func extremeFiguresStayFinite() throws {
        let set = try RunFile.read(file(row("null", decode: "1000000000", prompt: "0.000001", chip: "1000000000") + "," + row("1", decode: "0.000001", prompt: "1000000000", chip: "0.000001"))).get()
        let c = RunSelection.choose(from: set, goal: RunGoal(minGeneration: 1))
        #expect(c.staysAsIs && c.verdicts.allSatisfy { $0.generationKept.isFinite && $0.promptKept.isFinite && $0.powerRatio.isFinite })
    }
    @Test func aGoalStaysBetweenOneAndAHundred() {
        var g = RunGoal(minGeneration: 0, minPrompt: 400)
        #expect(g.minGeneration == 1 && g.minPrompt == 100)
        g.minGeneration = 900; #expect(g.minGeneration == 100)
        #expect(RunGoal.start.minGeneration == 95 && !RunGoal.start.protectsPrompts && RunGoal.start.minPrompt == 85)
    }
}

@Suite struct RunTrust {
    private func set(_ spread: String, runs: String = "5") throws -> RunSet {
        try RunFile.read(file(row("null", runs: runs, decode: "100", prompt: "1000", chip: "40", more: spread) + "," + row("50", runs: runs, chip: "38", more: spread))).get()
    }
    private let all = #", "decodeTpsSpread": 1, "promptTpsSpread": 10, "chipWSpread": "#
    @Test func differencesInsideTheSpreadAreUncertain() throws {
        let wide = try set(all + "3"), c = RunSelection.choose(from: wide, goal: RunGoal(minGeneration: 50))
        #expect(c.chosen.row.target == 50 && c.chosen.powerCertainty == .withinSpread && c.chosen.generationCertainty == .clear)
        #expect(RunWords.trust(wide, c).contains { $0.contains("uncertain") } && !RunWords.trust(wide, c).contains { $0.contains("variation unknown") })
        let narrow = try set(all + "0.5"), n = RunSelection.choose(from: narrow, goal: RunGoal(minGeneration: 50))
        #expect(n.chosen.powerCertainty == .clear && !RunWords.trust(narrow, n).contains { $0.contains("uncertain") })
        #expect(n.verdicts[0].powerCertainty == nil)
    }
    @Test func withoutASpreadTheVariationIsUnknown() throws {
        for s in [try set(""), RunExample.set] {
            let c = RunSelection.choose(from: s, goal: .start)
            #expect(c.verdicts[1].powerCertainty == .unknown && RunWords.trust(s, c).contains("Run-to-run variation unknown."))
        }
        let one = try set(all + "0", runs: "1")                              // one run cannot have varied
        #expect(RunSelection.choose(from: one, goal: .start).verdicts[1].powerCertainty == .unknown)
    }
    /// Limits off 40 W, then one row for each target: 100 tok/s all, so that only the chip power decides.
    private func power(_ rows: [(Int, String, String)], base: String = "40", runs: String = "5") throws -> (RunSet, RunChoice) {
        let more = { (w: String) in #", "decodeTpsSpread": 1, "promptTpsSpread": 10, "chipWSpread": "# + w }
        let set = try RunFile.read(file([row("null", runs: runs, decode: "100", prompt: "1000", chip: base, more: more("0.1"))]
                                        + rows.map { row("\($0.0)", runs: runs, decode: "100", prompt: "1000", chip: $0.1, more: more($0.2)) })).get()
        return (set, RunSelection.choose(from: set, goal: .start))
    }
    @Test func theRunnerUpInsideTheSpreadIsNamed() throws {
        let (set, c) = try power([(80, "34", "1"), (70, "30", "4")])              // exactly as far apart as the runs
        #expect(c.chosen.row.target == 70 && c.verdicts.map(\.close) == [false, true, false])
        let text = RunWords.detail(c, baseline: set.baseline)
        #expect(text.contains("GPU 80 % also met your goal") && text.hasSuffix("Which uses less is uncertain."))
        #expect(RunWords.reason(c.verdicts[1], in: c).hasSuffix("uncertain") && RunWords.copy(set, c).contains("Which uses less is uncertain."))
        #expect(!RunWords.trust(set, c).contains { $0.contains("to limits off is no larger") }, "against limits off it is clear")
    }
    @Test func aClearOrUnknownDistanceNamesNobody() throws {
        for (set, c) in [try power([(80, "34", "1"), (70, "30", "3.9999")]), try power([(80, "34", "9"), (70, "30", "9")], runs: "1")] {
            #expect(!c.verdicts.contains(where: \.close) && !RunWords.detail(c, baseline: set.baseline).contains("uncertain"))
        }
        let ex = RunSelection.choose(from: RunExample.set, goal: .start)          // the published table gives no spreads
        #expect(!RunWords.detail(ex, baseline: RunExample.set.baseline).contains("uncertain"))
    }
    @Test func aRowThatMissesTheGoalIsNoRunnerUp() throws {
        let more = #", "decodeTpsSpread": 1, "promptTpsSpread": 10, "chipWSpread": 9"#
        let set = try RunFile.read(file([row("null", decode: "100", chip: "40", more: more), row("70", decode: "99", chip: "30", more: more), row("50", decode: "50", chip: "29", more: more)])).get()
        #expect(!RunSelection.choose(from: set, goal: .start).verdicts[2].close)
    }
    @Test func limitsOffMayWinByAHairAndManyAreCounted() throws {
        let (set, c) = try power([(70, "40.05", "1")])
        #expect(c.staysAsIs && RunWords.detail(c, baseline: set.baseline).contains("GPU 70 % also met your goal"))
        let (_, two) = try power([(80, "31", "4"), (75, "31.5", "4"), (70, "30", "4")])
        #expect(RunWords.closeCall(two).hasPrefix(" GPU 80 % and GPU 75 % also met"))
        let (_, many) = try power([(90, "31", "4"), (85, "31", "4"), (80, "31", "4"), (75, "31", "4"), (70, "30", "4")])
        #expect(RunWords.closeCall(many).hasPrefix(" 4 other targets also met"))
    }
    @Test func fewRunsAreForExploring() throws {
        let ex = RunSelection.choose(from: RunExample.set, goal: .start)
        #expect(RunWords.trust(RunExample.set, ex).contains { $0.contains("Means of 2 runs") && $0.contains("exploring") })
        let five = try set(all + "0.5"), c = RunSelection.choose(from: five, goal: .start)
        #expect(!RunWords.trust(five, c).contains { $0.contains("exploring") } && RunWords.trust(five, c).contains { $0.contains("battery") })
    }
}

@Suite struct RunWording {
    @Test func bothSpeedsAreAlwaysNamed() {
        let c = RunSelection.choose(from: RunExample.set, goal: .start), text = RunWords.detail(c, baseline: RunExample.set.baseline)
        for figure in [66.2, 86.0, 95.8, 71.8] { #expect(text.contains(String.localizedStringWithFormat("%.1f", figure)), "\(figure)") }
        #expect(RunWords.headline(c).hasPrefix("GPU 30 % used the least chip power"))
    }
    @Test func roundingNeverHidesAMiss() {
        #expect(RunWords.kept(0.94999, minimum: 95) == String.localizedStringWithFormat("%.3f %%", 94.999))
        #expect(RunWords.kept(0.95, minimum: 95) == String.localizedStringWithFormat("%.1f %%", 95.0))
        #expect(RunWords.kept(0.958, minimum: 96) == String.localizedStringWithFormat("%.1f %%", 95.8))
        #expect(RunWords.kept(0.94999, minimum: nil) == String.localizedStringWithFormat("%.1f %%", 95.0))
    }
    /// Every whole percent, met exactly: one digit is enough, however the share comes out as a Double.
    @Test func meetingTheMinimumExactlyNeedsNoMoreDigits() throws {
        for base in ["3", "7", "138.7"] {
            for percent in 1...100 {
                let set = try RunFile.read(file([row("null", decode: base, prompt: base, chip: "40"),
                                                 row("50", decode: "\(d(base) * Decimal(percent) / 100)", prompt: base, chip: "30")])).get()
                let c = RunSelection.choose(from: set, goal: RunGoal(minGeneration: percent))
                #expect(c.chosen.row.target == 50 && RunWords.keptGeneration(c.chosen, c.goal) == String.localizedStringWithFormat("%.1f %%", Double(percent)), "\(base), \(percent)")
            }
        }
        #expect(RunWords.kept(0.95.nextDown, minimum: 95, enough: true) == String.localizedStringWithFormat("%.1f %%", 95.0))
        #expect(RunWords.kept(0.95, minimum: 95, enough: false) == "just under 95 %")      // a miss is never shown as met
    }
    @Test func theCopyNamesNothingPrivate() throws {
        let set = try RunFile.read(file(cohort: "secret-label")).get()
        for text in [RunWords.copy(set, RunSelection.choose(from: set, goal: RunGoal(minGeneration: 50, minPrompt: 60))),
                     RunWords.copy(RunExample.set, RunSelection.choose(from: RunExample.set, goal: .start))] {
            for word in ["secret-label", "m4max-48gb", "Qwen", "oMLX", "/Users", "json", NSUserName()] { #expect(!text.contains(word), "\(word)") }
            #expect(text.contains("Limits off") && text.contains("Goal: keep at least") && text.contains("calibrated"))
        }
    }
}
