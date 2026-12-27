// Faults found by reviewing the way from 2.4.2 and 2.5.0 to this version and back.
import Testing
import Foundation
@testable import PerfLimiterCore
import PerfLimiterShared

@Suite struct SwitchedOffControlsAcrossARestart {
    /// The Mac restarts (the app quits first), or only the helper does (an update, `plctl restart`).
    @Test(arguments: [true, false]) func oneThePersonSwitchedOffStaysOff(macRestarts: Bool) {
        let h = SimulatedHelper(resume: true)
        h.limitsOn()
        h.core.setSwitch(gpuKey, on: false)
        #expect(h.gpu.hardware == .systemManaged)
        if macRestarts { h.appQuit(poweringOff: true) }
        h.stop(); h.boot()
        #expect(h.token != nil && h.ac.hardware == .number(1))            // the other control is back
        #expect(h.gpu.hardware == .systemManaged)
        #expect(h.core.isSwitchedOff(gpuKey))                             // and the switch shows why
        h.stop(); h.boot()
        #expect(h.gpu.hardware == .systemManaged)                         // the next restart as well
    }
    @Test(arguments: [true, false]) func oneThePersonTookBackStaysTheirs(macRestarts: Bool) {
        let h = SimulatedHelper(resume: true)
        h.limitsOn()
        h.ac.hardware = .number(2)                                        // changed by hand
        _ = h.core.observe()
        if macRestarts { h.appQuit(poweringOff: true) }
        h.stop(); h.boot()
        #expect(h.gpu.hardware == .number(35) && h.ac.hardware == .number(2))
        #expect(h.core.status().first { $0.key == acKey }?.state == .userOverride)
    }
    @Test func aRealOffForgetsThem() {
        let h = SimulatedHelper(resume: true)
        h.limitsOn()
        h.core.setSwitch(gpuKey, on: false)
        h.core.turnOff(reason: "off"); h.state.limitsOn = false
        h.stop(); h.boot()
        h.limitsOn()
        #expect(h.limited)
    }
}

@Suite struct LeaveItAsItIs {
    /// The card was still on screen when the control was set again: Off must still know about it.
    @Test func aControlThatIsSetAgainKeepsItsRecord() {
        let ac = mode("ac", 0)
        let (core, _) = rig([ac])
        _ = core.apply(acKey, .number(1), token: core.beginSession()!)
        core.giveUp(acKey)
        let r = core.turnOff(reason: "off")
        #expect(r.clean && ac.hardware == .number(0))
    }
}

@Suite struct LevelsFromOutside {
    @Test func aHugeLevelIsLimitedAndDoesNotCrashTheHelper() {
        #expect(LimitConfig.clampLevel(.max) == 100 && LimitConfig.clampLevel(.min) == 0)
        #expect([-5, 0, 4, 5, 14, 15, 96, 100, 104].map(LimitConfig.clampLevel) == [0, 0, 0, 10, 10, 20, 100, 100, 100])
    }
}
