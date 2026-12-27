// The history chart's keys, its table, and copying. Views sit in a window that is never shown.
import Testing
import SwiftUI
import AppKit
import PerfLimiterShared
@testable import PerfLimiter

private func history(_ count: Int, estimated: Bool = false, watts: Double = 10, metric: HistoryMetric = .cpuPower) -> HistoryView {
    let store = HistoryStore()
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    for i in 0..<count { store.add(HistorySample(time: start.addingTimeInterval(Double(i)), values: [metric: watts], estimated: estimated ? [metric] : [])) }
    return store.view(metric, .quarter, now: start.addingTimeInterval(Double(count)))
}

@Suite struct HistoryKeys {
    @Test func theArrowsStepFromOneEndAndStopAtTheOther() {
        #expect(HistoryChart.step(nil, by: -1, count: 10) == 9)
        #expect(HistoryChart.step(nil, by: 1, count: 10) == 0)
        #expect(HistoryChart.step(9, by: 1, count: 10) == 9)
        #expect(HistoryChart.step(0, by: -1, count: 10) == 0)
        #expect(HistoryChart.step(4, by: -1, count: 10) == 3)
        #expect(HistoryChart.step(nil, by: 1, count: 0) == nil)
    }
}

@Suite struct HistoryTableAndComparison {
    @Test func theTableHoldsEveryPoint() {
        let v = history(300)
        #expect(HistoryTable.rows(v).count == v.points.filter { $0.stat != nil }.count)
        #expect(HistoryTable.rows(v).count > 12)
        #expect(HistoryTable.text(v).split(separator: "\n").count == HistoryTable.rows(v).count + 1)
    }
    @Test func estimatedReadingsAreMarked() {
        #expect(history(30, estimated: true).estimated)
        #expect(!history(30).estimated)
    }
    @Test func theComparisonNamesBothFigures() {
        let lines = history(30, watts: 8).comparison(with: history(30, watts: 12))
        #expect(lines.first == "Mean: 8.0 W now, 12 W frozen (−4.0 W)")
        #expect(history(30).comparison(with: history(30, metric: .gpuPower)).first?.contains("GPU power") == true)
    }
    @Test func copyingAndSaying() {
        let board = NSPasteboard(name: NSPasteboard.Name("pl-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        Clipboard.write("CPU power: 3.0 W", to: board)
        #expect(board.string(forType: .string) == "CPU power: 3.0 W")
        #expect(ChartSummary.text(now: "20 %", values: [0.1, 0.4], scale: 100, unit: "%", estimated: false)
                == "Now 20 %. Over the last 2 seconds: lowest 10 %, highest 40 %.")
        #expect(ChartSummary.text(now: "≈ 3.0 W", values: [], scale: 1, unit: "W", estimated: true) == "Now ≈ 3.0 W. Estimated, drawn dashed.")
    }
}

@MainActor @Suite struct WhenItWas {
    /// The frozen chart ends when it was frozen, not one point earlier, and says the day.
    @Test func theFrozenChartNamesItsEnd() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        for r in [HistoryRange.day, .month] {
            let text = FrozenComparison.caption(HistoryStore().view(.cpuUsage, r, now: at))
            #expect(text.hasSuffix("ending " + at.formatted(date: .abbreviated, time: .standard)), "\(text)")
        }
    }
    @Test func aPeakOfAnotherDaySaysTheDay() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), before = now.addingTimeInterval(-3 * 86400)
        #expect(SystemMemorySection.when(now, now: now) == "at " + now.formatted(date: .omitted, time: .shortened))
        #expect(SystemMemorySection.when(before, now: now) == "on " + before.formatted(date: .abbreviated, time: .shortened))
    }
}

private final class Hover { var at: Int? }

@MainActor @Suite struct HistoryChartSpoken {
    @Test func voiceOverCanStepThroughThePoints() {
        let app = NSApplication.shared
        for a in ["AXEnhancedUserInterface", "AXManualAccessibility"] { app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: a)) }
        let v = history(30), hover = Hover()
        let chart = HistoryChart(view: v, lo: 0, hi: 20, color: .blue, hover: Binding(get: { hover.at }, set: { hover.at = $0 }), spoken: "Mean 10 W")
        let host = NSHostingView(rootView: chart.frame(width: 320, height: 120))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        func find(_ element: Any, _ depth: Int) -> NSObject? {
            guard depth < 20, let e = element as? NSObject else { return nil }
            func text(_ name: String) -> String {
                let s = NSSelectorFromString(name)
                guard e.responds(to: s), let v = e.perform(s)?.takeUnretainedValue() else { return "" }
                return "\(v)"
            }
            if text("accessibilityLabel").hasPrefix("Chart of CPU power") { return e }
            let children = NSSelectorFromString("accessibilityChildren")
            guard e.responds(to: children), let list = e.perform(children)?.takeUnretainedValue() as? [Any] else { return nil }
            for c in list { if let hit = find(c, depth + 1) { return hit } }
            return nil
        }
        _ = host.accessibilityChildren()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let element = find(host, 0)
        #expect(element != nil)
        element?.perform(NSSelectorFromString("accessibilityPerformDecrement"))
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        #expect(hover.at == v.points.count - 1)
    }
}
