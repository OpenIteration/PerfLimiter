// PerfLimiter — menu-bar app that limits CPU and GPU performance on Apple Silicon.
import SwiftUI
import AppKit
import Combine
import PerfLimiterShared

@MainActor
enum Shared {
    static let model = AppModel()
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { NSApp.appearance = Shared.model.appearance.look }
    }
    func applicationWillTerminate(_ notification: Notification) {
        // Tell the helper this is a normal quit, not a crash.
        // The comparison first: its setting must reach the helper while it still listens to this app.
        MainActor.assumeIsolated { Shared.model.apps.quick.quitting(); Shared.model.trials.quitting(); Shared.model.goals.quitting(); Shared.model.endKeepAwake(.released); Shared.model.rememberOptimizeForRestart(); Shared.model.extraBrightness.stop(); Shared.model.restoreUserControls(reason: "quit"); Shared.model.flushHistory(quitting: true); Shared.model.helper.sayGoodbye()
            Shared.model.historyFiles.finish()             // after the goodbye: giving the Mac back never waits for a file
            if Shared.model.settingsRemoved { Shared.model.removeSavedSettings() } }
    }
}

struct PerfLimiterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    // Deliberately not observed here: the app's scenes must not be rebuilt every time a reading changes.
    private let model = Shared.model

    var body: some Scene {
        MenuBarExtra {
            PopoverView().environmentObject(model)
        } label: {
            MenuBarLabel(bar: model.menuBar, requests: model.openSettingsRequests)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environmentObject(model)
        }
        .commands {
            // Works from any PerfLimiter window, the Apps window too, also if a view in it fails to draw.
            CommandGroup(after: .appSettings) {
                Button("Find a Page or a Control…") { model.openPalette() }.keyboardShortcut("k", modifiers: .command)
                Button("Restore Everything") { model.restoreEverything() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Limit Performance On or Off") { model.switchLimitsFromMenu() }.keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Apps and Budgets") { model.apps.openWindow() }.keyboardShortcut("a", modifiers: [.command, .shift])
                Button("Replay the Past") { model.openSettings(tab: "replay") }.keyboardShortcut("h", modifiers: [.command, .shift])
            }
        }
    }
}

struct MenuBarLabel: View {
    @ObservedObject var bar: MenuBarState
    let requests: PassthroughSubject<Void, Never>
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        let c = bar.content
        Group {
            if let top = c.text, let bottom = c.second {
                Image(nsImage: MenuBarText.stackedImage(symbol: c.symbol, top: top, bottom: bottom, trailing: c.trailing, bold: c.bold, described: c.described))
            } else if let text = c.text {
                HStack(spacing: 3) {
                    Image(systemName: c.symbol)
                    Text(text).font(.system(size: 11, weight: c.bold ? .semibold : .medium).monospacedDigit())
                }
            } else {
                Image(systemName: c.symbol)
            }
        }
        .onReceive(requests) { NSApp.activate(ignoringOtherApps: true); openSettings() }
    }
}

// PERFLIMITER_SNAPSHOT_DIR=<dir> renders the real views with live data to PNG files
// (used for the README screenshots) and exits. Nothing is sent to the helper.
if let dir = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] {
    MainActor.assumeIsolated { Snapshot.run(into: dir) }
} else {
    PerfLimiterApp.main()
}
