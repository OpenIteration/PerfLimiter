// Accessibility.swift — Reduce Motion, saving power, Increase Contrast and the text size, applied once per window.
import SwiftUI
import AppKit

enum SystemLook {
    /// Picture runs can force a state that otherwise comes from System Settings.
    private static func forced(_ key: String) -> Bool { HelperClient.readOnly && ProcessInfo.processInfo.environment[key] == "1" }
    static let forcedContrast = forced("PERFLIMITER_SNAPSHOT_CONTRAST")
    static let forcedCalm = forced("PERFLIMITER_SNAPSHOT_CALM")
    static var strongContrast: Bool { forcedContrast || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
}

/// Light or dark for PerfLimiter's own windows only.
enum AppAppearance: String, CaseIterable {
    case system, light, dark
    var title: String { self == .system ? "Same as macOS" : self == .light ? "Light" : "Dark" }
    var look: NSAppearance? { self == .system ? nil : NSAppearance(named: self == .light ? .aqua : .darkAqua) }
}

private struct StrongContrastKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var strongContrast: Bool {
        get { self[StrongContrastKey.self] }
        set { self[StrongContrastKey.self] = newValue }
    }
}

private struct AppAccessibility: ViewModifier {
    let size: TextSize
    let shown: Bool
    @ObservedObject var feel: FeelState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let calm = reduceMotion || SystemLook.forcedCalm || feel.saving
        let strong = contrast == .increased || SystemLook.forcedContrast
        let look = FeelGate.look(wanted: feel.wanted, strongContrast: strong)
        return content
            .environment(\.textScale, size.scale)
            .environment(\.strongContrast, strong)
            .environment(\.feelLook, look)
            .environment(\.livelyLook, FeelGate.lively(look: look, chosen: feel.lively))
            .environment(\.feelLevel, FeelGate.level(wanted: feel.wanted, reduceMotion: reduceMotion || SystemLook.forcedCalm, saving: feel.saving, shown: shown, strongContrast: strong))
            .font(size == .standard ? nil : .system(size: 13 * size.scale))     // text without a font of its own
            // Every animation below this point, including ones written later.
            .transaction { t in if calm { t.animation = nil; t.disablesAnimations = true } }
    }
}

/// Text that is less important than the note beside it. It can be read, and has full strength when more contrast is asked for.
private struct FaintText: ViewModifier {
    @Environment(\.strongContrast) private var strong
    func body(content: Content) -> some View { content.foregroundStyle(strong ? AnyShapeStyle(.primary) : AnyShapeStyle(Ink.faint)) }
}

extension View {
    /// Once at the root of each window. `shown`: the window is on screen; while it is not, nothing in it moves.
    @MainActor func appAccessibility(_ size: TextSize, shown: Bool = true, feel: FeelState? = nil) -> some View {
        modifier(AppAccessibility(size: size, shown: shown, feel: feel ?? .shared))
    }
    func faintText() -> some View { modifier(FaintText()) }
}
