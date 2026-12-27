// Reading measured results from made-up files.
import Testing
import Foundation
@testable import PerfLimiterCore

private func row(_ level: String, _ run: Int, seconds: Double, watts: Double, tokens: Int = 1500, model: String = "m") -> String {
    #"{"kind":"llm","level":"\#(level)","run":\#(run),"model":"\#(model)","ttft_s":0.2,"prompt_tokens":40,"long_prompt_tokens":4500,"long_ttft_s":9,"decode_s":\#(seconds),"tokens":\#(tokens),"chip_w":\#(watts)}"#
}

@Suite struct LocalAIResults {
    @Test func ratesWithANamedSensorAndAVerdictFromThreePairs() {
        let text = (1...3).flatMap { [row("default", $0, seconds: 10, watts: 100), row("50", $0, seconds: 20, watts: 40)] }.joined(separator: "\n")
        #expect(ResultImport.modelLines(ResultImport.modelRuns(text)) == [
            "m, default: 150.0 tokens/s, prompt 500 tokens/s, 1.50 tokens/J (chip power), 3 runs",
            "m, 50: 75.0 tokens/s, prompt 500 tokens/s, 1.88 tokens/J (chip power), 3 runs",
            "50 against default: 50 % of its speed."])
    }
    @Test func theShortRequestGivesNoPromptSpeed() {
        let runs = ResultImport.modelRuns(#"{"model":"m","ttft_s":0.5,"prompt_tokens":40,"decode_s":10,"tokens":1500}"#)
        #expect(ResultImport.modelLines(runs) == ["m: 150.0 tokens/s, 1 run"])
    }
    @Test func twoPairsOrOtherWorkAreNotCompared() {
        let two = (1...2).flatMap { [row("default", $0, seconds: 10, watts: 100), row("50", $0, seconds: 20, watts: 40)] }.joined(separator: "\n")
        #expect(ResultImport.modelLines(ResultImport.modelRuns(two)).last?.contains("At least 3 complete pairs") == true)
        let other = [row("default", 1, seconds: 10, watts: 100), row("50", 1, seconds: 5, watts: 40, tokens: 400)].joined(separator: "\n")
        #expect(ResultImport.modelLines(ResultImport.modelRuns(other)).last?.contains("different amounts of work") == true)
    }
    @Test func anOllamaAnswerKeepsNoText() {
        let json = #"{"model":"llama","response":"a private answer","prompt":"a private question","context":[1,2],"prompt_eval_count":20,"prompt_eval_duration":100000000,"eval_count":300,"eval_duration":6000000000}"#
        let runs = ResultImport.modelRuns(json)
        #expect(runs.count == 1 && runs[0].tokensPerSecond == 50 && runs[0].tokensPerJoule == nil)
        #expect(ResultImport.summary(Data(json.utf8)) == ["llama: 50.0 tokens/s, prompt 200 tokens/s, 1 run"])
        #expect(!String(describing: runs).contains("private"))
    }
    @Test func rubbishSaysSo() {
        #expect(ResultImport.summary(Data("hello".utf8))[0].hasPrefix("No results"))
        #expect(ResultImport.modelRuns(#"{"model":"m","tokens":0,"decode_s":-1}"#).isEmpty)
    }
    @Test func aNumberFarTooLargeIsNoResult() {
        for text in [#"{"model":"m","eval_count":1e19,"eval_duration":1}"#, #"{"model":"m","tokens":1e19,"decode_s":1}"#] {
            #expect(ResultImport.summary(Data(text.utf8))[0].hasPrefix("No results"))
        }
        // The rest of the row still counts.
        let runs = ResultImport.modelRuns(#"{"model":"m","tokens":100,"decode_s":1,"run":1e300,"long_prompt_tokens":1e19}"#)
        #expect(runs.map(\.run) == [1] && runs.first?.promptTokens == nil)
    }
}

@Suite struct FrameLogs {
    private func log(_ column: String, fast: Int, slow: Int) -> String {
        var lines = ["Application,ProcessID,\(column),Dropped"]
        lines += Array(repeating: "game.exe,1,10.0,0", count: fast) + Array(repeating: "game.exe,1,40.0,0", count: slow)
        lines += ["\"tool, the.exe\",2,5.0,0", "game.exe,1,NA,0", "cut off"]
        return lines.joined(separator: "\r\n")
    }
    @Test(arguments: ["MsBetweenPresents", "FrameTime"]) func percentilesOfTheBusiestApp(column: String) throws {
        let f = try #require(ResultImport.frames(log(column, fast: 190, slow: 10)))
        #expect(f.app == "game.exe" && f.frames == 200)
        #expect(f.median == 10 && f.p95 == 10 && f.p99 == 40)
        #expect(abs(f.averageFPS - 1000 * 200 / 2300) < 0.01)
    }
    @Test func tooFewFramesOrNoColumn() {
        #expect(ResultImport.frames(log("MsBetweenPresents", fast: 50, slow: 0)) == nil)
        #expect(ResultImport.frames("a,b\n1,2") == nil)
    }
}
