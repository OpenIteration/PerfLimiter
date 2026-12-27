// Copying.swift: readings can be copied, and a chart can be said in words.
import AppKit
import SwiftUI

enum Clipboard {
    static func write(_ text: String, to board: NSPasteboard = .general) {
        board.clearContents()
        board.setString(text, forType: .string)
    }
}

extension View {
    /// "Copy" in the context menu and among VoiceOver's actions.
    func copyable(_ text: String) -> some View {
        contextMenu { Button("Copy") { Clipboard.write(text) } }
            .accessibilityAction(named: "Copy") { Clipboard.write(text) }
    }
}

enum ChartSummary {
    /// The values are one per second; `scale` turns a share of 1 into percent. Zeros count: a
    /// graph with a failed reading is emptied, not filled with them.
    static func text(now: String, values: [Double], scale: Double, unit: String, estimated: Bool) -> String {
        var out = "Now \(now)"
        if let low = values.min(), let high = values.max(), values.count > 1 {
            func words(_ v: Double) -> String { (abs(v * scale) < 10 && scale == 1 ? String.localizedStringWithFormat("%.1f", v * scale) : String.localizedStringWithFormat("%.0f", v * scale)) + (unit.isEmpty ? "" : " " + unit) }
            out += ". Over the last \(values.count) seconds: lowest \(words(low)), highest \(words(high))"
        }
        return out + (estimated ? ". Estimated, drawn dashed." : ".")
    }
}
