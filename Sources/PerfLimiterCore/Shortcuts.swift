// Shortcuts.swift — optional keyboard shortcuts that work in any app. None is set until chosen.
// Which keys clash is decided here; the system registration is behind a protocol.
import Foundation

public enum ShortcutAction: String, CaseIterable, Codable, Sendable {
    case openApps, pauseOptimize, restore, ceilingLower, ceilingRaise, ceilingToggle
    public var title: String {
        switch self {
        case .openApps: return "Open the Apps window"
        case .pauseOptimize: return "Pause or resume Optimize"
        case .restore: return "Restore everything"
        case .ceilingLower: return "Lower the brightness ceiling"
        case .ceilingRaise: return "Raise the brightness ceiling"
        case .ceilingToggle: return "Brightness ceiling on or off"
        }
    }
}

public struct Shortcut: Hashable, Codable, Sendable {
    public enum Modifiers: String, Codable, CaseIterable, Sendable {
        case controlOption, controlOptionCommand, controlOptionShift
        public var symbols: String {
            switch self { case .controlOption: return "\u{2303}\u{2325}"; case .controlOptionCommand: return "\u{2303}\u{2325}\u{2318}"; case .controlOptionShift: return "\u{2303}\u{2325}\u{21E7}" }
        }
        /// Carbon's bits: command 256, shift 512, option 2048, control 4096.
        public var carbon: UInt32 {
            switch self { case .controlOption: return 4096 | 2048; case .controlOptionCommand: return 4096 | 2048 | 256; case .controlOptionShift: return 4096 | 2048 | 512 }
        }
    }
    public var key: String
    public var modifiers: Modifiers
    public init(key: String, modifiers: Modifiers) { self.key = key; self.modifiers = modifiers }

    /// Virtual key codes of the letters, named as on a US layout.
    public static let keyCodes: [String: UInt32] = ["A": 0, "B": 11, "C": 8, "D": 2, "E": 14, "F": 3, "G": 5, "H": 4, "I": 34, "J": 38, "K": 40, "L": 37, "M": 46,
                                                    "N": 45, "O": 31, "P": 35, "Q": 12, "R": 15, "S": 1, "T": 17, "U": 32, "V": 9, "W": 13, "X": 7, "Y": 16, "Z": 6]
    public var keyCode: UInt32? { Self.keyCodes[key] }
    public var text: String { modifiers.symbols + key }
}

/// A key code with its Carbon modifier bits, as the system lists its own shortcuts.
public struct KeyCombination: Hashable, Sendable {
    public var keyCode: UInt32, modifiers: UInt32
    public init(keyCode: UInt32, modifiers: UInt32) { self.keyCode = keyCode; self.modifiers = modifiers }
}

public protocol HotKeyRegistrar: AnyObject {
    /// Shortcuts macOS itself has switched on.
    func systemShortcuts() -> Set<KeyCombination>
    /// False when the system would not take it.
    func register(keyCode: UInt32, modifiers: UInt32, id: UInt32) -> Bool
    func unregisterAll()
}

public struct ShortcutCenter {
    public init() {}
    private static func id(_ a: ShortcutAction) -> UInt32 { UInt32(ShortcutAction.allCases.firstIndex(of: a)! + 1) }
    public static func action(id: UInt32) -> ShortcutAction? { ShortcutAction.allCases.indices.contains(Int(id) - 1) ? ShortcutAction.allCases[Int(id) - 1] : nil }

    /// Replaces every registration with what is chosen. Returns why a chosen one does not work.
    public func apply(_ chosen: [ShortcutAction: Shortcut], to registrar: HotKeyRegistrar) -> [ShortcutAction: String] {
        registrar.unregisterAll()
        var problems: [ShortcutAction: String] = [:], used: [Shortcut: ShortcutAction] = [:]
        let system = chosen.isEmpty ? [] : registrar.systemShortcuts()
        for a in ShortcutAction.allCases {
            guard let s = chosen[a] else { continue }
            guard let code = s.keyCode else { problems[a] = "That key cannot be used."; continue }
            if let other = used[s] { problems[a] = "Same keys as “\(other.title)”. Choose others."; continue }
            if system.contains(KeyCombination(keyCode: code, modifiers: s.modifiers.carbon)) { problems[a] = "macOS already uses \(s.text)."; continue }
            used[s] = a
            if !registrar.register(keyCode: code, modifiers: s.modifiers.carbon, id: Self.id(a)) { problems[a] = "\(s.text) could not be registered." }
        }
        return problems
    }
}
