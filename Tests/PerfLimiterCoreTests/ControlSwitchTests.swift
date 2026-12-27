// One control's own switch and Reset, against pretend devices.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct OneControlAtATime {
    @Test func offGivesTheOriginalBackAndStaysAwayFromNewRequests() {
        let gpu = FakeAdapter("gpu.cap", hardware: .number(90)), other = FakeAdapter("gpu.memory", hardware: .number(100))
        let (core, _) = rig([gpu, other])
        let t = core.beginSession()!
        _ = core.apply(gpu.descriptor.key, .number(40), token: t)
        _ = core.apply(other.descriptor.key, .number(50), token: t)
        core.setSwitch(gpu.descriptor.key, on: false)
        #expect(gpu.hardware == .number(90) && other.hardware == .number(50))        // only that one
        core.resume(gpu.descriptor.key)                                              // what a new request does
        let again = core.apply(gpu.descriptor.key, .number(40), token: t)
        #expect(again == .skipped(ControlCoordinator.switchedOffNote) && gpu.hardware == .number(90))
        let row = core.status().first { $0.key == gpu.descriptor.key }
        #expect(row?.switchedOff == true && row?.note == ControlCoordinator.switchedOffNote)
    }
    @Test func onAgainAndTurningEverythingOffBothClearIt() {
        let gpu = FakeAdapter("gpu.cap", hardware: .number(90))
        let (core, _) = rig([gpu])
        var t = core.beginSession()!
        core.setSwitch(gpu.descriptor.key, on: false)
        core.setSwitch(gpu.descriptor.key, on: true)
        _ = core.apply(gpu.descriptor.key, .number(40), token: t)
        #expect(gpu.hardware == .number(40))
        core.setSwitch(gpu.descriptor.key, on: false)
        _ = core.turnOff(reason: "test")
        t = core.beginSession()!
        _ = core.apply(gpu.descriptor.key, .number(30), token: t)
        #expect(gpu.hardware == .number(30))
    }
    @Test func resetPutsTheOriginalBackButTheNextRequestSetsItAgain() {
        let gpu = FakeAdapter("gpu.cap", hardware: .number(90))
        let (core, _) = rig([gpu])
        let t = core.beginSession()!
        _ = core.apply(gpu.descriptor.key, .number(40), token: t)
        core.releaseField(gpu.descriptor.key)
        #expect(gpu.hardware == .number(90))
        _ = core.apply(gpu.descriptor.key, .number(40), token: t)
        #expect(gpu.hardware == .number(40))
    }
}
