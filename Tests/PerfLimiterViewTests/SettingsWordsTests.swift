// What the pages say when something is not known, not measured or not checked.
import Testing
import Foundation
import DonationKit
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

@MainActor @Suite struct HonestWords {
    @Test func aMissingTemperatureIsNotZero() {
        #expect(MonitorTab.temperature(0) == "No reading" && MonitorTab.temperature(51.24).hasSuffix("°C"))
    }
    @Test func whatASilentHelperHoldsIsNotKnown() throws {
        let gpu = try #require(ControlCatalog.entries.first { $0.fields.contains("gpu.cap") })
        let display = try #require(ControlCatalog.entries.first { $0.id == "brightness" })
        let ane = try #require(ControlCatalog.entries.first { $0.id == "ane" })
        #expect(ControlEntryRow.now(gpu, fields: [], helperSilent: true) == ["Not known until the helper answers."])
        #expect(ControlEntryRow.now(gpu, fields: [], helperSilent: false) == ControlCatalog.values(gpu, fields: []))
        #expect(ControlEntryRow.now(display, fields: [], helperSilent: true) == ControlCatalog.values(display, fields: []))
        #expect(ControlEntryRow.now(ane, fields: [], helperSilent: true).isEmpty)
    }
    @Test func onlyAChecksumThatExistsIsNamed() {
        #expect(!SupportView.verified(.solana).contains("checksum") && SupportView.verified(.solana).contains("address length"))
        for f in [NetworkInfo.Format.bitcoin, .evm, .tron] { #expect(SupportView.verified(f) == "Verified: checksum, fingerprint and QR read-back") }
    }
}

extension WholeApp { @MainActor @Suite(.serialized) struct SettingsFacts {
    private func model() -> AppModel { let m = AppModel(helper: HelperClient()); m.stopMonitoring(); return m }

    @Test func aFailedTemperatureEmptiesItsGraph() {
        let m = model()
        var s = TelemetrySample(); s.socTempC = 50
        m.ingest(s, elapsed: 1); #expect(m.tempHistory.values.last == 50)
        s.socTempC = 0; m.ingest(s, elapsed: 1); #expect(m.tempHistory.values == History().values)
    }
    @Test func theCeilingInUseHasNoPreview() {
        let m = model()
        m.config.enabled = true; m.battery.onAC = false
        #expect(m.mayPreviewCeiling(onAC: true) && !m.mayPreviewCeiling(onAC: false))
        m.battery.onAC = true
        #expect(!m.mayPreviewCeiling(onAC: true) && m.mayPreviewCeiling(onAC: false))
        #expect(m.ceilingPreviewHelp(onAC: true).contains("in use now") && m.ceilingPreviewHelp(onAC: false).hasPrefix("Shows"))
        // Then no ceiling is in use, and moving the slider shows nothing.
        m.optimizeOn = true
        #expect(!m.mayPreviewCeiling(onAC: false) && [true, false].allSatisfy { m.ceilingPreviewHelp(onAC: $0).hasPrefix("Works while") })
        m.optimizeOn = false
        m.config.enabled = false; #expect(!m.mayPreviewCeiling(onAC: false))
        #expect([true, false].allSatisfy { m.ceilingPreviewHelp(onAC: $0).hasPrefix("Works while") })
    }
    @Test func anAnswerInSettingsEndsTheFirstQuestion() {
        let m = model()
        m.askAboutLogin = true; m.onboarding = .login
        m.loginAnswered(); #expect(!m.askAboutLogin && m.onboarding == .controls)
        m.onboarding = .optimize; m.loginAnswered(); #expect(m.onboarding == .optimize)
    }
} }
