// SystemPages.swift: the places in macOS that PerfLimiter only links to. It changes nothing there.
import AppKit
import SwiftUI
import PerfLimiterCore

enum SystemPage: CaseIterable {
    /// Night Shift, True Tone and the refresh rate are all on this page.
    case displays
    case appearance
    case battery
    case lockScreen
    case keyboard
    case network

    var url: URL {
        let id: String
        switch self {
        case .displays: id = "com.apple.Displays-Settings.extension"
        case .appearance: id = "com.apple.Appearance-Settings.extension"
        case .battery: id = "com.apple.Battery-Settings.extension"
        case .lockScreen: id = "com.apple.Lock-Screen-Settings.extension"
        case .keyboard: id = "com.apple.Keyboard-Settings.extension"
        case .network: id = "com.apple.Network-Settings.extension"
        }
        return URL(string: "x-apple.systempreferences:" + id)!
    }

    func open() { NSWorkspace.shared.open(url) }
}

enum ActivityMonitor {
    static let path = "/System/Applications/Utilities/Activity Monitor.app"
    static func open() { NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration()) }
}

struct ActivityMonitorButton: View {
    var body: some View {
        Button("Open Activity Monitor") { ActivityMonitor.open() }
            .help("macOS's own list of what uses memory and CPU time.")
    }
}

/// The rate of the main screen as macOS reports it now. Read only.
enum RefreshRate {
    /// `current` is 0 for screens that don't report a rate; `most` is what the screen can do.
    static func text(current: Double, most: Int) -> String {
        guard current >= 1 else { return most > 0 ? "Up to \(most) Hz" : "Not reported" }
        let now = "\(Int(current.rounded())) Hz"
        return most > Int(current.rounded()) ? now + " now, up to \(most) Hz" : now
    }
    /// What the screen `id` can do; 0 when it is not in the list.
    static func most(of id: CGDirectDisplayID, in screens: [(id: CGDirectDisplayID?, most: Int)]) -> Int {
        screens.first { $0.id == id }?.most ?? 0
    }
    /// Both values from the screen with the menu bar. `NSScreen.main` is the one with the active window, which can be another.
    @MainActor static var line: String {
        let main = CGMainDisplayID()
        let number = NSDeviceDescriptionKey("NSScreenNumber")
        let screens = NSScreen.screens.map { s in (id: s.deviceDescription[number] as? CGDirectDisplayID, most: s.maximumFramesPerSecond) }
        return text(current: CGDisplayCopyDisplayMode(main)?.refreshRate ?? 0, most: most(of: main, in: screens))
    }
}

/// Settings that belong to macOS: what can be read is shown, and each has its own link.
struct ScreenLinksSection: View {
    var refreshRate: String
    var body: some View {
        Section {
            LabeledContent("Refresh rate of the main screen") { Text(refreshRate).foregroundStyle(Ink.muted) }
            HStack {
                Button("Night Shift, True Tone and refresh rate…") { SystemPage.displays.open() }
                Button("Light or Dark for all of macOS…") { SystemPage.appearance.open() }
            }
            .controlSize(.small)
            Text("These are set in System Settings, where this Mac offers them. PerfLimiter reads the refresh rate and changes none of them.")
                .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        } header: { Text("Screen settings in macOS").spot(.macScreen) }
    }
}

/// Sleep, wake and energy settings as macOS reports them. Read only: each is changed in System Settings.
struct EverydaySettingsSection: View {
    var rows: [PowerSettings.Row]?

    /// One read-only `pmset` run.
    static func read() async -> [PowerSettings.Row] {
        await Task.detached(priority: .utility) {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["-g", "custom"]
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return [] }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return PowerSettings(custom: text).rows
        }.value
    }

    var body: some View {
        Section {
            if let rows {
                if rows.isEmpty { Text("macOS did not report these settings.").scaledFont(.caption).foregroundStyle(Ink.muted) }
                ForEach(rows, id: \.name) { r in LabeledContent(r.name) { Text(r.value).foregroundStyle(Ink.muted) } }
            } else {
                Text("Reading…").scaledFont(.caption).foregroundStyle(Ink.muted)
            }
            HStack {
                Button("Battery and energy…") { SystemPage.battery.open() }
                Button("Lock screen…") { SystemPage.lockScreen.open() }
                Button("Keyboard…") { SystemPage.keyboard.open() }
                Button("Network…") { SystemPage.network.open() }
            }
            .controlSize(.small)
            Text("Keyboard backlight and its dimming are under Keyboard. Display sleep on battery and on the adapter is under Lock Screen. HDR video streaming is under Battery, then Options, where this Mac offers it. PerfLimiter shows these and changes none of them here.")
                .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        } header: { Text("Sleep and energy settings in macOS").spot(.macEnergy) }
    }
}
