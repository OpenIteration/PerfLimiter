// MemoryCard.swift: the memory breakdown on the Monitor page.
import SwiftUI
import PerfLimiterCore

struct MemoryCard: View {
    var breakdown: MemoryBreakdown
    var swapGB: Double
    var peakGB: Double
    var rates: PageRates?
    var top: [(name: String, bytes: UInt64)]

    var body: some View {
        let m = breakdown
        // Its one button stands still like the words; only the plate behind them leans.
        Card(depth: true) {
            VStack(alignment: .leading, spacing: 4) {
                heading("Memory breakdown")
                row("Apps", gb(m.app), "Memory programs asked for.")
                row("Wired", gb(m.wired), "Held by macOS and drivers; it cannot be moved or compressed.")
                row("Compressed", gb(m.compressed), "Squeezed to make room.")
                row("Cached files", gb(m.cached), "Files kept in case they are needed again. macOS gives this up at once.")
                row("Unused", gb(m.rest), "What is left.")
                row("Swap", gb(swapGB), "Written to the disk because memory ran short.")
                Divider()
                row("Available", gb(m.available), "Unused memory and cached files together.")
                row("Most used since PerfLimiter started", gb(peakGB), "The highest reading since PerfLimiter was opened.")
                row("Page in · out", rates.map { "\(mbs($0.pageIn)) · \(mbs($0.pageOut))" } ?? "Waiting for two readings", "Memory read from and written to files.")
                row("Swap in · out", rates.map { "\(mbs($0.swapIn)) · \(mbs($0.swapOut))" } ?? "Waiting for two readings", "Memory moved from and to the disk because it ran short.")
                if !top.isEmpty {
                    Divider()
                    heading("Apps holding the most")
                    ForEach(Array(top.enumerated()), id: \.offset) { _, a in
                        row(a.name, gb(Double(a.bytes) / 1_073_741_824), "Its processes together, as Activity Monitor counts memory.")
                    }
                }
                Text("Apps, wired and compressed make up the memory in use. Activity Monitor can differ a little.")
                    .scaledFont(.caption2).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                ActivityMonitorButton().controlSize(.small)
            }
        }
    }
    private func gb(_ v: Double) -> String { String.localizedStringWithFormat("%.1f GB", v) }
    private func mbs(_ v: Double) -> String { String.localizedStringWithFormat("%.1f MB/s", v) }
    private func heading(_ t: String) -> some View {
        Text(t).scaledFont(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.muted).accessibilityAddTraits(.isHeader)
    }
    private func row(_ name: String, _ value: String, _ what: String) -> some View {
        HStack { Text(name); Spacer(); Text(value).monospacedDigit() }
            .scaledFont(.system(size: 11.5)).help(what).accessibilityElement(children: .combine)
            .copyable("\(name): \(value)")
    }
}
