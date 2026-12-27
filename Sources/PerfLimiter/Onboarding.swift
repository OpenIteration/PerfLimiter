// Onboarding.swift: the three short first-run questions. Each can be skipped, nothing happens
// before its button, and "Skip all" ends it.
import SwiftUI
import PerfLimiterShared

enum OnboardingStep: Int, CaseIterable {
    case login, controls, optimize
    var next: OnboardingStep? { OnboardingStep(rawValue: rawValue + 1) }
    var progress: String { "\(rawValue + 1) of \(Self.allCases.count)" }
}

enum OnboardingWords {
    static let monitoring = "Readings work right away: PerfLimiter watches without changing anything."
    static let restore = "Whatever you switch on later, Restore everything in this panel hands it all back in one click."

    /// What can be set on this Mac, as far as the chip says.
    static func controls(hasGPUCap: Bool, fans: Int) -> [String] {
        ["CPU: a time budget for busy apps, and Low Power Mode.",
         hasGPUCap ? "GPU: a power cap for every app." : "GPU: this Mac has no power cap, so it is only shown.",
         fans > 0 ? "Fans: macOS's own control, or a fixed speed you choose." : "Fans: this Mac has none."]
    }
    static let admin = "Changing these needs a small helper. macOS asks for your administrator password once, when you install it. Watching needs neither."
}

extension AppModel {
    /// The answer to the login question: on to the next one unless macOS refused.
    func answerLogin(open: Bool) {
        if open { setLaunchAtLogin(true) } else { skipLoginChoice() }
        if !askAboutLogin { onboarding = .controls }
    }
    func advanceOnboarding() { onboarding = onboarding?.next }
    /// The preview is drawn only on the Optimize page, so that page is opened.
    func showOptimizePreview() {
        setOptimizeActivation(.preview)
        advanceOnboarding()
        go(to: "optimize", .optimize)
    }
    func endOnboarding() {
        if onboarding == .login { skipLoginChoice() }
        onboarding = nil
    }
}

struct OnboardingCard: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let step = model.onboarding {
            VStack(alignment: .leading, spacing: 6) {
                switch step {
                case .login: LoginChoiceCard()
                case .controls:
                    ControlsStepCard(hasGPUCap: model.chip.hasGPUPowerCap, fans: model.chip.fanCount, helperInstalled: model.helperInstalled,
                                     install: { model.installHelper(); model.advanceOnboarding() }, skip: model.advanceOnboarding)
                case .optimize:
                    OptimizeStepCard(keepPreview: model.showOptimizePreview,
                                     disable: { model.setOptimizeActivation(.disabled); model.advanceOnboarding() }, skip: model.advanceOnboarding)
                }
                HStack {
                    Text("Question \(step.progress)").scaledFont(.system(size: 10)).foregroundStyle(Ink.muted)
                    Spacer()
                    Button("Skip all") { model.endOnboarding() }.quietBubble().scaledFont(.system(size: 10.5))
                }
            }
        }
    }
}

private struct StepCard<Content: View>: View {
    let title: String, symbol: String
    @ViewBuilder var content: Content
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: symbol).scaledFont(.system(size: 12, weight: .semibold)).accessibilityAddTraits(.isHeader)
                content
            }
            .scaledFont(.system(size: 10.5))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ControlsStepCard: View {
    var hasGPUCap: Bool
    var fans: Int
    var helperInstalled: Bool
    var install: () -> Void
    var skip: () -> Void
    var body: some View {
        StepCard(title: "What can be controlled on this Mac", symbol: "slider.horizontal.3") {
            ForEach(OnboardingWords.controls(hasGPUCap: hasGPUCap, fans: fans), id: \.self) { Text("• " + $0).fixedSize(horizontal: false, vertical: true) }
            Text(OnboardingWords.admin).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            Text(OnboardingWords.restore).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                if helperInstalled { Button("Continue", action: skip).buttonStyle(.borderedProminent) }
                else {
                    Button("Install Helper…", action: install).buttonStyle(.borderedProminent)
                    Button("Skip", action: skip)
                }
            }
            .controlSize(.small)
        }
    }
}

struct OptimizeStepCard: View {
    var keepPreview: () -> Void
    var disable: () -> Void
    var skip: () -> Void
    var body: some View {
        StepCard(title: "Show what Optimize would do?", symbol: "wand.and.stars") {
            Text("Optimize can lower power use as the battery drains. In preview it only says what it would do; it changes nothing until you press Start.")
                .foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Show the preview", action: keepPreview).buttonStyle(.borderedProminent)
                Button("Keep it disabled", action: disable)
                Button("Skip", action: skip)
            }
            .controlSize(.small)
        }
    }
}
