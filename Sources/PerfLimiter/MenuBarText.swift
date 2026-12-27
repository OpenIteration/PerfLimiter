// MenuBarText.swift: what the menu bar item says, on one line or two, and which metric is first.
import AppKit

/// Readings that can be added to the menu bar item, in this order.
enum MenuBarReading: String, CaseIterable {
    case battery, temperature, fan, power
    var title: String {
        switch self {
        case .battery: return "Battery %"
        case .temperature: return "Temperature"
        case .fan: return "Fan speed"
        case .power: return "Power"
        }
    }
}

enum MenuBarText {
    /// The chosen readings as text. One this Mac does not report is left out, never shown as zero.
    static func extras(_ chosen: Set<MenuBarReading>, batteryPercent: Double?, temperatureC: Double, fanRPM: [Double], watts: Double?) -> String {
        MenuBarReading.allCases.filter(chosen.contains).compactMap { e in
            switch e {
            case .battery: return batteryPercent.map { "\(Int($0.rounded()))%" }
            case .temperature: return temperatureC > 0 ? "\(Int(temperatureC.rounded()))°" : nil
            case .fan: return fanRPM.max().map { "\(Int($0.rounded()))rpm" }
            case .power: return watts.flatMap { $0 > 0 ? "\(Int($0.rounded()))W" : nil }
            }
        }.joined(separator: " ")
    }

    /// The figures in the chosen order: one line, or two for the stacked style.
    static func lines(stacked: Bool, gpuFirst: Bool, cpu: String, gpu: String) -> (first: String, second: String?) {
        let (a, b) = gpuFirst ? (gpu, cpu) : (cpu, gpu)
        return stacked ? (a, b) : ("\(a)·\(b)", nil)
    }

    /// The menu bar draws only one line of text, so two lines are a picture. A template picture:
    /// macOS colours it for a light or dark bar.
    static func stackedImage(symbol: String, top: String, bottom: String, trailing: String = "", bold: Bool, described: String) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: bold ? .bold : .medium)
        let text: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let width = ceil(max((top as NSString).size(withAttributes: text).width, (bottom as NSString).size(withAttributes: text).width))
        let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        let icon = glyph?.size ?? .zero
        let left = icon.width > 0 ? icon.width + 3 : 0
        let after = trailing.isEmpty ? 0 : ceil((trailing as NSString).size(withAttributes: text).width) + 4
        let image = NSImage(size: NSSize(width: left + width + after, height: 20), flipped: false) { _ in
            if after > 0 { (trailing as NSString).draw(at: NSPoint(x: left + width + 4, y: 4.5), withAttributes: text) }
            glyph?.draw(in: NSRect(x: 0, y: (20 - icon.height) / 2, width: icon.width, height: icon.height))
            func right(_ s: String, _ y: CGFloat) {
                (s as NSString).draw(at: NSPoint(x: left + width - (s as NSString).size(withAttributes: text).width, y: y), withAttributes: text)
            }
            right(top, 9.5); right(bottom, -0.5)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = described
        return image
    }
}
