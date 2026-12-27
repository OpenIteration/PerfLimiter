// Scrolling over a fan slider, and the load per kind of core. No fan is touched.
import Testing
@testable import PerfLimiterCore

private let range = 1350.0...5777.0

@Suite struct ScrollToFanSpeed {
    @Test func aWheelNotchIsOneStep() {
        var s = FanScroll()
        let r1 = s.speed(from: 3000, delta: 1, precise: false, range: range)
        #expect(r1 == 3050)
        let r2 = s.speed(from: 3000, delta: -0.1, precise: false, range: range)
        #expect(r2 == 2950)
    }
    @Test func trackpadPointsAddUpToSteps() {
        var s = FanScroll()
        let r3 = s.speed(from: 3000, delta: 3, precise: true, range: range)
        #expect(r3 == nil)
        let r4 = s.speed(from: 3000, delta: 3, precise: true, range: range)
        #expect(r4 == nil)
        let r5 = s.speed(from: 3000, delta: 3, precise: true, range: range)
        #expect(r5 == 3050)
    }
    @Test func turningRoundDropsWhatWasCarried() {
        var s = FanScroll()
        _ = s.speed(from: 3000, delta: 7, precise: true, range: range)
        let r6 = s.speed(from: 3000, delta: -7, precise: true, range: range)
        #expect(r6 == nil)
        let r7 = s.speed(from: 3000, delta: -1, precise: true, range: range)
        #expect(r7 == 2950)
    }
    @Test func aHardFlickMovesFourStepsAtMost() {
        var s = FanScroll()
        let r8 = s.speed(from: 3000, delta: 500, precise: true, range: range)
        #expect(r8 == 3200)
        let r9 = s.speed(from: 3200, delta: -90, precise: false, range: range)
        #expect(r9 == 3000)
    }
    @Test func theSpeedStaysInsideWhatTheFanCanDo() {
        var s = FanScroll()
        let r10 = s.speed(from: 5750, delta: 3, precise: false, range: range)
        #expect(r10 == 5777)     // the real end of the range, as with dragging
        let r11 = s.speed(from: 5700, delta: 3, precise: false, range: range)
        #expect(r11 == 5777)
        let full = s.speed(from: 5777, delta: 1, precise: false, range: range)
        #expect(full == nil, "faster must never slow the fans")
        let down = s.speed(from: 5777, delta: -1, precise: false, range: range)
        #expect(down == 5750)
        let lowest = s.speed(from: 1337, delta: -1, precise: false, range: 1337...5777)
        #expect(lowest == nil, "slower must never speed them up")
        let r12 = s.speed(from: 1350, delta: -1, precise: false, range: range)
        #expect(r12 == nil)
        let r13 = s.speed(from: 0, delta: 1, precise: false, range: range)
        #expect(r13 == 1350)
        let r14 = s.speed(from: 3000, delta: .nan, precise: false, range: range)
        #expect(r14 == nil)
    }
}

@Suite struct ScrollPastASlider {
    @Test func aPageScrolledOverTheSliderDoesNotMoveIt() {
        var g = ScrollGate()
        let r15 = g.accepts(began: true, phased: true, at: 0)
        #expect(!r15)        // pointer not there
        g.pointer(inside: true, at: 1)                               // the page carried the slider under it
        let r16 = g.accepts(began: false, phased: true, at: 1.1)
        #expect(!r16)
        let r17 = g.accepts(began: false, phased: false, at: 1.2)
        #expect(!r17)    // wheel, pointer not rested
    }
    @Test func aGestureStartedOnItAndARestedWheelDo() {
        var g = ScrollGate()
        g.pointer(inside: true, at: 0)
        let r18 = g.accepts(began: true, phased: true, at: 0.1)
        let r19 = g.accepts(began: false, phased: true, at: 0.2)
        #expect(r18 && r19)
        let r20 = g.accepts(began: false, phased: false, at: 0.5)
        #expect(r20)
        g.pointer(inside: false, at: 1); g.pointer(inside: true, at: 2)
        let r21 = g.accepts(began: false, phased: true, at: 2.1)
        #expect(!r21)
    }
}

@Suite struct LoadPerKindOfCore {
    @Test func efficiencyCoresComeFirst() {
        let load = ClusterLoad(perCore: [1, 1, 0.5, 0.25, 0.25, 0.5], performanceCores: 4, efficiencyCores: 2)
        #expect(load?.efficiency == 1 && load?.performance == 0.375)
    }
    @Test func nothingIsGuessed() {
        #expect(ClusterLoad(perCore: [0.1, 0.2], performanceCores: 2, efficiencyCores: 2) == nil)
        #expect(ClusterLoad(perCore: [], performanceCores: 0, efficiencyCores: 0) == nil)
        #expect(ClusterLoad(perCore: [.nan], performanceCores: 1, efficiencyCores: 0) == nil)
        #expect(ClusterLoad(perCore: [0.5], performanceCores: 1, efficiencyCores: 0)?.efficiency == nil)
    }
}
