// The shortcut rules with a fake registrar. No real key is registered.
import Testing
@testable import PerfLimiterCore

private final class FakeKeys: HotKeyRegistrar {
    var taken: Set<KeyCombination> = [], refuse: Set<UInt32> = []
    var registered: [UInt32: KeyCombination] = [:], asked = 0
    func systemShortcuts() -> Set<KeyCombination> { asked += 1; return taken }
    func register(keyCode: UInt32, modifiers: UInt32, id: UInt32) -> Bool {
        if refuse.contains(keyCode) { return false }
        registered[id] = KeyCombination(keyCode: keyCode, modifiers: modifiers); return true
    }
    func unregisterAll() { registered = [:] }
}

@Suite struct GlobalShortcuts {
    private let a = Shortcut(key: "A", modifiers: .controlOption), r = Shortcut(key: "R", modifiers: .controlOption)

    @Test func nothingIsSetAndNothingAskedByDefault() {
        let keys = FakeKeys()
        #expect(ShortcutCenter().apply([:], to: keys).isEmpty)
        #expect(keys.registered.isEmpty && keys.asked == 0)
    }
    @Test func chosenOnesAreRegisteredAndResetRemovesThem() {
        let keys = FakeKeys(), center = ShortcutCenter()
        #expect(center.apply([.openApps: a, .restore: r], to: keys).isEmpty)
        #expect(keys.registered.count == 2)
        let ids = keys.registered.keys.compactMap(ShortcutCenter.action(id:))
        #expect(Set(ids) == [.openApps, .restore])
        _ = center.apply([:], to: keys)
        #expect(keys.registered.isEmpty)
    }
    @Test func clashesAreNamedAndNotRegistered() {
        let keys = FakeKeys()
        keys.taken = [KeyCombination(keyCode: 15, modifiers: 4096 | 2048)]          // macOS uses control-option-R
        keys.refuse = [35]
        let problems = ShortcutCenter().apply([.openApps: a, .pauseOptimize: a, .restore: r], to: keys)
        #expect(problems[.openApps] == nil && problems[.pauseOptimize]?.hasPrefix("Same keys as") == true && problems[.restore]?.hasPrefix("macOS already uses") == true)
        #expect(keys.registered.count == 1)
        #expect(ShortcutCenter().apply([.restore: Shortcut(key: "P", modifiers: .controlOption)], to: keys)[.restore]?.contains("could not be registered") == true)
        #expect(ShortcutCenter().apply([.restore: Shortcut(key: "é", modifiers: .controlOption)], to: keys)[.restore] == "That key cannot be used.")
    }
    @Test func everyLetterHasItsOwnKey() {
        #expect(Shortcut.keyCodes.count == 26 && Set(Shortcut.keyCodes.values).count == 26)
    }
}
