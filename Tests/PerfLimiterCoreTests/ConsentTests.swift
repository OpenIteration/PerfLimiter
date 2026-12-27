// The gate in front of the undocumented controls.
import Testing
@testable import PerfLimiterCore

@Suite struct FirstUseConsent {
    @Test func nothingIsAllowedOnACleanInstall() {
        let c = ExperimentalConsent()
        #expect(c.allowed.isEmpty)
        #expect(c.gpuLevel(20) == 100)
        for k in ExperimentalControl.allCases {
            #expect(!c.permits(k, handingBack: false) && c.permits(k, handingBack: true))
        }
    }
    @Test func eachControlIsAllowedAndSavedByItself() {
        var c = ExperimentalConsent()
        c.allow(.fans)
        #expect(c.permits(.fans, handingBack: false) && !c.permits(.gpuMemory, handingBack: false) && c.gpuLevel(20) == 100)
        c.allow(.gpuPower)
        #expect(c.gpuLevel(20) == 20)
        #expect(ExperimentalConsent(saved: c.saved) == c)
        #expect(ExperimentalConsent(saved: ["fans", "something else"]).allowed == [.fans])
    }
    @Test func whatWasAlreadyInUseIsNotAskedAgain() {
        var c = ExperimentalConsent()
        c.keepInUse(gpuLevel: 100, fansFixed: false, gpuMemorySet: false)
        #expect(c.allowed.isEmpty)
        c.keepInUse(gpuLevel: 60, fansFixed: false, gpuMemorySet: true)
        #expect(c.allowed == [.gpuPower, .gpuMemory])
    }
    @Test func everyControlStatesTestedModelRiskAndRecovery() {
        #expect(ExperimentalControl.tested.contains("Mac16,5") && ExperimentalControl.tested.contains("macOS 27.3"))
        for k in ExperimentalControl.allCases { #expect(!k.risks.isEmpty && k.recovery.hasPrefix("Back to normal")) }
    }
}
