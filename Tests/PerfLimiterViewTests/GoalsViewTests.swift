// Settings → Goals and the panel's line, drawn off-screen: the preview, the goal that is on, the editor.
// PERFLIMITER_RENDER_DIR=/some/folder also writes the pictures.
import Testing
import SwiftUI
import PerfLimiterCore
@testable import PerfLimiter

@MainActor @Suite(.serialized) struct GoalPages {
    private func page(_ d: GoalDesk, _ name: String, size: TextSize = .standard, width: CGFloat = 600, height: CGFloat = 1500, dark: Bool = true) -> CGSize {
        render(GoalsPage(goals: d.goals).frame(height: height).appAccessibility(size), width: width, name: "goals-" + name, dark: dark)
    }
    private func preview(_ d: GoalDesk, _ t: GoalTask, _ edit: (inout Goal) -> Void = { _ in }) {
        d.goals.change(t.rawValue, edit)
        d.goals.preview(d.goals.goals.first { $0.id == t.rawValue }!)
    }

    @Test func thePageDrawsInEveryState() {
        let sizes: [(String, TextSize, Bool)] = [("dark", .standard, true), ("light", .standard, false), ("largest", .largest, true)]
        for (name, size, dark) in sizes {
            let h: CGFloat = size == .largest ? 3200 : 1500
            let first = GoalDesk()
            #expect(page(first, "list-\(name)", size: size, height: h, dark: dark).width == 600)
            let look = GoalDesk()
            preview(look, .quiet) { $0.neverPause = ["Music"]; $0.prefers.append(GoalRule(.gpu, .atMost, 30)); $0.stayAwake = true }
            #expect(page(look, "preview-\(name)", size: size, height: h, dark: dark).width == 600)
            let battery = GoalDesk()
            preview(battery, .batteryDeadline); battery.goals.start()
            #expect(page(battery, "on-\(name)", size: size, height: h, dark: dark).width == 600)
        }
    }
    @Test func problemsAreDrawnToo() {
        let old = GoalDesk()
        preview(old, .quiet); old.levels.cpu = 90; old.goals.tick()
        #expect(old.goals.outOfDate != nil && page(old, "old").width == 600)
        let no = GoalDesk()
        no.onAC = true; preview(no, .batteryDeadline)
        #expect(page(no, "cannot").width == 600)
        let lost = GoalDesk()
        preview(lost, .quiet); lost.goals.start(); lost.ready = false; lost.goals.tick()
        #expect(lost.goals.ending == .helperLost && page(lost, "lost").width == 600)
    }
    @Test func aWaitingProfileAndLongNamesAreDrawn() {
        let d = GoalDesk()
        d.onAC = true
        d.profiles.choose(d.profiles.settings.profiles[0])
        d.goals.change("gaming") { $0.name = "" }; d.goals.change("localAI") { $0.name = String(repeating: "long ", count: 40) }
        preview(d, .build) { $0.must = [GoalRule(.cpu, .atMost, 20)] }; d.goals.start()
        #expect(page(d, "names").width == 600)
        for dark in [true, false] {
            #expect(render(ProfilesPage(profiles: d.profiles).frame(height: 700), width: 600, name: "goals-profiles-waiting-\(dark ? "dark" : "light")", dark: dark).width == 600)
        }
        #expect(render(ProfileMenu(profiles: d.profiles), width: 360, name: "goals-profilemenu-waiting").width == 360)
    }
    /// A goal that set no limits does not end when one is moved, so the page does not say that it does.
    @Test func theRunningGoalSaysWhatEndsIt() {
        func said(_ t: GoalTask) -> Bool {
            let d = GoalDesk()
            preview(d, t); d.goals.start()
            let all = spoken(GoalsPage(goals: d.goals).frame(height: 1500), width: 600, height: 1500)
            #expect(all.contains { ($0.label + $0.value).contains("Stop puts back only what is listed here.") })
            return all.contains { ($0.label + $0.value).contains("If you move a limit yourself") }
        }
        #expect(said(.quiet) && !said(.localAI))
    }
    private func opened(_ d: GoalDesk, _ i: Int) -> some View {
        Form { Section { DisclosureGroup(isExpanded: .constant(true)) { GoalEditor(goals: d.goals, goal: d.goals.goals[i]) } label: { GoalEditor.title(d.goals.goals[i]) } } }.formStyle(.grouped)
    }
    @Test func everyControlInTheOpenEditorSaysItsOwnName() {
        let d = GoalDesk()
        d.goals.change("quiet") { $0.end = .at(minute: 1020); $0.neverPause = ["Music"] }
        let all = spoken(opened(d, 3).frame(height: 1000), width: 600, height: 1000), names = all.map(\.label) + all.map(\.value)
        for n in ["Must hold", "Add a wish", "Add something that must hold", "It may change the GPU limit (experimental)", "Remove Music", "Name"] {
            #expect(names.contains { $0.contains(n) }, "\(n) in \(names)")
        }
        #expect(names.filter { $0 == "Change Quiet" }.count <= 1, "\(names)")
    }
    /// As it opens on the page: inside the disclosure, and with a list that is still empty.
    @Test(arguments: [TextSize.standard, .largest]) func theEditorFits(size: TextSize) {
        let d = GoalDesk()
        d.goals.change("quiet") { $0.neverPause = ["Music"]; $0.end = .at(minute: 1020) }
        preview(d, .quiet); d.goals.start()
        for dark in [true, false] {
            let s = render(opened(d, 3).frame(height: size == .largest ? 1900 : 1000).appAccessibility(size), width: 600,
                           name: "goals-editor-\(size == .largest ? "largest" : "standard")-\(dark ? "dark" : "light")", dark: dark)
            #expect(s.width == 600)
        }
    }
    /// The panel says nothing without a goal, and its line never makes the panel wider.
    @Test(arguments: [TextSize.standard, .largest]) func thePanelLineFits(size: TextSize) {
        let d = GoalDesk(), width = 360 * size.scale
        func row(_ n: String, dark: Bool = true) -> CGSize { render(GoalPanelRow(goals: d.goals).appAccessibility(size), width: width, name: "goals-panel-\(n)-\(size == .largest ? "largest" : "standard")", dark: dark) }
        let empty = row("none").height
        preview(d, .videoExport) { $0.name = "Video export of the long holiday film" }; d.goals.start()
        let on = row("on")
        #expect(empty <= 33 && on.height > empty && on.width == width)
        d.goals.stop()
        preview(d, .quiet); d.goals.start(); d.ready = false; d.goals.tick()
        #expect(row("ending", dark: false).height > on.height)
    }
}
