// ConsentViews.swift: the one-time question before an undocumented control is used.
import SwiftUI
import PerfLimiterCore

extension AppModel {
    private static let consentKey = "consent.v1"

    static func loadConsent() -> ExperimentalConsent {
        var c = ExperimentalConsent(saved: UserDefaults.standard.stringArray(forKey: consentKey))
        if UserDefaults.standard.object(forKey: consentKey) == nil {
            c.keepInUse(gpuLevel: 100, optimizeGPU: OptimizeTicks.read(.standard)?.contains(.gpuCap) == true,
                        fansFixed: !(UserDefaults.standard.array(forKey: "fan.lastSpeeds") ?? []).isEmpty,
                        gpuMemorySet: UserDefaults.standard.integer(forKey: "gpuMemory.lastMB") > 0)
        }
        return c
    }
    /// The developer's own checks drive the controls without a person at the screen.
    private var developerCheck: Bool { FanCheck.logPath != nil }

    /// True when the request may go on; otherwise the question is put up and nothing changes.
    func mayUse(_ control: ExperimentalControl, handingBack: Bool = false) -> Bool {
        if developerCheck || consent.permits(control, handingBack: handingBack) { return true }
        consentAsked.insert(control)
        return false
    }
    var allowedGPULevel: (Int) -> Int { { [consent, developerCheck] in developerCheck ? $0 : consent.gpuLevel($0) } }

    func answerConsent(_ control: ExperimentalControl, allow: Bool) {
        consentAsked.remove(control)
        guard allow else { return }
        consent.allow(control)
        UserDefaults.standard.set(consent.saved, forKey: Self.consentKey)
        // Allowing changes nothing by itself: the person then moves the control. A profile already in
        // use is the exception, since it asked for its GPU limit when it was chosen.
        if control == .gpuPower { profiles.allowedMore() }
    }
    /// With the helper's first answer: settings made before the question existed stay allowed.
    func keepControlsInUse() {
        guard UserDefaults.standard.object(forKey: Self.consentKey) == nil else { return }
        consent.keepInUse(gpuLevel: config.effectiveGPU, optimizeGPU: optimizeAllowed.contains(.gpuCap),
                          fansFixed: config.fanRPM != nil || config.fanRPMs != nil, gpuMemorySet: config.gpuMemoryMB != nil)
        UserDefaults.standard.set(consent.saved, forKey: Self.consentKey)
    }
}

/// Shown where the controls are, for each one that was just reached for.
struct ConsentRows: View {
    @EnvironmentObject var model: AppModel
    /// One control alone, where only that one stands.
    var only: ExperimentalControl? = nil
    var body: some View {
        ForEach(ExperimentalControl.allCases.filter { model.consentAsked.contains($0) && (only == nil || only == $0) }, id: \.self) { c in
            VStack(alignment: .leading, spacing: 5) {
                Label("\(c.title) is experimental. Use it on this Mac?", systemImage: "flask").scaledFont(.system(size: 11.5, weight: .semibold))
                ForEach([c.risks, ExperimentalControl.tested, c.recovery], id: \.self) {
                    Text($0).scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Not now") { model.answerConsent(c, allow: false) }
                    Button("Allow \(c.title)") { model.answerConsent(c, allow: true) }
                }
                .controlSize(.small)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
        }
    }
}
