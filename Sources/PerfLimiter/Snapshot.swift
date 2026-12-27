// Snapshot.swift — renders the popover and settings tabs to PNG for documentation.
import SwiftUI
import AppKit
import PerfLimiterShared

@MainActor
enum Snapshot {
    private static var env: [String: String] { ProcessInfo.processInfo.environment }
    private static var light: Bool { env["PERFLIMITER_SNAPSHOT_LIGHT"] == "1" }
    static func run(into dir: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // PERFLIMITER_SNAPSHOT_LIGHT=1: light instead of dark. With PERFLIMITER_SNAPSHOT_ISOLATED=1 the run
        // does not talk to an installed helper either (see HelperClient).
        app.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let model = Shared.model
        if let r = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_RANGE"], let range = HistoryRange(rawValue: r) { model.historyRange = range }
        let wait = Double(ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_WAIT"] ?? "") ?? 20

        // PERFLIMITER_SNAPSHOT_TEXT=large|larger, PERFLIMITER_SNAPSHOT_CONTRAST=1: accessibility states.
        if let t = env["PERFLIMITER_SNAPSHOT_TEXT"].flatMap(TextSize.init) { model.textSize = t }
        if model.apps.example {
            DispatchQueue.main.async { MainActor.assumeIsolated { AppsExample.run(model, into: dir) { v, name, dark in render(v, name: name, in: dir, dark: dark) }; exit(0) } }
            app.run()
        }
        // Let telemetry fill the graphs before rendering.
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            MainActor.assumeIsolated {
                // PERFLIMITER_SNAPSHOT_FAN=custom|each: draw the fan control in that state. Only the
                // picture changes: a snapshot run cannot send anything to the helper.
                if let fan = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_FAN"], !model.fans.isEmpty {
                    model.fanMoreShown = true
                    if fan == "each" {
                        var st = model.helperStatus ?? HelperStatus(); st.perFanSpeeds = true; model.helperStatus = st
                        model.config.fanRPM = nil; model.config.fanRPMs = model.fans.indices.map { $0 == 0 ? 2000 : 4200 }
                    } else { model.config.fanRPMs = nil; model.config.fanRPM = 3000 }
                }
                // PERFLIMITER_SNAPSHOT_OVERCLOCK=off|ask|on: the same for the Overclock switch.
                if let oc = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_OVERCLOCK"] {
                    var st = model.helperStatus ?? HelperStatus()
                    st.overclockAvailable = true; st.highPowerSupported = PowerModes.highPowerSupported; st.highPowerMode = oc == "on"
                    model.helperStatus = st; model.helperOutdated = false
                    model.overclockAsking = oc == "ask"; model.extraBrightness.asking = oc == "bright"; st.gpuMemoryRange = GPUMemory.range; st.gpuMemoryLimitMB = 0; st.gpuMemoryOfferMB = st.gpuMemoryRange?.recommendedMB; model.helperStatus = st; model.config.overclock = oc == "on" ? true : nil; if oc == "memory" { model.config.gpuMemoryMB = st.gpuMemoryRange?.maxMB; model.helperStatus?.gpuMemoryLimitMB = st.gpuMemoryRange?.maxMB }
                }
                if env["PERFLIMITER_SNAPSHOT_HELPER"] == "ready" { model.helperInstalled = true; model.helperReachable = true; model.helperOutdated = false; model.helperStatus = model.helperStatus ?? HelperStatus() }
                // PERFLIMITER_SNAPSHOT_REMOVAL=disable|uninstall: the confirmation in Settings → General.
                if let r = env["PERFLIMITER_SNAPSHOT_REMOVAL"] { model.removal = RemovalChoices(uninstall: r == "uninstall") }
                render(PopoverView().environmentObject(model), name: "popover", in: dir)
                if ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_FAN"] != nil {
                    // The Fans section sits below the fold of the Limits page; draw it by itself.
                    render(Form { FanSettingsSection() }.formStyle(.grouped).frame(width: 820, height: 780).environmentObject(model),
                           name: "settings-fans", in: dir)
                }
                renderTabs((ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_TABS"] ?? "monitor").split(separator: ",").map(String.init), model: model, dir: dir)
            }
        }
        app.run()
    }

    private static func renderTabs(_ tabs: [String], model: AppModel, dir: String) {
        guard let tab = tabs.first else { renderSupport([.home, .crypto, .noCrypto], model: model, dir: dir); return }
        model.settingsTab = tab
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated {
                // PERFLIMITER_SNAPSHOT_HELPER=none|silent|unreadable|update: draw the page in that state. Only the picture changes.
                let state = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_HELPER"]
                if let state, state != "ready" {
                    model.helperInstalled = state != "none"; model.helperUnreadable = state == "unreadable" ? 2 : 0; model.helperReachable = state == "update"; model.helperOutdated = state == "update"; model.helperUpdateLater = false
                }
                render(SettingsView().environmentObject(model), name: "settings-\(tab)" + (state.map { "-helper-" + $0 } ?? ""), in: dir)
                if tab == "general" { render(GeneralTab().frame(width: 820, height: 1500).environmentObject(model).appAccessibility(model.textSize), name: "settings-general-whole", in: dir) }
                // The lower half of these pages is below the fold.
                if tab == "monitor" { render(MonitorTab().frame(width: 820, height: 1900).environmentObject(model).appAccessibility(model.textSize), name: "settings-monitor-whole", in: dir) }
                if tab == "history" { render(HistoryTab().frame(width: 820, height: 1400).environmentObject(model).appAccessibility(model.textSize), name: "settings-history-whole", in: dir) }
                if tab == "helper" { render(HelperTab().frame(width: 820, height: 560).environmentObject(model).appAccessibility(model.textSize), name: "settings-helper-page", in: dir) }
                if tab == "battery" { render(BatteryTab().frame(width: 820, height: 1500).environmentObject(model), name: "settings-battery-whole", in: dir) }      // its lower half is below the fold
                renderTabs(Array(tabs.dropFirst()), model: model, dir: dir)
            }
        }
    }

    private static func renderSupport(_ pages: [DonationModel.Page], model: AppModel, dir: String) {
        // PERFLIMITER_SNAPSHOT_SUPPORT=0: leave the support pages out (one of them asks for prices online).
        guard let page = pages.first, env["PERFLIMITER_SNAPSHOT_SUPPORT"] != "0" else { NSApp.terminate(nil); return }
        model.donation.load()
        model.donation.page = page
        if page == .crypto { model.donation.prices.refreshIfNeeded() }
        DispatchQueue.main.asyncAfter(deadline: .now() + (page == .crypto ? 4 : 1)) {
            MainActor.assumeIsolated {
                render(SupportView(donation: model.donation).frame(width: 560, height: 470), name: "support-\(page)", in: dir)
                renderSupport(Array(pages.dropFirst()), model: model, dir: dir)
            }
        }
    }

    private static func render<V: View>(_ view: V, name: String, in dir: String, dark: Bool? = nil) {
        let dark = dark ?? !light
        let framed = view
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: framed)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        host.display()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25)); host.layoutSubtreeIfNeeded()      // lists build their rows in the next pass
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            print("wrote \(name).png \(Int(size.width))x\(Int(size.height))")
        }
        window.orderOut(nil)
    }
}
