import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct ModelFitAnswers {
    private func answer(weights: Double? = nil, billions: Double? = 8, shape: ModelShape? = nil, tokens: Int = 8192,
                        limit: Double? = 36) -> ModelFit.Answer {
        ModelFit.assess(weightsGB: weights, billions: billions, bits: 4, shape: shape, tokens: tokens, limitGB: limit).answer
    }
    private func unknown(_ a: ModelFit.Answer) -> Bool { if case .unknown = a { return true }; return false }

    @Test func theThreeAnswers() {
        #expect(answer() == .likely)
        #expect(answer(weights: 33, billions: 60) == .tight)
        #expect(answer(billions: 120) == .tooBig)
    }
    @Test func missingFactsGiveUnknownNotAGuess() {
        #expect(unknown(answer(limit: nil)))
        #expect(unknown(answer(billions: nil)))
        #expect(unknown(answer(weights: 5, billions: nil)))                  // no way to size the conversation
        #expect(unknown(answer(billions: .nan)))
        #expect(unknown(answer(tokens: 10)))
        #expect(unknown(answer(tokens: 2_000_000)))
        #expect(unknown(answer(shape: ModelShape(layers: 32, kvHeads: 8, headWidth: 128, contextLimit: 4096))))
        #expect(ModelFit.assess(weightsGB: nil, billions: nil, bits: 4, shape: nil, tokens: 8192, limitGB: 36).needGB == nil)
    }
    @Test func aCustomLengthAndTheModelsOwnNumbers() {
        let shape = ModelShape(layers: 32, kvHeads: 8, headWidth: 128)
        #expect(answer(weights: 5, billions: nil, shape: shape, tokens: 12_345) == .likely)
        #expect(answer(weights: 5, billions: nil, shape: shape, tokens: 1_000_000) == .tooBig)
    }
    @Test func theSettingsFile() {
        let json = #"{"num_hidden_layers":32,"num_attention_heads":32,"num_key_value_heads":8,"hidden_size":4096,"max_position_embeddings":131072}"#
        #expect(ModelShape(configJSON: Data(json.utf8)) == ModelShape(layers: 32, kvHeads: 8, headWidth: 128, contextLimit: 131_072))
        let nested = #"{"text_config":{"num_hidden_layers":2,"num_attention_heads":4,"head_dim":64}}"#
        #expect(ModelShape(configJSON: Data(nested.utf8)) == ModelShape(layers: 2, kvHeads: 4, headWidth: 64))
        for bad in ["", "[1]", "{}", #"{"num_hidden_layers":-1,"num_attention_heads":4,"head_dim":64}"#,
                    #"{"num_hidden_layers":2,"num_attention_heads":0,"hidden_size":64}"#,
                    #"{"num_hidden_layers":"32","num_attention_heads":4,"head_dim":64}"#] {
            #expect(ModelShape(configJSON: Data(bad.utf8)) == nil, "\(bad)")
        }
        #expect(ModelShape(configJSON: Data(count: 2_000_000)) == nil)
    }
}
