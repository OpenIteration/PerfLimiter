// Ceilings per power source and the timed preview, against a pretend brightness.
import Testing
import Foundation
@testable import PerfLimiterCore

private func rigged() -> (FakeAdapter, ControlCoordinator, SessionToken) {
    let screen = FakeAdapter("display.brightness", scope: "builtin", hardware: .number(90))
    let (core, _) = rig([screen])
    return (screen, core, core.beginSession()!)
}

@Suite struct CeilingsAndPreview {
    @Test func eachPowerSourceHasItsOwnCeilingAndStepsStayInRange() {
        let c = BrightnessCeilings(adapter: 80, battery: 40)
        #expect(c.value(onAC: true) == 80 && c.value(onAC: false) == 40)
        #expect(BrightnessCeilings.stepped(12, by: -5) == 10 && BrightnessCeilings.stepped(98, by: 5) == 100 && BrightnessCeilings.stepped(55, by: 5) == 60)
    }
    @Test func noAnswerPutsTheBrightnessBack() {
        let (screen, core, t) = rigged()
        var p = CeilingPreview()
        let why = p.start(40, on: core, key: screen.descriptor.key, token: t, now: 100)
        #expect(why == nil && screen.hardware == .number(40))
        let early = p.expire(on: core, key: screen.descriptor.key, now: 109)
        #expect(!early && screen.hardware == .number(40))
        let late = p.expire(on: core, key: screen.descriptor.key, now: 110)
        #expect(late && screen.hardware == .number(90) && p.value == nil)
    }
    @Test func revertPutsItBackAndKeepHandsOverTheValue() {
        let (screen, core, t) = rigged()
        var p = CeilingPreview()
        _ = p.start(30, on: core, key: screen.descriptor.key, token: t, now: 0)
        p.revert(on: core, key: screen.descriptor.key)
        #expect(screen.hardware == .number(90))
        _ = p.start(50, on: core, key: screen.descriptor.key, token: t, now: 0)
        let kept = p.keep()
        #expect(kept == 50 && screen.hardware == .number(50))
        let after = p.expire(on: core, key: screen.descriptor.key, now: 1000)     // answered: nothing expires
        #expect(!after && screen.hardware == .number(50))
    }
    @Test func aPreviewStartsFromTheOwnBrightnessNotFromAnEarlierCeiling() {
        let (screen, core, t) = rigged()
        _ = core.apply(screen.descriptor.key, .number(40), token: t)
        var p = CeilingPreview()
        _ = p.start(70, on: core, key: screen.descriptor.key, token: t, now: 0)
        #expect(screen.hardware == .number(70))
        p.revert(on: core, key: screen.descriptor.key)
        #expect(screen.hardware == .number(90))
    }
}
