// Pictures of the palette, the places in the Settings list, a control that was gone to and the panel's readings, with made-up
// figures. Skipped unless a folder is named; the run is read-only and needs a home folder of its own:
//   CFFIXED_USER_HOME=<empty folder> PERFLIMITER_SNAPSHOT_DIR=<folder> PERFLIMITER_SNAPSHOT_ISOLATED=1 PERFLIMITER_APPS=example \
//   PERFLIMITER_PICTURES=<folder> swift test --filter WorkspacePictures
import Testing
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private let env = ProcessInfo.processInfo.environment
private let apart = env["PERFLIMITER_PICTURES"] != nil && env["CFFIXED_USER_HOME"] != nil && HelperClient.pictures && HelperClient.isolated && env["PERFLIMITER_APPS"] == "example"

@MainActor @Suite(.serialized, .enabled(if: apart)) struct WorkspacePictures {
    private func model(helper: Bool = true, size: TextSize = .standard) -> AppModel {
        _ = NSApplication.shared
        let m = AppModel(); m.stopMonitoring()
        var s = TelemetrySample()
        s.cpuUsage = 0.21; s.gpuUsage = 0.24; s.totalCores = 16; s.onlineCores = 16; s.cpuPowerW = 7.8; s.gpuPowerW = 6.1; s.socPowerW = 14.6; s.systemPowerW = 24
        s.pClusterMHz = 2900; s.eClusterMHz = 1700; s.gpuMHz = 720; s.socTempC = 49; s.memUsedGB = 24; s.memTotalGB = 48; s.dramPowerW = 0.7; s.fanRPM = [1200, 1200]; s.batteryPercent = 0.8; s.onAC = true
        m.sample = s
        for x in 0..<90 { let v = 0.2 + 0.08 * sin(Double(x) * 0.35); m.cpuHistory.push(v); m.gpuHistory.push(v + 0.03); m.memHistory.push(0.5); m.aneHistory.push(0.05) }
        var h = HelperStatus(); h.overclockAvailable = true
        m.helperInstalled = helper; m.helperReachable = helper; m.helperOutdated = false; m.helperStatus = helper ? h : nil
        m.config.cpuLevel = 60; m.config.gpuLevel = 50; m.textSize = size
        AppsExample.fill(m.apps, chosen: nil)
        return m
    }
    private func shoot(_ v: some View, _ name: String, _ size: NSSize?, dark: Bool, wait: Double = 0.5) async {
        let host = NSHostingView(rootView: v.background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
        host.frame = NSRect(origin: .zero, size: size ?? host.fittingSize)
        let w = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = host
        for _ in 0..<4 { host.layoutSubtreeIfNeeded(); try? await Task.sleep(nanoseconds: UInt64(wait / 4 * 1e9)) }
        guard let folder = env["PERFLIMITER_PICTURES"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
    private func window(_ m: AppModel) -> (some View, NSSize) {
        (SettingsView().environmentObject(m), NSSize(width: 900 * min(m.textSize.scale, 1.4), height: 560 * min(m.textSize.scale, 1.25)))
    }

    @Test func palette() async {
        for dark in [true, false] {
            let t = dark ? "dark" : "light"
            for (name, typed, helper) in [("start", "", true), ("fan", "fan", false), ("battery", "battery", true), ("nothing", "teapot", true)] {
                let m = model(helper: helper); if name == "start" { m.config.enabled = true }
                m.workspace.open(m.paletteItems); m.workspace.type(typed); if name == "battery" { m.workspace.move(2) }
                let (v, s) = window(m); await shoot(v, "palette-\(name)-\(t)", s, dark: dark)
            }
        }
        for size in [TextSize.standard, .largest] {
            let silent = model(size: size); silent.config.enabled = true; silent.helperReachable = false
            silent.workspace.open(silent.paletteItems); silent.workspace.type("off")
            let (o, area) = window(silent); await shoot(o, "palette-off-silent-\(size)", area, dark: size == .largest); silent.config.enabled = false
        }
        let m = model(helper: false, size: .largest); m.workspace.open(m.paletteItems); m.workspace.type("limit")
        let (v, s) = window(m); await shoot(v, "palette-200", s, dark: true)
    }
    @Test func places() async {
        for (spot, page) in [(PaletteSpot.cpuLevel, "limits"), (.fans, "limits"), (.sustained, "limits"), (.background, "limits"), (.historyExport, "history"), (.panelReadings, "general"), (.keepAwake, "general"), (.neuralEngine, "monitor"), (.gpuMemory, "ai"), (.diagnostics, "helper")] {
            for dark in [true, false] {
                let m = model(); m.go(to: page, spot)
                let (v, s) = window(m); await shoot(v, "place-\(spot)-\(dark ? "dark" : "light")", s, dark: dark, wait: 1.4)
            }
        }
        let bare = model(helper: false, size: .largest); bare.go(to: "limits", .gpuLevel)
        let (v, s) = window(bare); await shoot(v, "place-200", s, dark: false, wait: 1.4)
        let changed = model(); let (c, size) = window(changed)
        changed.settingsTab = "general"; changed.workspace.trail.note("textSize", title: "Text size", from: TextSize.large as AnyHashable, to: TextSize.standard as AnyHashable, at: 0)
        await shoot(c, "undo", size, dark: false)
    }
    @Test func list() async {
        for dark in [true, false] { for size in [TextSize.standard, .largest] {
            let m = model(size: size); m.workspace.trail.note("textSize", title: "Text size", from: TextSize.large as AnyHashable, to: TextSize.standard as AnyHashable, at: 0)
            let v = SettingsSidebar(selection: .constant("monitor"), search: .constant("")).environment(\.sidebarFoot, SidebarActions(workspace: m.workspace, find: {}, undo: {})).appAccessibility(size)
            await shoot(v, "list-\(size)-\(dark ? "dark" : "light")", NSSize(width: size == .standard ? 190 : 247, height: 508 * min(size.scale, 1.25)), dark: dark)
        } }
        for typed in ["apps", "sustained", "teapot"] {
            await shoot(SettingsSidebar(selection: .constant("monitor"), search: .constant(typed)), "list-search-\(typed)", NSSize(width: 190, height: 220), dark: false)
        }
    }
    @Test func panel() async {
        for dark in [true, false] {
            await shoot(PopoverView().environmentObject(model()), "panel-\(dark ? "dark" : "light")", nil, dark: dark)
        }
        let m = model(); m.panelChoice.pin(.memory, true); m.panelChoice.moveUp(.memory); m.panelChoice.moveUp(.memory)
        m.panelChoice.move(.memory, by: -1); m.panelChoice.move(.memory, by: -1); m.panelChoice.hide(.fans, true)
        await shoot(PopoverView().environmentObject(m), "panel-ordered", nil, dark: true)
        let wide = model(); var s = wide.sample; s.memUsedGB = 101; s.memTotalGB = 128; s.socPowerW = 102; s.systemPowerW = 118; wide.sample = s; wide.panelChoice.move(.temperature, by: 1); wide.panelChoice.move(.temperature, by: 1); wide.panelChoice.move(.temperature, by: 1); wide.panelChoice.move(.temperature, by: 1)
        await shoot(PopoverView().environmentObject(wide), "panel-wide", nil, dark: false)
        s.memUsedGB = 488; s.memTotalGB = 512; s.socPowerW = 188; s.systemPowerW = 246; wide.sample = s
        await shoot(PopoverView().environmentObject(wide), "panel-widest", nil, dark: false)
        await shoot(PopoverView().environmentObject(model(size: .largest)), "panel-200", nil, dark: true)
    }
}
