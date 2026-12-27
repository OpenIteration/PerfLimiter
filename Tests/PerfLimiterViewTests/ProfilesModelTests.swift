// Profiles with pretend hands: what gets applied, and that a hand change stands.
import Testing
import Foundation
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
    /// What is on disk about the person's own setting.
    var kept: ProfileReturn?
    var ready = true
    lazy var model = make()
    func relaunch() { model = make(left: kept) }
    private func make(left: ProfileReturn? = nil) -> ProfilesModel {
        var s = ProfileSettings()
        s.profiles[1].onAC = false
        return ProfilesModel(settings: s, left: left, hands: .init(
            levels: { [unowned self] in levels }, apply: { [unowned self] in levels = $0 }, context: { [unowned self] in context },
            blocked: { [unowned self] in blocked }, save: { [unowned self] in saved.append($0) }, readBack: { "read" },
            now: { [unowned self] in time },
            allowed: { [unowned self] in gpuAllowed ? $0 : Levels(on: $0.on, cpu: $0.cpu, gpu: 100, linked: $0.linked) },
            own: { [unowned self] in own.append($0) }, switching: { [unowned self] in switching },
            keep: { [unowned self] in kept = $0 }, ready: { [unowned self] in ready }))
    }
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
    /// The condition holds all the time: on battery before, during and after the pause.
    @Test(arguments: [false, true]) func theProfileComesBackAfterAPause(byButton: Bool) {
        let p = Pretend(), own = p.levels
        p.context.onAC = false
        p.model.setAutomatic(true)
        p.model.pause(minutes: 60); p.model.tick()
        #expect(p.levels == own && p.model.paused)
        if byButton { p.model.resume() } else { p.time = 3601; p.model.tick() }
        #expect(p.levels == p.onBattery && p.model.current?.id == "battery" && !p.model.paused)
    }
    @Test func aPauseThatEndsDuringAComparisonStillEnds() {
        let p = Pretend(), own = p.levels
        p.context.onAC = false
        p.model.setAutomatic(true)
        p.model.pause(minutes: 1)
        p.switching = true; p.blocked = "A comparison is running"; p.levels.cpu = 70
        p.time = 61; p.model.tick()
        p.levels = own; p.switching = false; p.blocked = nil; p.model.tick()
        #expect(p.levels == p.onBattery)
    }
    /// Quit or crashed with a profile on: the helper switched off and still has the profile's sliders.
    @Test func theOwnSlidersComeBackAtTheNextStart() {
        let p = Pretend(), own = Levels(on: true, cpu: 90, gpu: 80)
        p.levels = own
        p.model.choose(p.model.settings.profiles[1])
        #expect(p.kept == ProfileReturn(own: own, put: Levels(on: true, cpu: 50, gpu: 40)))
        p.levels = Levels(on: false, cpu: 100, gpu: 100); p.ready = false
        p.relaunch(); p.model.helperBack(); p.model.tick()
        #expect(p.kept != nil && p.levels.cpu == 100, "the helper's setting was not read yet")
        p.levels = Levels(on: false, cpu: 50, gpu: 40); p.ready = true; p.model.helperBack()
        #expect(p.levels == Levels(on: false, cpu: 90, gpu: 80) && p.kept == nil && p.model.current == nil)
    }
    @Test func slidersMovedOrLimitsOnSinceStay() {
        for now in [Levels(on: false, cpu: 70, gpu: 40), Levels(on: true, cpu: 50, gpu: 40)] {
            let p = Pretend()
            p.model.choose(p.model.settings.profiles[1])
            p.levels = now
            p.relaunch(); p.model.helperBack()
            #expect(p.levels == now && p.kept == nil)
        }
    }
    @Test func nothingIsKeptOnceNoProfileIsOn() {
        let left = Pretend(); left.model.choose(left.model.settings.profiles[0]); left.model.leave()
        let moved = Pretend(); moved.model.choose(moved.model.settings.profiles[0]); moved.levels.cpu = 20; moved.model.tick()
        let released = Pretend(); released.model.choose(released.model.settings.profiles[0]); released.model.abandon()
        #expect(left.kept == nil && moved.kept == nil && released.kept == nil)
        let name = "perflimiter.tests.profile." + UUID().uuidString, m = ProfileMemory(defaults: UserDefaults(suiteName: name)!)
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        let r = ProfileReturn(own: left.levels, put: moved.levels)
        m.keep(r); #expect(m.saved == r)
        m.keep(nil); #expect(m.saved == nil)
    }
    @Test func whatWasChosenByHandBeforeOrDuringAPauseStays() {
        let moved = Pretend()
        moved.context.onAC = false
        moved.model.setAutomatic(true)
        moved.model.pause(minutes: 60)
        moved.levels = Levels(on: true, cpu: 80, gpu: 100)
        moved.model.resume()
        #expect(moved.levels.cpu == 80 && moved.model.current == nil)
        let earlier = Pretend()
        earlier.context.onAC = false
        earlier.model.setAutomatic(true)
        earlier.levels.cpu = 80; earlier.model.tick()
        earlier.model.pause(minutes: 60); earlier.model.resume()
        #expect(earlier.levels.cpu == 80 && earlier.model.current == nil)
        let left = Pretend(), own = left.levels
        left.context.onAC = false
        left.model.setAutomatic(true)
        left.model.pause(minutes: 60)
        left.model.choose(left.model.settings.profiles[0]); left.model.leave()      // "My own setting again"
        left.model.resume()
        #expect(left.levels == own && left.model.current == nil)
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
