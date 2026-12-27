// How far a request has come, and what each way to stop is said to give back. All readings are made up.
import Testing
import Foundation
@testable import PerfLimiterCore
@testable import PerfLimiterShared

private let noon = Date(timeIntervalSince1970: 1_800_000_000)
private func field(_ name: String, _ state: FieldState = .applied, scope: String = "system", title: String = "A setting", was: ControlValue? = .systemManaged,
                   is value: ControlValue? = .number(30_000), note: String = "", seen: Date? = noon) -> FieldStatus {
    FieldStatus(key: FieldKey(name, scope: scope), title: title, unit: "", capability: .direct, method: "test", original: was, requested: value, applied: value,
                state: state, note: note, lastCheck: seen)
}
private func status(_ fields: [FieldStatus]? = [], _ change: (inout HelperStatus) -> Void = { _ in }) -> HelperStatus {
    var s = HelperStatus()
    s.fields = fields; s.fansAlone = true
    change(&s)
    return s
}
private func facts(_ s: HelperStatus?, answering: Bool = true, asking: Bool = false) -> RecoveryFacts {
    var f = RecoveryFacts(status: s, config: s?.config ?? LimitConfig(), installed: true, answering: answering, asking: asking)
    f.now = noon
    return f
}
private func limited(_ c: inout LimitConfig, cpu: Int = 100, gpu: Int = 50) { c.enabled = true; c.linked = false; c.cpuLevel = cpu; c.gpuLevel = gpu; c.gpuReferenceWatts = 60 }

@Suite struct Stages {
    @Test func aReadingCountsAsThePresentOnlyWhileItIsFresh() {
        func stage(_ age: TimeInterval?) -> ControlStage? { .of(field("gpu.cap", seen: age.map { noon.addingTimeInterval(-$0) }), now: noon, answering: true) }
        #expect(stage(3) == .verified && stage(30) == .verified && stage(31) == .applied && stage(nil) == .applied)
    }
    @Test func aSilentHelperMakesItUnknownButNotWhatThePersonChanged() {
        #expect(ControlStage.of(field("gpu.cap"), now: noon, answering: false) == .unknown)
        #expect(ControlStage.of(field("gpu.cap", .restorePending), now: noon, answering: false) == .unknown)
        #expect(ControlStage.of(field("gpu.cap", .userOverride), now: noon, answering: false) == .changedOutside)
        #expect(ControlStage.of(field("gpu.cap", .managedByMacOS), now: noon, answering: false) == nil)
    }
    @Test func everyStageHasItsOwnWord() {
        #expect(Set(ControlStage.allCases.map(\.word)).count == ControlStage.allCases.count)
    }
    @Test func whatIsAskedForAndNotSeenIsNotCalledSet() {
        let s = status([field("gpu.cap", .managedByMacOS)]) { limited(&$0.config); $0.applied = true }
        let r = Recovery.plan(facts(s))
        #expect(r.items.map(\.stage) == [.requested] && r.items[0].detail.contains("30.0 W") && r.items[0].detail.contains("does not count as set"))
        #expect(r.headline == "PerfLimiter holds nothing")
        var busy = facts(s); busy.applying = true
        #expect(Recovery.plan(busy).items[0].detail.contains("It is being set now."))
    }
    /// Low Power Mode was on before: nothing had to be written, so nothing is missing.
    @Test func aModeThatWasThereAlreadyIsNotMissing() {
        let s = status { limited(&$0.config, cpu: 40, gpu: 100); $0.applied = true; $0.lowPowerMode = true }
        #expect(!Recovery.plan(facts(s)).items.contains { $0.stage == .requested })
        let off = status { limited(&$0.config, cpu: 40, gpu: 100); $0.applied = true }
        #expect(Recovery.plan(facts(off)).items.filter { $0.stage == .requested }.map(\.title) == ["Low Power Mode"])
    }
    @Test func whatEndedByItselfSaysWhy() {
        for why in EndReason.allCases {
            let r = Recovery.plan(facts(status { $0.endedBecause = why.rawValue; $0.endedAt = noon }))
            #expect(r.items.map(\.stage) == [.expired] && r.items[0].detail.contains(why.words) && r.headline == "PerfLimiter holds nothing")
        }
        let on = status { limited(&$0.config); $0.endedBecause = "expired" }
        #expect(!Recovery.plan(facts(on)).items.contains { $0.stage == .expired })
    }
    @Test func theEndIsNotCalledACompleteGiveBack() {
        for why in EndReason.allCases { #expect(!why.words.contains("everything")) }
        func ended(_ fields: [FieldStatus], _ change: (inout HelperStatus) -> Void = { _ in }) -> RecoveryItem? {
            Recovery.plan(facts(status(fields) { $0.endedBecause = "expired"; change(&$0) })).items.first { $0.stage == .expired }
        }
        #expect(ended([])?.undo.hasPrefix("Nothing to undo") == true)
        #expect(ended([field("gpu.cap", .restorePending)])?.undo == "What is still waiting or held is listed above.")
        #expect(ended([]) { $0.appBudgetCount = 1 }?.undo == "What is still waiting or held is listed above.")
        #expect(ended([]) { $0.recordUnreadable = true }?.undo.contains("not known") == true)
    }
    /// The event stays in the helper's status long after limits were switched on and off again by hand.
    @Test func aHelperThatKeepsReasonsIsNotJudgedByAnOldEvent() {
        let s = status { $0.lastEvent = "No PerfLimiter client checked in — limits removed and settings restored."; $0.endedBecause = HelperStatus.nothingEnded }
        #expect(s.endReason == nil && Recovery.plan(facts(s)).items.isEmpty)
    }
    /// What no journal shows is as fresh as the helper's last word.
    @Test func budgetsAreOnlyCheckedWhileTheHelperWasHeardLately() {
        var f = facts(status { limited(&$0.config, cpu: 40, gpu: 100); $0.config.lowPowerModeAtOrBelow = nil; $0.applied = true; $0.appBudgetCount = 2 })
        for (at, stage) in [(nil, ControlStage.applied), (noon.addingTimeInterval(-7200), .applied), (noon.addingTimeInterval(-3), .verified)] {
            f.statusAt = at
            #expect(Recovery.plan(f).items.map(\.stage) == [stage, stage])
        }
    }
    @Test func sustainedPerformanceComesAsFarAsTheEnergyMode() {
        func stage(_ fields: [FieldStatus], high: Bool, low: Bool = false, supported: Bool = true) -> ControlStage? {
            var f = facts(status(fields) { $0.config.overclock = true; $0.highPowerSupported = supported; $0.highPowerMode = high; $0.lowPowerMode = low })
            f.statusAt = noon
            return Recovery.plan(f).items.first { $0.id == "sustained" }?.stage
        }
        let mode = field("power.mode", scope: "ac", is: .number(2)), old = field("power.mode", scope: "ac", is: .number(2), seen: noon.addingTimeInterval(-7200))
        #expect(stage([], high: false) == .requested && stage([mode], high: true) == .verified && stage([old], high: true) == .applied)
        #expect(stage([], high: true) == .verified)                                 // it was on before: nothing had to be written
        #expect(stage([], high: false, low: true, supported: false) == .requested && stage([], high: false, supported: false) == .verified)
    }
    @Test func anOlderHelperSaysItOnlyInWordsAndANewerReasonBreaksNothing() throws {
        #expect(status { $0.lastEvent = "No PerfLimiter client checked in — limits removed and settings restored." }.endReason == .expired)
        #expect(status { $0.lastEvent = "Limits off (plctl) — macOS manages performance." }.endReason == nil)
        let data = try JSONEncoder().encode(status { $0.endedBecause = "aReasonFromTheFuture"; $0.lastEvent = "No PerfLimiter client checked in" })
        #expect(try JSONDecoder().decode(HelperStatus.self, from: data).endReason == nil)
    }
    @Test func beforeTheFirstAnswerNothingIsClaimed() {
        let r = Recovery.plan(facts(nil, answering: false, asking: true))
        #expect(r.headline == "Asking the helper…" && r.items.isEmpty)
        #expect(StopPreview.of(.everything, facts(nil, answering: false, asking: true)).text.contains("Goes back:\n  Not known now."))
        #expect(Recovery.plan(facts(nil, answering: false)).headline == "What is changed now is not fully known")
        #expect(StopPreview.switchLine(facts(nil, answering: false, asking: true)) == "Asking the helper…")
    }
    /// A helper from before 2.0 lists no fields. That is not the same as holding nothing.
    @Test func aHelperThatListsNothingIsNeverAnAllClear() {
        let s = status(nil) { limited(&$0.config, cpu: 40); $0.applied = true; $0.gpuCapW = 30; $0.lowPowerMode = true }
        let r = Recovery.plan(facts(s))
        #expect(r.headline == "What is changed now is not fully known" && r.notes.contains { $0.contains("too old") })
        #expect(r.items.contains { $0.title == "GPU power cap" && $0.stage == .applied })
        #expect(StopPreview.of(.commandLine, facts(s)).givesBack.contains { $0.title == "GPU power cap" })
    }
    @Test func theManagerLineIsNoAllClearWithoutAnAnswer() {
        func line(_ asking: Bool) -> String { ManagerLine.text(status: nil, reachable: false, overclockOn: false, helperInstalled: true, asking: asking) }
        #expect(line(true).hasPrefix("Asking the helper") && line(false).contains("not answering"))
        #expect(ManagerLine.text(status: nil, reachable: false, overclockOn: false) == "Managed by macOS")
        #expect(ManagerLine.text(status: status(), reachable: true, overclockOn: false, userPending: ["Display brightness"]) == "Restore pending — Display brightness")
        #expect(ManagerLine.text(status: nil, reachable: false, overclockOn: false, userPending: ["Display brightness"]) == "Restore pending — Display brightness")
    }
}

@Suite struct WhatStandsAboveEverything {
    @Test func onlyWhatIsNotBack() {
        #expect(PendingNotice.of(facts(status([field("gpu.cap")]))) == nil)
        let n = PendingNotice.of(facts(status([field("gpu.cap"), field("fan.speed", .restorePending, scope: "0", title: "Fan 1", note: "The fan did not go back.")])))
        #expect(n?.title == "Not given back yet: Fan 1" && n?.items.map(\.reason) == ["The fan did not go back."] && n?.canRetry == true)
        #expect(n?.items[0].byHand.hasPrefix("By hand:") == true)
    }
    @Test func aSilentHelperCannotBeAskedToRetryButTheAppCan() {
        var f = facts(status([field("gpu.cap", .restorePending)]), answering: false)
        #expect(PendingNotice.of(f)?.canRetry == false && PendingNotice.of(f)?.note?.contains("not answering") == true)
        f.userFields = [field("display.brightness", .restorePending, scope: "builtin", title: "Display brightness")]
        #expect(PendingNotice.of(f)?.canRetry == true && PendingNotice.of(f)?.title == "2 settings are not given back yet")
    }
    @Test func anUnreadableRecordIsShownWithoutARetry() {
        let n = PendingNotice.of(facts(status { $0.recordUnreadable = true }))
        #expect(n?.items.isEmpty == true && n?.canRetry == false && n?.note?.contains("cannot be read") == true)
    }
    @Test func aRemovedHelperLeavesNoCard() {
        var f = facts(status([field("gpu.cap", .restorePending)]))
        f.helperInstalled = false
        #expect(PendingNotice.of(f) == nil)
    }
}

@Suite struct StopPreviews {
    private func ids(_ rows: [StopPreview.Row]) -> [String] { rows.map(\.id) }
    private func everythingOn() -> RecoveryFacts {
        var f = facts(status([field("gpu.cap"), field("power.mode", scope: "ac", was: .number(0), is: .number(1)), field("fan.speed", scope: "0", is: .number(3000)),
                              field("fan.speed", scope: "1", is: .number(3000)), field("gpu.memory", was: .number(0), is: .number(40_960))]) {
            limited(&$0.config, cpu: 40); $0.config.fanRPM = 3000; $0.config.gpuMemoryMB = 40_960; $0.applied = true; $0.appBudgetCount = 2
        })
        f.userFields = [field("display.brightness", scope: "builtin", was: .number(80), is: .number(55))]
        f.extraBrightness = true; f.keepAwake = true
        return f
    }

    @Test func theSwitchGivesBackTheLimitsAndNamesAllThatStays() {
        let p = StopPreview.of(.limits, everythingOn())
        #expect(ids(p.givesBack) == ["gpu.cap", "power.mode", "cpu.budget", "display.brightness"])
        #expect(p.stillHeld == ["custom fans", "custom GPU memory", "2 app budgets", "Extra brightness", "Keep awake"])
        #expect(p.givesBack[0].detail == "30.0 W → managed by macOS." && p.givesBack[1].detail == "On the adapter: Low Power → Automatic." && p.givesBack[3].detail == "55 % → 80 %.")
        #expect(p.stays[0].detail == "2 fans are held at 3000 rpm. Fans → Auto gives them back." && p.stays[1].detail == "Stays at 40 GB.")
    }
    /// The note in History and the preview are one list.
    @Test func theNoteInHistorySaysTheSame() {
        #expect(OffWords.note(stays: StopPreview.of(.limits, everythingOn()).stillHeld)
                == OffWords.note(fans: true, gpuMemory: true, appBudgets: 2, extraBrightness: true, keepAwake: true))
    }
    @Test func restoreEverythingLeavesOnlyWhatNobodyCanPromise() {
        var f = everythingOn()
        #expect(StopPreview.of(.everything, f).stays.isEmpty && StopPreview.of(.everything, f).givesBack.count == 9)
        f.helperFields[0].state = .restorePending
        f.helperFields[1].state = .userOverride
        for a in StopAction.allCases {
            let p = StopPreview.of(a, f)
            #expect(ids(p.stays).contains("pending.gpu.cap") && ids(p.stays).contains("yours.power.mode[ac]"))
            #expect(!ids(p.givesBack).contains("gpu.cap") && !p.stillHeld.contains { $0.contains("changed outside") })
        }
    }
    @Test func theCommandReachesNothingTheAppHoldsItself() {
        let p = StopPreview.of(.commandLine, everythingOn())
        #expect(ids(p.stays) == ["brightness.extra", "keep.awake"] && ids(p.givesBack).contains("fans") && ids(p.givesBack).contains("apps"))
        #expect(p.text.hasPrefix("Preview of plctl off. Nothing was changed.\nGoes back:\n") && p.text.contains("does not see or end them"))
    }
    /// The adapter was pulled out or put in: each power source has its own value to go back to.
    @Test func bothPowerSourcesGoBackToTheirOwnMode() {
        let s = status([field("power.mode", scope: "ac", was: .number(2), is: .number(1)), field("power.mode", scope: "battery", was: .number(0), is: .number(1))]) { limited(&$0.config, cpu: 40, gpu: 100); $0.applied = true }
        #expect(StopPreview.of(.limits, facts(s)).givesBack[0].detail == "On the adapter: Low Power → High Power. · On battery: Low Power → Automatic.")
    }
    /// A helper from before fansAlone holds fans only together with the limits.
    @Test func withAnOlderHelperTheFansGoBackWithTheLimits() {
        var f = everythingOn(); f.fansAlone = false
        #expect(ids(StopPreview.of(.limits, f).givesBack).contains("fans") && !ids(StopPreview.of(.limits, f).stays).contains("fans"))
    }
    @Test func sustainedPerformanceIsNotEndedByTheSwitch() {
        var f = facts(status([field("power.mode", scope: "ac", was: .number(0), is: .number(2)), field("fan.speed", scope: "0", is: .number(6000))]) {
            $0.config.overclock = true; $0.config.fanRPM = 6000
        })
        let p = StopPreview.of(.limits, f)
        #expect(p.nothingToDo && ids(p.stays) == ["sustained", "fans"] && p.notes.contains("Limit performance is off already."))
        #expect(p.stays[1].detail.hasPrefix("The fan is held at 6000 rpm."))            // one fan
        #expect(StopPreview.switchLine(f) == "Limits are off. Still on: Sustained performance, custom fans")
        #expect(StopPreview.of(.everything, f).stays.isEmpty)
        f = facts(status())
        #expect(StopPreview.switchLine(f) == "Off — macOS manages CPU, GPU and power")
    }
    @Test func aProfileGoesBackToThePersonsOwnLevels() {
        var f = everythingOn()
        let own = Levels(on: true, cpu: 80, gpu: 100)
        f.goal = GoalInForce(kind: "Profile", name: "Quiet", returnsTo: own, hold: LimitConfig().hold(at: own))
        var p = StopPreview.of(.goal, f)
        #expect(p.title == "Stop Profile “Quiet”" && ids(p.givesBack) == ["goal", "gpu.cap", "power.mode"] && ids(p.stays).prefix(3) == ["own", "cpu.budget", "display.brightness"] && p.stays[0].detail == "CPU limit 80 %, as before.")
        f.goal?.hold = LevelsHold(gpuWatts: 45, lowPower: true, pausesApps: true)
        p = StopPreview.of(.goal, f)
        #expect(ids(p.givesBack) == ["goal"] && p.stays.first { $0.id == "gpu.cap" }?.detail == "30.0 W → 45.0 W, your own level.")
        // What another app changed meanwhile is set again, because stopping asks for the own levels anew.
        f.helperFields[0].state = .userOverride
        p = StopPreview.of(.goal, f)
        #expect(p.stays.first { $0.id == "gpu.cap" }?.detail == "Set again at 45.0 W, your own level." && !ids(p.stays).contains("yours.gpu.cap"))
        f.helperFields[0].state = .applied
        f.goal?.returnsTo?.on = false
        p = StopPreview.of(.goal, f)
        #expect(ids(p.givesBack) == ["goal"] + ids(StopPreview.of(.limits, everythingOn()).givesBack))
        #expect(StopPreview.of(.goal, everythingOn()).notes.contains("No goal, profile or Optimize is running."))
    }
    @Test func profilesThatChooseThemselvesAreNotForgotten() {
        var f = everythingOn(); f.profilesChooseThemselves = true
        #expect(StopPreview.of(.limits, f).notes.contains { $0.contains("switch limits on again") })
        #expect(StopPreview.of(.everything, f).notes.contains("Profiles stop choosing themselves."))
    }
    @Test func aSilentHelperConfirmsNothing() {
        var f = everythingOn(); f.helperAnswering = false
        for a in StopAction.allCases { #expect(StopPreview.of(a, f).notes.contains { $0.contains("not answering") }) }
        f.limitsOn = false
        #expect(StopPreview.switchLine(f).hasPrefix("Not known now"))
    }
    /// The record cannot be read, or the helper is too old to list: no all-clear under the switch either.
    @Test func whatCannotBeListedIsNoAllClear() {
        for s in [status { $0.recordUnreadable = true }, status(nil)] {
            #expect(StopPreview.switchLine(facts(s)) == "Limits are off. A setting may still be changed")
            #expect(StopPreview.of(.everything, facts(s)).emptyBack == "Not known now.")
            #expect(StopPreview.of(.limits, facts(s)).notes.contains("Limit performance is off already."))
        }
        let waiting = facts(status([field("gpu.cap", .restorePending)]))
        #expect(StopPreview.switchLine(waiting) == "Limits are off. Something is not given back yet")
        var awake = facts(status()); awake.keepAwake = true
        #expect(StopPreview.switchLine(awake) == "Limits are off. Still on: Keep awake")
    }
    @Test func aMacWithoutFansOrHelperHasNothingToSayAboutThem() {
        let p = StopPreview.of(.everything, RecoveryFacts())
        #expect(p.givesBack.isEmpty && p.stays.isEmpty && !p.text.contains("fan"))
    }
}

@Suite struct OffPreviewCommand {
    @Test func previewIsAcceptedAndOffStaysAsItWas() {
        #expect(CtlArguments.previewsOff(["off", "--preview"]) && CtlArguments.problem(["off", "--preview"]) == nil)
        #expect(!CtlArguments.previewsOff(["off"]) && !CtlArguments.previewsOff(["set", "--preview"]))
        for args in [["off"], ["off", "now"], ["off", "--quiet"], ["off", "--minutes", "5"]] { #expect(CtlArguments.problem(args) == nil) }
    }
    /// Someone who asks for a preview must not get the real thing for a typing mistake.
    @Test(arguments: ["--previw", "--pre", "-preview", "preview", "--Preview", "--dry-run"])
    func aMistypedPreviewChangesNothing(word: String) {
        #expect(CtlArguments.problem(["off", word])?.contains("--preview") == true)
    }
}
