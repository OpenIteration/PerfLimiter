// ShortcutViews.swift: the optional shortcuts that work in any app, and their registration.
import AppKit
import Carbon.HIToolbox
import SwiftUI
import PerfLimiterCore

/// Carbon's hot keys: they need no permission and see no other typing.
final class SystemHotKeys: HotKeyRegistrar {
    var pressed: (UInt32) -> Void = { _ in }
    private var refs: [EventHotKeyRef] = [], handler: EventHandlerRef?

    func systemShortcuts() -> Set<KeyCombination> {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let all = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return Set(all.compactMap { d in
            guard d[kHISymbolicHotKeyEnabled] as? Bool == true, let c = (d[kHISymbolicHotKeyCode] as? NSNumber)?.uint32Value,
                  let m = (d[kHISymbolicHotKeyModifiers] as? NSNumber)?.uint32Value else { return nil }
            return KeyCombination(keyCode: c, modifiers: m)
        })
    }
    func register(keyCode: UInt32, modifiers: UInt32, id: UInt32) -> Bool {
        installHandler()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: 0x504C_4D54, id: id), GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs.append(ref)
        return true
    }
    func unregisterAll() { refs.forEach { UnregisterEventHotKey($0) }; refs = [] }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            if let me { Unmanaged<SystemHotKeys>.fromOpaque(me).takeUnretainedValue().pressed(key.id) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}

extension AppModel {
    func registerShortcuts() {
        // A run that only measures or draws takes no keys from anyone.
        guard !HelperClient.readOnly, !shortcuts.isEmpty || !shortcutProblems.isEmpty || hotKeysUsed else { return }
        hotKeysUsed = true
        hotKeys.pressed = { [weak self] id in MainActor.assumeIsolated { if let a = ShortcutCenter.action(id: id) { self?.perform(a) } } }
        shortcutProblems = ShortcutCenter().apply(shortcuts, to: hotKeys)
    }
    func setShortcut(_ a: ShortcutAction, _ s: Shortcut?) {
        shortcuts[a] = s
        UserDefaults.standard.set(try? JSONEncoder().encode(shortcuts), forKey: "shortcuts")
        registerShortcuts()
    }
    func resetShortcuts() {
        shortcuts = [:]
        UserDefaults.standard.removeObject(forKey: "shortcuts")
        shortcutProblems = [:]
        if hotKeysUsed { hotKeys.unregisterAll() }
    }
    func perform(_ a: ShortcutAction) {
        switch a {
        case .openApps: apps.openWindow()
        case .pauseOptimize: if optimizePause == nil { pauseOptimize(.untilResumed) } else { resumeOptimize() }
        case .restore: restoreEverything()
        case .ceilingLower: stepCeiling(-5)
        case .ceilingRaise: stepCeiling(5)
        case .ceilingToggle: brightnessCeilingOn.toggle()
        }
    }
}

struct ShortcutSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section {
            ForEach(ShortcutAction.allCases, id: \.self) { a in
                let chosen = model.shortcuts[a]
                HStack {
                    Text(a.title)
                    Spacer()
                    Picker("Keys for \(a.title)", selection: Binding(get: { chosen?.modifiers ?? .controlOption }, set: { model.setShortcut(a, Shortcut(key: chosen?.key ?? "A", modifiers: $0)) })) {
                        ForEach(Shortcut.Modifiers.allCases, id: \.self) { Text($0.symbols).tag($0) }
                    }
                    .labelsHidden().fixedSize().disabled(chosen == nil)
                    Picker("Letter for \(a.title)", selection: Binding(get: { chosen?.key ?? "" }, set: { k in model.setShortcut(a, k.isEmpty ? nil : Shortcut(key: k, modifiers: chosen?.modifiers ?? .controlOption)) })) {
                        Text("None").tag("")
                        ForEach(Shortcut.keyCodes.keys.sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                if let p = model.shortcutProblems[a] { WarningLine("keyboard", p) }
            }
            Button("Remove all shortcuts") { model.resetShortcuts() }.controlSize(.small).disabled(model.shortcuts.isEmpty)
            Text("None is set until you choose one. They work in any app while PerfLimiter runs. Shortcuts of macOS are recognised; one that another app uses may not be. Letters are named as on a US keyboard.")
                .scaledFont(.caption).foregroundStyle(Ink.muted)
        } header: { Text("Shortcuts").spot(.shortcuts) }
    }
}
