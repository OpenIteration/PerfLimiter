// Profiles with pretend hands: what gets applied, and that a hand change stands.
import Testing
import PerfLimiterCore
@testable import PerfLimiter

@MainActor private final class Pretend {
    var levels = Levels(on: false, cpu: 100, gpu: 100)
    var context = ProfileContext(onAC: true, minute: 600, weekday: 2)
    var blocked: String?
    var time = 0.0
    var gpuAllowed = true
    var switching = false
    var own: [Bool] = []
    var saved: [ProfileSettings] = []
    lazy var model: ProfilesModel = {
        var s = ProfileSettings()
        s.profiles[1].onAC = false
        return ProfilesModel(settings: s, hands: .init(
            levels: { [unowned self] in levels }, apply: { [unowned self] in levels = $0 }, context: { [unowned self] in context },
            blocked: { [unowned self] in blocked }, save: { [unowned self] in saved.append($0) }, readBack: { "read" },
            now: { [unowned self] in time },
            allowed: { [unowned self] in gpuAllowed ? $0 : Levels(on: $0.on, cpu: $0.cpu, gpu: 100, linked: $0.linked) },
            own: { [unowned self] in own.append($0) }, switching: { [unowned self] in switching }))
    }()
    var onBattery: Levels { Levels(on: true, cpu: 50, gpu: 100) }          // the GPU is left alone
}

@MainActor @Suite struct ProfileSteps {
    @Test func levelsMovedByAComparisonAreNotAChangeByHand() {
        let p = Pretend(), own = p.levels
        p.context.onAC = false
        p.model.setAutomatic(true)
        p.switching = true; p.blocked = "A comparison is running"
        p.levels = own                                            // one of its runs
        p.model.tick()
        #expect(p.model.current?.id == "battery")
        p.levels = p.onBattery                                    // and it puts the setting back
        p.switching = false; p.blocked = nil
        p.context.onAC = true; p.model.tick()
        #expect(p.levels == own && p.model.current == nil)
    }
    @Test func aGPULimitAllowedLaterIsPutOnForTheProfileInUse() {
        let p = Pretend()
        p.gpuAllowed = false
        p.context.onAC = false
        p.model.setAutomaticGPU(true)
        p.model.setAutomatic(true)
        p.gpuAllowed = true
        p.model.allowedMore()
        #expect(p.levels == Levels(on: true, cpu: 50, gpu: 40) && p.model.current?.id == "battery")
    }
    @Test func goingBackSaysThatTheseAreThePersonsOwnLevels() {
        let p = Pretend()
        p.context.onAC = false
        p.model.setAutomatic(true)
        p.context.onAC = true; p.model.tick()
        #expect(p.own == [false, true])
    }
    @Test func theListOfChangesSaysWhenLimitsGetSwitchedOn() {
        let p = Pretend(), profile = p.model.settings.profiles[0]
        #expect(p.model.changes(profile).first == "switches Limit performance on")
        p.levels.on = true
        #expect(p.model.changes(profile).contains("switches Limit performance on") == false)
    }
    @Test func automaticFollowsThePowerSourceAndGoesBack() {
        let p = Pretend(), own = p.levels
        p.context.onAC = false
        p.model.tick()
        #expect(p.levels == own)                                  // off until switched on
        p.model.setAutomatic(true)
        #expect(p.levels == p.onBattery && p.model.current?.id == "battery")
        p.model.tick()
        #expect(p.model.evidence["battery"] == "read")
        p.context.onAC = true
        p.model.tick()
        #expect(p.levels == own && p.model.current == nil && p.saved.last?.automatic == true)
    }
    @Test func theGPULimitFollowsOnlyWhenAllowed() {
        let p = Pretend()
        p.context.onAC = false
        p.model.setAutomaticGPU(true)
        p.model.setAutomatic(true)
        #expect(p.levels == Levels(on: true, cpu: 50, gpu: 40))
    }
    @Test func aGPULimitNotYetAllowedIsLeftOutAndTheProfileStaysOn() {
        let p = Pretend()
        p.gpuAllowed = false
        p.context.onAC = false
        p.model.setAutomaticGPU(true)
        p.model.setAutomatic(true)
        #expect(p.levels == p.onBattery)
        p.model.tick()                                            // not taken for a change by hand
        #expect(p.model.current?.id == "battery")
    }
    @Test func aSliderMovedByHandStays() {
        let p = Pretend()
        p.context.onAC = false
        p.model.setAutomatic(true)
        p.levels.gpu = 90
        p.model.tick(); p.model.tick()
        #expect(p.levels.gpu == 90 && p.model.current == nil)
        p.model.setAutomatic(false)
        #expect(p.levels.gpu == 90)
    }
    @Test func pauseBlockedAndReleaseEverything() {
        let p = Pretend(), own = p.levels
        p.context.onAC = false
        p.model.setAutomatic(true)
        p.model.pause(minutes: 1)
        #expect(p.levels == own && p.model.paused)
        p.model.tick()
        #expect(p.levels == own)
        p.time = 61; p.context.onAC = true; p.model.tick(); p.context.onAC = false; p.model.tick()
        #expect(p.levels == p.onBattery && !p.model.paused)
        p.model.abandon()
        p.levels = own; p.model.tick()
        #expect(p.levels == own && !p.model.settings.automatic)
        p.blocked = "no"
        p.model.choose(p.model.settings.profiles[0])
        #expect(p.levels == own && p.model.current == nil)
    }
    @Test func editingTheProfileInUseAppliesItAndDeletingItGoesBack() {
        let p = Pretend(), own = p.levels
        p.model.choose(p.model.settings.profiles[0])
        #expect(p.levels == Levels(on: true, cpu: 60, gpu: 60))
        p.model.change { $0[0].cpu = 30 }
        #expect(p.levels.cpu == 30 && p.model.current?.id == "quiet")
        p.model.change { $0.removeFirst() }
        #expect(p.levels == own && p.model.current == nil)
    }
}

@MainActor private final class AtTheScreen {
    var levels = Levels(on: false, cpu: 100, gpu: 100)
    var context = ProfileContext(onAC: true, minute: 600, weekday: 2)
    var screen = ConsoleOwner.Screen.mine
    var byItself = false
    var sent: [Bool] = []
    lazy var model: ProfilesModel = {
        var s = ProfileSettings()
        s.profiles[1].onAC = false
        return ProfilesModel(settings: s, hands: .init(
            levels: { [unowned self] in levels }, apply: { [unowned self] in levels = $0; sent.append(byItself) },
            context: { [unowned self] in context }, blocked: { nil }, save: { _ in }, readBack: { "read" }, now: { 0 },
            screen: { [unowned self] in screen }, byItself: { [unowned self] in byItself = $0 }))
    }()
}

@MainActor @Suite struct ProfilesAndWhoAsked {
    @Test func aSwitchNobodyMadeIsMarkedAndOneByHandIsNot() {
        let p = AtTheScreen()
        p.model.setAutomatic(true)
        p.context.onAC = false
        p.model.tick()                                    // the adapter was unplugged
        p.context.onAC = true
        p.model.tick()                                    // and plugged in again
        p.model.choose(p.model.settings.profiles[0])
        p.model.leave()
        #expect(p.sent == [true, true, false, false])
    }
    @Test func nothingIsChosenWhileAnotherPersonIsAtTheMac() {
        let p = AtTheScreen()
        p.model.setAutomatic(true)
        p.screen = .another
        p.context.onAC = false
        p.model.tick()
        #expect(p.sent.isEmpty && !p.levels.on && p.model.settings.automatic)        // nothing was on: it waits
        p.screen = .mine
        p.model.tick()
        #expect(p.levels.on)
    }
    @Test func limitsOnWhenAnotherPersonArrivesAreNotTurnedOnAgain() {
        let p = AtTheScreen()
        p.context.onAC = false
        p.model.setAutomatic(true)
        p.screen = .another
        p.levels.on = false                               // the helper handed everything back
        p.model.tick()
        p.context.onAC = true; p.model.tick()
        p.screen = .mine; p.model.tick()
        p.context.onAC = false; p.model.tick()
        #expect(p.sent == [true] && !p.levels.on && !p.model.settings.automatic)
    }
    @Test func theOtherPersonsOwnLimitsDoNotSwitchAutomaticProfilesOff() {
        let p = AtTheScreen()
        p.model.setAutomatic(true)
        p.screen = .another
        p.model.tick()                                    // nothing was on as they arrived
        p.levels = Levels(on: true, cpu: 60, gpu: 100)    // then theirs, read from the helper
        p.model.tick()
        #expect(p.model.settings.automatic && p.sent.isEmpty)
    }
    @Test func theLoginWindowOnlyWaits() {
        let p = AtTheScreen()
        p.context.onAC = false
        p.model.setAutomatic(true)
        p.screen = .nobody
        p.context.onAC = true
        p.model.tick()
        #expect(p.sent == [true] && p.model.settings.automatic)
    }
}
