// Fans that are taken only halfway, or changed from outside, on a simulated fan controller.
import Testing
import Foundation
@testable import PerfLimiterCore

private final class FanRig {
    let bus: FakeFanBus, driver: FanDriver, core: ControlCoordinator, group: FanGroup
    let store = MemoryJournalStore()
    let m5: Bool
    var token: SessionToken
    final class Box { var value = FanSensors(celsius: 50, pressure: .nominal) }
    let box = Box()
    init(fans: Int, m5: Bool) {
        self.m5 = m5
        let bus = FakeFanBus(fans: fans, m5: m5), driver = FanDriver(bus: bus), box = self.box
        let adapters = (0..<driver.count).map { FanAdapter(index: $0, driver: driver) }
        core = ControlCoordinator(adapters: adapters, store: store, clock: VirtualClock())
        core.start()
        token = core.beginSession()!
        group = FanGroup(coordinator: core, adapters: adapters, driver: driver, sensors: { box.value })
        self.bus = bus; self.driver = driver
    }
    func mode(_ i: Int) -> Double? { bus.number(driver.modeKey(i)) }
    func setMode(_ i: Int, _ v: Double) { bus.values[driver.modeKey(i)] = v }
    var withMacOS: Bool { (0..<driver.count).allSatisfy { mode($0) != 1 } && (bus.number("Ftst") ?? 0) == 0 }
}

@Suite struct FanThatRefusesItsSpeed {
    @Test(arguments: [1, 2], [false, true])
    func theFirstFanGoesBackToMacOS(fans: Int, m5: Bool) {
        let r = FanRig(fans: fans, m5: m5)
        r.bus.refuseTargetFor = [0]
        guard case .failed(let why, let pending) = r.group.apply(rpm: 3000, token: r.token) else { Issue.record("must fail"); return }
        #expect(pending == 0 && r.withMacOS && r.core.records.isEmpty)
        #expect(why.contains("Every fan was handed back") == (fans > 1))
        #expect(!r.core.events.contains { $0.text.contains("was changed after") })
        #expect(r.core.turnOff(reason: "test").clean)
        r.bus.refuseTargetFor = []
        let t = r.core.beginSession()!
        #expect(r.group.apply(rpm: 3000, token: t) == .applied(Array(repeating: 3000, count: fans)))
    }

    /// The controller also refuses to take the fan back: it stays on record until it does.
    @Test(arguments: [1, 2], [false, true])
    func aHandBackThatIsNotConfirmedStaysOnRecord(fans: Int, m5: Bool) {
        let r = FanRig(fans: fans, m5: m5)
        r.bus.refuseTargetFor = [0]; r.bus.stuckManual = true
        guard case .failed(let why, let pending) = r.group.apply(rpm: 3000, token: r.token) else { Issue.record("must fail"); return }
        #expect(pending == 1 && r.mode(0) == 1)
        #expect(!why.contains("handed back"))
        #expect(!r.core.turnOff(reason: "test").clean && r.core.mode == .recoveryPending)
        r.bus.stuckManual = false
        #expect(r.core.retryPending(automatic: true).clean)
        #expect(r.withMacOS && r.core.records.isEmpty)
    }

    /// The helper is replaced while that hand-back is unfinished: the new one still knows the fan.
    @Test(arguments: [false, true])
    func theRecordSurvivesARestart(m5: Bool) {
        let r = FanRig(fans: 1, m5: m5)
        r.bus.refuseTargetFor = [0]; r.bus.stuckManual = true
        _ = r.group.apply(rpm: 3000, token: r.token)
        let driver = FanDriver(bus: r.bus)
        let next = ControlCoordinator(adapters: [FanAdapter(index: 0, driver: driver)], store: r.store, clock: VirtualClock())
        #expect(!next.start().clean && next.ownedCount == 1)
        r.bus.stuckManual = false
        #expect(next.retryPending().clean && r.withMacOS)
    }

    /// A fan already held takes another speed than the new one asked for: that is PerfLimiter's own
    /// doing, not a change from outside, so it is not left forced.
    @Test(arguments: [1, 2], [false, true])
    func aHeldFanThatTakesOnlyHalfOfANewSpeedGoesBack(fans: Int, m5: Bool) {
        let r = FanRig(fans: fans, m5: m5)
        #expect(r.group.apply(rpm: 3000, token: r.token) == .applied(Array(repeating: 3000, count: fans)))
        r.bus.highestTarget = 4500
        guard case .failed(_, let pending) = r.group.apply(rpm: 5000, token: r.token) else { Issue.record("must fail"); return }
        #expect(pending == 0 && r.withMacOS && r.core.records.isEmpty)
        #expect(!r.core.events.contains { $0.text.contains("was changed after") })
    }
    /// The controller also keeps the fan forced, and the helper is replaced: the new one still knows it.
    @Test(arguments: [false, true])
    func aHeldFanWithHalfANewSpeedSurvivesARestart(m5: Bool) {
        let r = FanRig(fans: 1, m5: m5)
        _ = r.group.apply(rpm: 3000, token: r.token)
        r.bus.highestTarget = 4500; r.bus.stuckManual = true
        guard case .failed(_, let pending) = r.group.apply(rpm: 5000, token: r.token) else { Issue.record("must fail"); return }
        #expect(pending == 1 && r.mode(0) == 1)
        let next = ControlCoordinator(adapters: [FanAdapter(index: 0, driver: FanDriver(bus: r.bus))], store: r.store, clock: VirtualClock())
        #expect(!next.start().clean && next.ownedCount == 1)
        r.bus.stuckManual = false
        #expect(next.retryPending().clean && r.withMacOS)
    }
    /// The same request over a speed another tool set meanwhile: that speed is theirs.
    @Test func aSpeedAnotherToolSetIsNotTakenForOurs() {
        let r = FanRig(fans: 1, m5: true)
        _ = r.group.apply(rpm: 3000, token: r.token)
        r.bus.values["F0Tg"] = 4000
        r.bus.refuseTargetFor = [0]
        _ = r.group.apply(rpm: 5000, token: r.token)
        #expect(r.mode(0) == 1 && r.bus.number("F0Tg") == 4000 && r.core.records.isEmpty)
    }

    @Test(arguments: [false, true])
    func aSpeedAnotherToolSetOnBothFansStays(m5: Bool) {
        let r = FanRig(fans: 2, m5: m5)
        _ = r.group.apply(rpm: 3000, token: r.token)
        for i in 0..<2 { r.bus.values["F\(i)Tg"] = 4500 }
        _ = r.group.letGo(after: r.core.observe())
        #expect(r.mode(0) == 1 && r.bus.number("F0Tg") == 4500 && r.mode(1) == 1)
    }
}

@Suite struct FansChangedFromOutside {
    @Test(arguments: [false, true])
    func oneFanGivenBackTakesTheOtherWithIt(m5: Bool) {
        let r = FanRig(fans: 2, m5: m5)
        #expect(r.group.apply(rpm: 1350, token: r.token) == .applied([1350, 1350]))
        r.setMode(0, 0)
        let events = r.core.observe()
        #expect(r.group.letGo(after: events))
        #expect(r.withMacOS && !r.group.ownsAny)
        let states = r.core.status().map(\.state)
        #expect(states == [.userOverride, .managedByMacOS])            // which fan it was stays known
    }

    /// On an M5 the other tool keeps its fan. M1-M4 share one unlock, so both go back.
    @Test(arguments: [false, true])
    func anotherToolsSpeedOnOneFan(m5: Bool) {
        let r = FanRig(fans: 2, m5: m5)
        _ = r.group.apply(rpm: 1350, token: r.token)
        r.bus.values["F0Tg"] = 4000
        #expect(r.group.letGo(after: r.core.observe()))
        #expect(r.mode(1) != 1 && !r.group.ownsAny)
        if m5 { #expect(r.mode(0) == 1 && r.bus.number("F0Tg") == 4000) } else { #expect(r.withMacOS) }
    }

    @Test func nothingHappensWithoutAnOutsideChange() {
        let r = FanRig(fans: 2, m5: false)
        _ = r.group.apply(rpm: 3000, token: r.token)
        #expect(!r.group.letGo(after: r.core.observe()) && r.group.isHolding)
        #expect(!r.group.letGo(after: [CoreEvent(time: Date(), key: acKey, text: "x")]) && r.group.isHolding)
    }
}

@Suite struct FanChecksAndRequests {
    @Test(arguments: [104, nil] as [Double?])
    func repeatedRequestsDoNotDelayTheHandBack(celsius: Double?) {
        let r = FanRig(fans: 2, m5: false)
        _ = r.group.apply(rpm: 1350, token: r.token)
        r.box.value.celsius = celsius
        #expect(r.group.guardTick() == nil)
        #expect(r.group.apply(rpm: 1350, token: r.token) == .applied([1350, 1350]))
        #expect(r.group.apply(rpm: 1400, token: r.token) == .applied([1400, 1400]))
        #expect(r.group.guardTick() != nil)
        #expect(r.withMacOS)
    }
    @Test func aNewHoldStartsCounting() {
        let r = FanRig(fans: 2, m5: false)
        _ = r.group.apply(rpm: 1350, token: r.token)
        r.box.value.celsius = 97
        #expect(r.group.guardTick() == nil)
        _ = r.group.apply(rpm: nil, token: r.token)
        r.box.value.celsius = 60
        _ = r.group.apply(rpm: 1350, token: r.token)
        r.box.value.celsius = 97
        #expect(r.group.guardTick() == nil && r.group.guardTick() != nil)
    }
}
