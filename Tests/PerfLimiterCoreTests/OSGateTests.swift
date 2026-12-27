// After a macOS update, undocumented writes wait for the check; restores do not. Pretend hardware.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct AfterAMacOSUpdate {
    @Test func onlyAChangedBuildHolds() {
        #expect(!OSGate.holds(checked: nil, current: "B"))
        #expect(!OSGate.holds(checked: "A", current: "A"))
        #expect(OSGate.holds(checked: "A", current: "B"))
        #expect(OSGate.refusal(FieldKey("gpu.cap"), held: true) != nil && OSGate.refusal(FieldKey("fan.speed", scope: "1"), held: true) != nil)
        #expect(OSGate.refusal(FieldKey("power.mode", scope: "ac"), held: true) == nil)
        #expect(OSGate.refusal(FieldKey("gpu.cap"), held: false) == nil)
    }
    @Test func aHeldControlIsNotWrittenAndTheOthersAre() {
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged), bright = brightness(80)
        let (c, _) = rig([gpu, bright])
        c.holdBack = { OSGate.refusal($0, held: true) }
        let t = c.beginSession()!
        #expect(c.apply(gpuKey, .number(35), token: t) == .refused(OSGate.reason))
        #expect(gpu.writes.isEmpty && gpu.hardware == .systemManaged)
        #expect(c.apply(brightnessKey, .number(50), token: t) == .applied(.number(50)))
    }
    @Test func whatWasAppliedBeforeIsGivenBack() {
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
        let (c, _) = rig([gpu])
        let t = c.beginSession()!
        _ = c.apply(gpuKey, .number(35), token: t)
        c.holdBack = { OSGate.refusal($0, held: true) }
        #expect(c.apply(gpuKey, .number(20), token: t) == .refused(OSGate.reason))
        #expect(gpu.hardware == .systemManaged && c.ownedCount == 0)
    }
    @Test func restoresStayAllowed() {
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
        let (c, _) = rig([gpu])
        let t = c.beginSession()!
        _ = c.apply(gpuKey, .number(35), token: t)
        c.holdBack = { OSGate.refusal($0, held: true) }
        #expect(c.turnOff(reason: "test").clean && gpu.hardware == .systemManaged)
    }
}
