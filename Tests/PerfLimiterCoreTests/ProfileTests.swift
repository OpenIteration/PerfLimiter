// Profiles with a made-up clock, power source and app in front.
import Testing
import Foundation
@testable import PerfLimiterCore

private let own = Levels(on: false, cpu: 100, gpu: 100)
private func context(onAC: Bool = true, minute: Int = 600, weekday: Int = 2, app: String? = nil) -> ProfileContext {
    .init(onAC: onAC, minute: minute, weekday: weekday, frontApp: app)
}
private let battery = Profile(id: "b", name: "B", cpu: 50, gpu: 40, onAC: false)
private let night = Profile(id: "n", name: "N", cpu: 60, gpu: 60, window: TimeWindow(start: 22 * 60, end: 7 * 60, days: [6]))
private let game = Profile(id: "g", name: "G", cpu: 100, gpu: 100, frontApp: "a.game")

@Suite struct ProfileChoosing {
    @Test func aWindowOverMidnightBelongsToTheDayItStarts() {
        let w = night.window!
        #expect(w.contains(minute: 23 * 60, weekday: 6) && w.contains(minute: 6 * 60, weekday: 7))
        #expect(!w.contains(minute: 6 * 60, weekday: 6) && !w.contains(minute: 7 * 60, weekday: 7) && !w.contains(minute: 23 * 60, weekday: 7))
        #expect(TimeWindow(start: 60, end: 120).contains(minute: 60, weekday: 3))
        #expect(TimeWindow(start: 60, end: 60).contains(minute: 60, weekday: 3))            // a whole day
        #expect(w.words == "22:00 to 07:00, Fri")
    }
    @Test func appThenTimeThenPowerAndConflictsAreNamed() {
        let all = [battery, night, game]
        #expect(ProfileRules.match(all, in: context()) == nil)
        #expect(ProfileRules.match(all, in: context(onAC: false))?.profile.id == "b")
        let atNight = context(onAC: false, minute: 23 * 60, weekday: 6)
        #expect(ProfileRules.match(all, in: atNight) == .init(profile: night, conflicts: ["B"]))
        var playing = atNight; playing.frontApp = "a.game"
        #expect(ProfileRules.match(all, in: playing) == .init(profile: game, conflicts: ["B", "N"]))
        #expect(ProfileRules.match(Profile.builtIn, in: playing) == nil)       // built-ins are chosen by hand until given a condition
    }
    @Test func onlyDifferencesAreListed() {
        #expect(battery.changes(from: own) == ["CPU 100 % → 50 %", "GPU 100 % → 40 %"])
        #expect(game.changes(from: own).isEmpty)
        #expect(Profile.builtIn[1].changes(from: Levels(on: true, cpu: 50, gpu: 90, linked: true)) == ["GPU 50 % → 40 %"])
        let smooth = Profile(id: "s", name: "S", cpu: 100, gpu: 20, keepDisplaySmooth: true)
        #expect(smooth.changes(from: own) == ["GPU 100 % → 60 % (held up to keep the display smooth)"] && smooth.levels.gpu == 60)
        #expect(night.when() == "Chosen 22:00 to 07:00, Fri" && game.when(appName: { _ in "Game" }) == "Chosen while Game is in front")
    }
    @Test func theOwnSettingIsKeptAcrossSwitches() {
        var s = ProfileSession()
        let mine = Levels(on: true, cpu: 90, gpu: 70)
        #expect(s.follow(.init(profile: battery, conflicts: []), now: mine, gpu: true) == battery.levels)
        #expect(s.follow(.init(profile: battery, conflicts: []), now: battery.levels, gpu: true) == nil)
        #expect(s.follow(.init(profile: night, conflicts: []), now: battery.levels, gpu: true) == night.levels)
        #expect(s.follow(nil, now: night.levels, gpu: true) == mine && s.current == nil && s.baseline == nil)
        #expect(s.follow(nil, now: mine, gpu: true) == nil)
    }
    @Test func aHandChangeStandsUntilSomethingElseMatches() {
        var s = ProfileSession()
        let b = ProfileRules.Match(profile: battery, conflicts: []), n = ProfileRules.Match(profile: night, conflicts: [])
        _ = s.follow(b, now: own, gpu: true)
        s.handTookOver(matching: b)
        #expect(s.follow(b, now: own, gpu: true) == nil && s.current == nil)
        #expect(s.follow(n, now: own, gpu: true) == night.levels)
        s.handTookOver(matching: n)
        #expect(s.follow(n, now: own, gpu: true) == nil)
        #expect(s.follow(nil, now: own, gpu: true) == nil)
        #expect(s.follow(n, now: own, gpu: true) == night.levels)
    }
    @Test func aChoiceByHandHoldsWhileTheMatchStaysTheSame() {
        var s = ProfileSession()
        let b = ProfileRules.Match(profile: battery, conflicts: [])
        #expect(s.choose(game, now: own, matching: nil) == game.levels)
        #expect(s.follow(nil, now: game.levels, gpu: true) == nil && s.current == "g")
        #expect(s.follow(b, now: game.levels, gpu: true) == battery.levels)          // something new matches
        #expect(s.choose(game, now: battery.levels, matching: b) == game.levels)
        #expect(s.follow(b, now: game.levels, gpu: true) == nil)
        #expect(s.leave(matching: b) == own)                               // the setting from before any profile
        #expect(s.follow(b, now: own, gpu: true) == nil)
    }
    @Test func theExperimentalGPULimitIsNotSetByItselfUnlessAllowed() {
        var s = ProfileSession()
        let mine = Levels(on: true, cpu: 90, gpu: 70), b = ProfileRules.Match(profile: battery, conflicts: [])
        #expect(s.follow(b, now: mine) == Levels(on: true, cpu: 50, gpu: 70))
        #expect(s.levels(for: night) == Levels(on: true, cpu: 60, gpu: 70))
        #expect(s.follow(nil, now: s.levels(for: battery)) == mine)
        #expect(s.follow(b, now: Levels(on: false, cpu: 30, gpu: 30)) == Levels(on: true, cpu: 50, gpu: 100))
        _ = s.leave()
        #expect(s.choose(battery, now: mine, matching: nil) == battery.levels)        // by hand: all of it
    }
    @Test func savedProfilesComeBackWithAutomaticOff() throws {
        let store = ProfileStore(path: FileManager.default.temporaryDirectory.appendingPathComponent("pl-test-profiles-\(UUID().uuidString).json").path)
        defer { try? FileManager.default.removeItem(at: store.url) }
        #expect(store.load().settings == ProfileSettings())
        var s = ProfileSettings(); s.automatic = true; s.profiles.append(night)
        try store.save(s)
        #expect(!store.load().settings.automatic && store.load().settings.profiles.last == night)
        try Data("nonsense".utf8).write(to: store.url)
        #expect(store.load().problem != nil && store.load().settings == ProfileSettings())
    }
}
