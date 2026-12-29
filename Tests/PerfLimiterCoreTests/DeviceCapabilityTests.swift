// The five answers about a device: what makes each of them a yes, and that a simulation never does.
import Testing
import Foundation
@testable import PerfLimiterCore

private let here = CheckedMac(model: "Mac0,1", build: "Version 99.1 (Build 1A1)", driver: "TestDriver")
private func gpu(_ change: (inout DeviceEvidence) -> Void = { _ in }) -> DeviceCapability {
    var e = DeviceEvidence(found: true, foundBy: "Reported by macOS.", here: here)
    e.readFrom = "Energy counters."; e.controls = ["gpu"]; e.checkItems = ["gpu"]
    change(&e)
    return CapabilityRules.answer(e)
}
private func record(_ o: [String: CheckRecord.Outcome], simulated: Bool = false, mac: CheckedMac = here) -> CheckRecord {
    CheckRecord(mac: mac, date: Date(timeIntervalSince1970: 1_700_000_000), simulated: simulated, outcomes: o)
}

@Suite struct DeviceCapabilities {
    @Test func theFiveAnswersAreSeparate() {
        let c = gpu()
        #expect(DeviceCapability.Question.allCases.count == 5)
        #expect(c.found.answer == .yes && c.readable.answer == .yes && c.changeable.answer == .yes)
        #expect(c.effect.answer == .open && c.restored.answer == .open)          // allowed to change it says nothing about what it does
        #expect(c.opensControl && !c.proven)
        let half = gpu { $0.record = record(["gpu": .works, "back": .fails]) }
        #expect(half.effect.answer == .yes && half.restored.answer == .no && !half.proven && half.summary.contains("problem"))
        #expect(gpu { $0.record = record(["gpu": .works, "back": .works]) }.proven)
    }
    @Test func aSimulatedResultUnlocksNothing() {
        let c = gpu { $0.record = record(["gpu": .works, "back": .works], simulated: true) }
        #expect(c.effect.answer == .open && c.restored.answer == .open && !c.proven && c.effect.why.contains("Only simulated"))
        // Not even when every answer claims a yes.
        let yes = DeviceCapability.Finding(.yes, "Rehearsed.", basis: .simulated), real = DeviceCapability.Finding(.yes, "Seen.", basis: .observed)
        #expect(yes.answer == .open)
        #expect(!DeviceCapability(found: yes, readable: yes, changeable: yes, effect: yes, restored: yes).opensControl)
        for k in 0..<3 {
            func f(_ i: Int) -> DeviceCapability.Finding { i == k ? yes : real }
            #expect(!DeviceCapability(found: f(0), readable: f(1), changeable: f(2), effect: real, restored: real).opensControl)
        }
        // Seen on this Mac is not measured: only the check vouches for an effect.
        #expect(!DeviceCapability(found: real, readable: real, changeable: real, effect: real, restored: real).proven)
        // A simulated failure stays a failure.
        #expect(DeviceCapability.Finding(.no, "Rehearsed.", basis: .simulated).answer == .no)
    }
    @Test func whatWasNeverSeenAtWorkWasNeverSeenGoingBack() {
        for o in [CheckRecord.Outcome.unclear, .missing, .fails] {               // too hot to test, not there, no effect
            let c = gpu { $0.record = record(["gpu": o, "back": .works]) }
            #expect(c.restored.answer == .open && c.restored.why.contains("did not see it at work"), "\(o)")
        }
        #expect(gpu { $0.record = record(["back": .works]) }.restored.answer == .open)
        #expect(gpu { $0.record = record(["gpu": .unclear, "back": .fails]) }.restored.answer == .no)       // a failure counts all the same
    }
    @Test func aDeviceWithTwoControlsNeedsBoth() {
        func cpu(_ low: CheckRecord.Outcome?) -> DeviceCapability {
            var o: [String: CheckRecord.Outcome] = ["cpu": .works, "back": .works]; o["low"] = low
            return gpu { $0.controls = ["budget", "lowPower"]; $0.checkItems = ["cpu", "low"]; $0.record = record(o) }
        }
        #expect(cpu(.works).proven && cpu(.works).effect.why.contains("Low Power Mode"))
        #expect(cpu(.fails).effect.answer == .no && cpu(.fails).effect.why.contains("Low Power Mode") && !cpu(.fails).effect.why.contains("CPU budget") && !cpu(.fails).proven)
        #expect(cpu(.unclear).effect.answer == .open && cpu(nil).effect.answer == .open && cpu(nil).effect.why.contains("Low Power Mode"))
        #expect(cpu(.fails).restored.answer == .open)
    }
    @Test func aCheckVouchesOnlyForThisMacBuildAndDriver() {
        let all: [String: CheckRecord.Outcome] = ["gpu": .works, "back": .works]
        for other in [CheckedMac(model: "Mac0,2", build: here.build, driver: here.driver), CheckedMac(model: here.model, build: "other", driver: here.driver), CheckedMac(model: here.model, build: here.build, driver: "other")] {
            let c = gpu { $0.record = record(all, mac: other) }
            #expect(c.effect.answer == .open && c.restored.answer == .open && !c.proven)
        }
        #expect(gpu { $0.record = record(["gpu": .unclear, "back": .works]) }.effect.answer == .open)
        #expect(gpu { $0.record = record(["back": .works]) }.effect.answer == .open)
        #expect(gpu { $0.record = record(["gpu": .fails, "back": .works]) }.effect.answer == .no)
    }
    @Test func whatIsPendingNowComesBeforeAnOldCheck() {
        let c = gpu { $0.record = record(["gpu": .works, "back": .works]); $0.restorePending = true }
        #expect(c.restored.answer == .no && !c.proven)
        #expect(gpu { $0.record = record(["gpu": .works, "back": .works]); $0.recordUnreadable = true }.restored.answer == .open)
    }
    @Test func aLockedControlIsOpenAndSaysWhy() {
        #expect(gpu { $0.helper = .missing }.changeable.answer == .open && !gpu { $0.helper = .missing }.opensControl)
        #expect(gpu { $0.helper = .outdated }.changeable.why.contains("updated"))
        #expect(gpu { $0.heldBack = true }.changeable.why == OSGate.reason)
        let no = gpu { $0.accepted = false }
        #expect(no.changeable.answer == .no && no.effect.answer == .none && no.restored.answer == .none)
        #expect(!gpu { $0.readFrom = nil }.opensControl)                          // what cannot be read back is not offered
    }
    @Test func theListOfControlsDecidesWhatCanBeSet() {
        for entry in ControlCatalog.entries {
            let c = gpu { $0.controls = [entry.id] }, shown = ["READ-ONLY", "N/A"].contains(entry.badge)
            #expect((c.changeable.answer == .no) == shown, "\(entry.id)")
            if shown { #expect(c.changeable.why == entry.how && c.effect.answer == .none) }
        }
        #expect(gpu { $0.controls = [] }.changeable.answer == .no && gpu { $0.controls = ["no such control"] }.changeable.answer == .no)
        #expect(gpu { $0.found = false }.readable.answer == .none && !gpu { $0.found = false }.opensControl)
    }
    @Test func aRecordSurvivesBeingStored() throws {
        let r = record(["gpu": .works, "fans": .missing])
        #expect(try JSONDecoder().decode(CheckRecord.self, from: JSONEncoder().encode(r)) == r)
    }
    @Test func requestedAndRealSpeedStayApart() {
        let held = FanInfo(index: 0, minRPM: 1350, maxRPM: 5777, actualRPM: 1402, targetRPM: 3000, mode: 1), own = FanInfo(index: 1, minRPM: 1350, maxRPM: 5777, actualRPM: 0, targetRPM: 3000, mode: 3)
        #expect(FanFinding.asked(held) == "\(3000.formatted()) rpm" && FanFinding.measured(held) == "\(1402.formatted()) rpm")
        #expect(FanFinding.asked(own).contains("macOS decides") && FanFinding.measured(own).contains("0 rpm"))       // an old target is not a request
        #expect(FanFinding.limits.contains("splitter") && FanFinding.limits.contains("own power"))
    }
    /// What no Apple silicon Mac offers is said to the model as impossible, with what comes closest, and is no action.
    @Test func whatNoMacCanDoIsNoAction() {
        let all = AssistantBook.impossible.map { ($0.what + " " + $0.why).lowercased() }.joined(separator: " "); for w in ["frequency", "voltage", "overclock", "neural"] { #expect(all.contains(w), "\(w)") }
        #expect(AssistantBook.impossible.allSatisfy { !$0.why.isEmpty && !$0.instead.isEmpty })
        for bad in ["setCPUFrequency", "setVoltage", "overclock", "setAppGPUCap", "setANE"] { #expect(AssistantReader.read("{\"kind\":\"proposal\",\"action\":\"\(bad)\",\"percent\":50}").actions.isEmpty) }
    }
}
