// Whose app keeps the limits, when the fans stay with macOS, and who resumed limits belong to.
import Testing
import Foundation
@testable import PerfLimiterCore
import PerfLimiterShared

@Suite struct TwoPeoplesApps {
    @Test func theLimitsEndWithTheOwnersLastAppWhoeverElseIsStillOpen() {
        var a = AppSessions()
        a.connected(501); a.connected(501); a.connected(502)
        let r1 = a.disconnected(501, owner: 501)                 // the owner has another
        #expect(r1 == false)
        let r2 = a.disconnected(501, owner: 501)                  // 502's app is still open
        #expect(r2 == true)
        let r3 = a.disconnected(502, owner: 501)                  // nobody's is
        #expect(r3 == true)
    }
    @Test func anotherPersonsAppLeavingChangesNothing() {
        var a = AppSessions()
        a.connected(501); a.connected(502)
        let r4 = a.disconnected(502, owner: 501)
        #expect(r4 == false)
        a.connected(502)
        let r5 = a.disconnected(501, owner: nil)                 // no known owner: the last app decides
        #expect(r5 == false)
        let r6 = a.disconnected(502, owner: nil)
        #expect(r6 == true)
    }
    @Test func onlyTheOwnersAppExtendsTheAuthorization() {
        #expect(AppSessions.mayExtend(501, owner: 501) && AppSessions.mayExtend(501, owner: nil) && AppSessions.mayExtend(0, owner: 501))
        #expect(!AppSessions.mayExtend(502, owner: 501))
    }
}

@Suite struct ResumedLimitsStayWithTheirOwner {
    @Test func theSavedOwnerKeepsThem() {
        var s = LifecycleState(limitsOn: true)
        #expect(HelperLifecycle.resumeOwner(&s, saved: 501) == 501)
        #expect(s.limitsOn)
        var owner = ConsoleOwner(uid: 501)
        let r7 = owner.changed(console: 502)
        #expect(r7 == true)
    }
    @Test func withoutOneNothingIsResumed() {
        var s = LifecycleState(limitsOn: true)
        s.restart.quitAt = Date()
        #expect(HelperLifecycle.resumeOwner(&s, saved: nil) == nil)
        #expect(!s.limitsOn && s.restart.quitAt == nil)
    }
}

@Suite struct FansAfterAHandBack {
    private func request(seen: Int?) -> LimitConfig {
        var c = LimitConfig()
        c.enabled = true; c.cpuLevel = 40; c.fanRPM = 3000; c.fanHandBacks = seen
        return c
    }
    @Test func aSpeedAskedForBeforeTheHandBackIsLeftOut() {
        var c = request(seen: 7)
        let r8 = c.dropStaleFans(handBacks: 8)
        #expect(r8)
        #expect(!c.wantsFixedFans && c.enabled && c.cpuLevel == 40)
    }
    @Test(arguments: [8, nil] as [Int?]) func oneAskedForSinceThenIsKept(seen: Int?) {
        var c = request(seen: seen)
        let r9 = c.dropStaleFans(handBacks: 8)
        #expect(!r9 && c.fanRPM == 3000)
    }
    @Test func theNumberSurvivesTheTripToTheApp() {
        #expect(LimitConfig.from(request(seen: 9).json())?.fanHandBacks == 9)
    }
}

@Suite struct OnlyMomentaryLevelsAreLeftBehindByARestart {
    @Test func thePersonsOwnLevelsPutBackByAProfileStillCount() {
        var c = LimitConfig()
        #expect(!c.temporaryLevels)
        c.automatic = true
        #expect(c.temporaryLevels)
        c.ownLevels = true
        #expect(!c.temporaryLevels)
    }
}

@Suite struct FansLeftByAHelperThatDied {
    @Test func anUnlockLeftOpenIsClosed() {
        let bus = FakeFanBus()
        _ = bus.write("Ftst", 1)                                      // asked for; no fan forced yet
        let store = MemoryJournalStore()
        let (core, _) = rig([FakeAdapter("fan.speed", scope: "0", hardware: .number(0))], store: store)
        _ = core.apply(FieldKey("fan.speed", scope: "0"), .number(3000), token: core.beginSession()!)
        HelperLifecycle.handBackInterruptedFans(store) { FanDriver(bus: bus).requestAutomaticAll() }
        for _ in 0..<60 { bus.pause(0.1) }
        #expect(bus.number("Ftst") == 0 && bus.number("F0Md") == 3)
    }
    @Test func withoutAFanRecordTheFansAreLeftAlone() {
        let store = MemoryJournalStore()
        let (core, _) = rig([brightness(80)], store: store)
        _ = core.apply(FieldKey("display.brightness", scope: "builtin"), .number(50), token: core.beginSession()!)
        var asked = false
        HelperLifecycle.handBackInterruptedFans(store) { asked = true }
        #expect(!asked)
    }
}

@Suite struct ReleasesNobodyAskedFor {
    @Test func whatThePersonSwitchedOffStaysOff() {
        let gpu = FakeAdapter("gpu.cap", hardware: .number(90))
        let (core, _) = rig([gpu])
        _ = core.beginSession()
        core.setSwitch(gpu.descriptor.key, on: false)
        _ = core.turnOff(reason: "a profile ended", keepingChoices: true)
        _ = core.apply(gpu.descriptor.key, .number(40), token: core.beginSession()!)
        #expect(gpu.hardware == .number(90))
    }
    /// A low profile, a change by hand, a higher profile that does not need the control, the low one again.
    @Test func whatThePersonTookBackStaysTheirsWhenAProfileComesAgain() {
        for byItself in [true, false] {
            let mode = FakeAdapter("power.mode", scope: "ac", hardware: .number(0)), key = mode.descriptor.key
            let (core, _) = rig([mode]), t = core.beginSession()!
            _ = core.apply(key, .number(1), token: t)
            mode.hardware = .number(0)
            #expect(core.observe().count == 1)
            core.releaseField(key, keepingChoice: byItself)
            _ = core.apply(key, .number(1), token: t)
            #expect(mode.hardware == .number(byItself ? 0 : 1))
            core.resume(key)                                            // a request by hand
            _ = core.apply(key, .number(1), token: t)
            #expect(mode.hardware == .number(1))
        }
    }
}

@Suite struct ControlsGivenBackToOptimize {
    private func field(_ name: String) -> FieldStatus {
        FieldStatus(key: FieldKey(name), title: name, unit: "", capability: .direct, method: "", original: nil, requested: nil,
                    applied: nil, state: .userOverride, note: "", lastCheck: nil)
    }
    @Test func anAnswerFromBeforeTheResumeDoesNotTakeItBackAgain() {
        let fields = [field("gpu.cap"), field("display.brightness"), field("fan.speed")]
        #expect(Policy.newlyTakenBack(fields, allowed: [.gpuCap, .brightness], dropped: [], resumed: []) == [.gpuCap, .brightness])
        #expect(Policy.newlyTakenBack(fields, allowed: [.gpuCap, .brightness], dropped: [.brightness], resumed: [.gpuCap]) == [])
    }
}
