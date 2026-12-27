// The battery health chart without a pointer: VoiceOver steps through its days as it does in History.
import Testing
import SwiftUI
import PerfLimiterCore
@testable import PerfLimiter

@MainActor @Suite struct BatteryChartWithoutAPointer {
    private static func reading(_ n: Int) -> BatteryDay {
        let text = "{\"day\":\"2026-12-0\(n)\",\"cycles\":\(100 + n),\"maxCapacityPercent\":\(95 - n),\"segment\":0}"
        return try! JSONDecoder().decode(BatteryDay.self, from: Data(text.utf8))
    }
    private final class Day: ObservableObject { @Published var hover: Int? }
    private struct Page: View {
        let days: [BatteryDay]
        @ObservedObject var day: Day
        var body: some View { VStack { BatteryTrendRows(days: days, hover: $day.hover) } }
    }
    @Test func everyDayCanBeReached() {
        let days = (1...5).map { Self.reading($0) }, day = Day()
        let host = NSHostingView(rootView: Page(days: days, day: day).frame(width: 500, height: 300))
        for a in ["AXEnhancedUserInterface", "AXManualAccessibility"] { NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: a)) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        func wait() { RunLoop.current.run(until: Date().addingTimeInterval(0.3)) }
        host.layoutSubtreeIfNeeded(); wait(); _ = host.accessibilityChildren(); wait()
        @MainActor func chart(_ e: Any, _ depth: Int = 0) -> NSObject? {
            guard depth < 20, let o = e as? NSObject else { return nil }
            let label = NSSelectorFromString("accessibilityLabel"), children = NSSelectorFromString("accessibilityChildren")
            if o.responds(to: label), let l = o.perform(label)?.takeUnretainedValue() as? String, l.hasPrefix("Battery health, 5 daily readings") { return o }
            guard o.responds(to: children), let list = o.perform(children)?.takeUnretainedValue() as? [Any] else { return nil }
            return list.lazy.compactMap { chart($0, depth + 1) }.first
        }
        func act(_ name: String) {
            let sel = NSSelectorFromString(name)
            guard let o = chart(host), o.responds(to: sel) else { return }
            typealias Call = @convention(c) (NSObject, Selector) -> Bool
            _ = unsafeBitCast(o.method(for: sel), to: Call.self)(o, sel)
            wait()
        }
        #expect(chart(host) != nil)
        // The newest day (4) is shown while none is chosen, so the first step already leaves it.
        act("accessibilityPerformDecrement"); #expect(day.hover == 3)
        act("accessibilityPerformDecrement"); #expect(day.hover == 2)
        act("accessibilityPerformIncrement"); #expect(day.hover == 3)
        day.hover = nil; wait()
        act("accessibilityPerformIncrement"); #expect(day.hover == 4, "not the oldest")
    }
}
