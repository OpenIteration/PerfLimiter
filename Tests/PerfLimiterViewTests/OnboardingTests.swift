// The three first-run questions.
import Testing
@testable import PerfLimiter

@Suite struct FirstRunQuestions {
    @Test func threeInOrderThenDone() {
        #expect(OnboardingStep.allCases == [.login, .controls, .optimize])
        #expect(OnboardingStep.login.next == .controls && OnboardingStep.controls.next == .optimize && OnboardingStep.optimize.next == nil)
        #expect(OnboardingStep.controls.progress == "2 of 3")
    }
    @Test func theControlsNamedAreTheOnesThisMacHas() {
        #expect(OnboardingWords.controls(hasGPUCap: false, fans: 0).joined().contains("no power cap"))
        #expect(OnboardingWords.controls(hasGPUCap: false, fans: 0).joined().contains("has none"))
        #expect(OnboardingWords.controls(hasGPUCap: true, fans: 2).joined().contains("a power cap for every app"))
        #expect(OnboardingWords.restore.contains("one click"))
    }
}
