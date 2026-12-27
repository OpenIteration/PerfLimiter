// Local AI figures: made-up rows, and lines shaped like those of scripts/llm-benchmark.py.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct LocalAIFigures {
    private func row(_ gpu: Int, _ prompt: Double?, _ generation: Double?, model: String = "m", source: AIRow.Source = .entered, watts: Double? = nil) -> AIRow {
        AIRow(model: model, gpu: gpu, prompt: prompt, generation: generation, chipWatts: watts, source: source)
    }
    private let set = AISet(model: "m", source: .entered)

    @Test func promptAndGenerationAreKeptApart() {
        let l = LocalAI.lines([row(100, 1000, 100, watts: 80), row(50, 600, 98, watts: 56), row(50, 620, 96, watts: 56), row(30, nil, 90)], of: set)
        #expect(l.map(\.gpu) == [100, 80, 50, 30])
        #expect(l[0].prompt == AIFigure(value: 1000, runs: 1, kept: nil))
        #expect(l[1].prompt == nil && l[1].generation == nil && l[1].tokensPerJoule == nil)
        #expect(l[2].prompt == AIFigure(value: 610, runs: 2, kept: 0.61))
        #expect(l[2].generation == AIFigure(value: 97, runs: 2, kept: 0.97))
        #expect(l[3].prompt == nil && l[3].generation?.kept == 0.9)
        #expect(l[0].tokensPerJoule?.value == 1.25 && l[3].tokensPerJoule == nil)
    }

    @Test func nothingIsComparedWithoutAFigureWithoutLimit() {
        let l = LocalAI.lines([row(50, 600, 90)], of: set)
        #expect(l[2].prompt?.value == 600 && l[2].prompt?.kept == nil && l[2].generation?.kept == nil)
    }

    @Test func modelsAndSourcesAreNotMixed() {
        let rows = [row(100, 1000, 100), row(50, 1, 1, model: "other"), row(50, 2, 2, source: .imported)]
        #expect(LocalAI.lines(rows, of: set)[2].prompt == nil)
        #expect(LocalAI.sets(rows) == [set, AISet(model: "other", source: .entered), AISet(model: "m", source: .imported)])
    }

    @Test func aResultsFileGivesFiguresAndNothingElse() {
        let text = """
        {"kind":"llm","level":"default","run":1,"model":"m1","tok_per_s":138.5,"long_prefill_tok_per_s":1570,"prefill_tok_per_s":40,"chip_w":86,"prompt":"not taken"}
        {"kind":"llm","level":"30","model":"m1","tok_per_s":133,"long_prefill_tok_per_s":null,"chip_w":0}
        {"kind":"llm","level":"abc","model":"m1","tok_per_s":1}
        {"kind":"llm","level":"50","model":"m1"}
        {"kind":"gpu","level":"50","model":"m1","tok_per_s":1}
        warm-up
        """
        let rows = LocalAI.rows(fromResults: Data(text.utf8))
        #expect(rows.map(\.gpu) == [100, 30])
        #expect(rows[0].prompt == 1570 && rows[0].generation == 138.5 && rows[0].chipWatts == 86 && rows[0].source == .imported)
        #expect(rows[1].prompt == nil && rows[1].chipWatts == nil)
        #expect(LocalAI.rows(fromResults: Data(count: 2_000_000)).isEmpty)
    }

    @Test func thePublishedRowsHaveNoEightyPercent() {
        let l = LocalAI.lines(LocalAI.published, of: AISet(model: LocalAI.publishedModel, source: .published))
        #expect(l[1].generation == nil)
        #expect(Int((l[3].prompt!.kept! * 100).rounded()) == 72 && Int((l[3].generation!.kept! * 100).rounded()) == 96)
    }
}
