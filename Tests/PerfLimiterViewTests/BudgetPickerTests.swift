// The sheet for several apps: which apps it offers, and that its buttons stay inside it. Made-up apps.
import Testing
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

@MainActor @Suite struct BudgetPickerTests {
    private func app(_ pid: Int32, _ name: String, lock: String? = nil, background: Bool = false) -> AppListItem {
        var i = AppListItem(id: ProcessIdentity(pid: pid, startSec: 1, startUsec: 0), name: name, bundleID: "", path: "")
        i.lock = lock; i.background = background
        return i
    }
    @Test func everyAppThatCanHaveABudgetIsOffered() {
        let all = [app(1, "Notes"), app(2, "Terminal", lock: "Protected."), app(3, "agent", background: true), app(4, "Browser"), app(5, "Mail")]
        #expect(BudgetPicker.offered(all) { $0.name == "Mail" }.map(\.name) == ["Browser", "Notes"])
        #expect(BudgetPicker.offered(all) { _ in true }.isEmpty)
    }

    private func form(_ apps: Int, ticked: Int, _ size: TextSize) -> some View {
        let choices = (0..<apps).map { QuickBudget.Choice(key: "\($0)", name: "Example App \($0)", usingCores: 1.4, protected: nil, hasBudget: false) }
        let chosen = Set(choices.prefix(ticked).map(\.key))
        let rows = QuickBudget.preview(choices, chosen: chosen, helperCanBudget: true, budgetsInUse: 0)
        return BudgetForm(choices: choices, rows: rows, chosen: .constant(chosen), seconds: .constant(900), cancel: {}, apply: {})
            .appAccessibility(size, shown: true)
    }
    /// Where the buttons are.
    private func buttons<V: View>(_ view: V) -> [NSRect] { frames(view) { $0 == "Apply" || $0 == "Cancel" } }
    /// Where the parts with such a name are, in the window, read the way VoiceOver finds them.
    private func frames<V: View>(_ view: V, named: (String) -> Bool) -> [NSRect] {
        let app = NSApplication.shared
        for a in ["AXEnhancedUserInterface", "AXManualAccessibility"] { app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: a)) }
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 520), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        _ = host.accessibilityChildren(); RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        var found: [NSRect] = []
        func walk(_ element: Any, _ depth: Int) {
            guard depth < 20, let e = element as? NSObject else { return }
            func ask(_ name: String) -> Any? {
                let s = NSSelectorFromString(name)
                return e.responds(to: s) ? e.perform(s)?.takeUnretainedValue() : nil
            }
            let names = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap { ask($0) as? String }
            if names.contains(where: named), e.responds(to: NSSelectorFromString("accessibilityFrame")), let r = e.value(forKey: "accessibilityFrame") as? NSValue {
                found.append(window.convertFromScreen(r.rectValue))
            }
            for c in ask("accessibilityChildren") as? [Any] ?? [] { walk(c, depth + 1) }
        }
        walk(host, 0)
        return found
    }
    @Test func theButtonsStayInsideTheSheet() {
        let inside = NSRect(x: 0, y: 0, width: 420, height: 520), big = TextSize.allCases.last!
        for (ticked, size) in [(0, TextSize.standard), (20, .standard), (3, big), (20, big)] {
            let found = buttons(form(20, ticked: ticked, size))
            #expect(found.count >= 2 && found.allSatisfy { $0.height > 0 && inside.contains($0) }, "\(ticked) \(size): \(found)")
        }
    }
    /// Where the lines scroll, the first ones are what is seen before Apply is pressed.
    @Test func theWarningAndWhatIsLeftOutComeFirst() throws {
        let big = TextSize.allCases.last!
        for (ticked, size) in [(2, TextSize.standard), (20, .standard), (3, big), (20, big)] {
            let view = form(20, ticked: ticked, size)
            let warning = try #require(frames(view) { $0 == QuickBudget.honest }.first, "\(ticked) \(size)")
            let applied = try #require(frames(view) { $0.hasSuffix("then at most 1 core") }.map(\.maxY).max(), "\(ticked) \(size)")
            #expect(warning.minY >= applied, "\(ticked) \(size): \(warning) \(applied)")
            guard ticked == 20 else { continue }
            let left = try #require(frames(view) { $0.contains("left as it is") }.map(\.minY).min(), "\(size)")
            #expect(left >= applied, "\(size): \(left) \(applied)")
        }
    }
    @Test func whatItLooksLike() {
        let big = TextSize.allCases.last!
        for (name, apps, ticked, size, dark) in [("budget-light", 8, 2, TextSize.standard, false), ("budget-many", 20, 20, .standard, true), ("budget-large", 20, 3, big, true), ("budget-none", 0, 0, .standard, false)] {
            #expect(render(form(apps, ticked: ticked, size), width: 452, name: name, dark: dark).height > 0)
        }
    }
}
