// Pictures of the whole menu-bar panel and of the Settings window with made-up figures. The model is built, so this needs
// the read-only, helper-free mode and a home folder of its own; without all of them it is skipped.
// The views sit in windows that are never put on screen.
//   CFFIXED_USER_HOME=<empty folder> PERFLIMITER_SNAPSHOT_DIR=<folder> PERFLIMITER_SNAPSHOT_ISOLATED=1 PERFLIMITER_APPS=example \
//   PERFLIMITER_PICTURES=<folder> swift test --filter 'PanelPictures|PanelPartPictures'
import Testing
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private let env = ProcessInfo.processInfo.environment
private let apart = env["PERFLIMITER_PICTURES"] != nil && env["CFFIXED_USER_HOME"] != nil && HelperClient.pictures && HelperClient.isolated && env["PERFLIMITER_APPS"] == "example"

@MainActor private enum Pretend {
    static let model: AppModel = {
        _ = NSApplication.shared
        let m = AppModel()
        m.stopMonitoring()
        return m
    }()
    static func fill(limits: Bool, helper: Bool = true, linked: Bool = false) {
        var s = TelemetrySample()
        s.cpuUsage = 0.21; s.gpuUsage = 0.24; s.totalCores = 16; s.onlineCores = 16; s.cpuPowerW = 7.8; s.gpuPowerW = 6.1; s.socPowerW = 14.6; s.systemPowerW = 24
        s.pClusterMHz = 2900; s.eClusterMHz = 1700; s.gpuMHz = 720; s.socTempC = 49; s.memUsedGB = 24; s.memTotalGB = 48; s.dramPowerW = 0.7; s.fanRPM = [1200, 1200]
        s.batteryPercent = 0.8; s.onAC = true
        model.sample = s
        model.cpuHistory = History(); model.gpuHistory = History()
        for x in 0..<90 { let v = 0.2 + 0.08 * sin(Double(x) * 0.35); model.cpuHistory.push(v); model.gpuHistory.push(v + 0.03) }
        var c = LimitConfig(); c.enabled = limits; c.linked = linked; c.cpuLevel = 60; c.gpuLevel = 50
        model.config = c
        model.helperInstalled = helper; model.helperReachable = helper; model.helperOutdated = false
        model.helperStatus = helper ? HelperStatus() : nil
        AppsExample.fill(model.apps, chosen: nil)
    }
}

@MainActor @Suite(.serialized, .enabled(if: apart)) struct PanelPictures {
    private func panel(_ name: String, dark: Bool, on: Bool = true) {
        FeelState.shared.wanted = on
        picture(PopoverView().environmentObject(Pretend.model), name, width: 360 * Pretend.model.textSize.scale, dark: dark)
    }
    @Test func panel() {
        for dark in [true, false] {
            let t = dark ? "dark" : "light"
            Pretend.fill(limits: true); panel("panel-\(t)", dark: dark); panel("panel-off-\(t)", dark: dark, on: false)
            Pretend.fill(limits: false, helper: false); panel("panel-nohelper-\(t)", dark: dark)
        }
        Pretend.fill(limits: true, linked: true)
        Pretend.model.config.cpuLevel = 20; panel("panel-low-light", dark: false); panel("panel-low-dark", dark: true)
        Pretend.model.textSize = .larger; panel("panel-larger-dark", dark: true); Pretend.model.textSize = .standard
    }
    /// The lively panel, put together as the screen would, because the sliders are layers.
    @Test func lively() {
        FeelState.shared.wanted = true
        func panel(_ name: String, dark: Bool) { picture(PopoverView().environmentObject(Pretend.model), name, width: 360 * Pretend.model.textSize.scale, dark: dark, pointer: .away) }
        for dark in [true, false] {
            let t = dark ? "dark" : "light"
            Pretend.fill(limits: true); panel("lively-\(t)", dark: dark)
            Pretend.fill(limits: true, linked: true); Pretend.model.config.cpuLevel = 20; panel("lively-low-\(t)", dark: dark)
        }
        Pretend.fill(limits: true); Pretend.model.textSize = .larger; panel("lively-larger", dark: true); Pretend.model.textSize = .standard
    }
    @Test func settings() {
        Pretend.fill(limits: true)
        let look = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/look")
        let fan = FanArt.load(look.appendingPathComponent("fan-strip.webp")), orbs = ModelOrb.strips(in: look)
        for page in SettingsPage.allCases.map(\.rawValue) {
            Pretend.model.settingsTab = page
            for dark in [true, false] { for on in [true, false] {
                FeelState.shared.wanted = on
                picture(SettingsView().environmentObject(Pretend.model).environment(\.fanStrip, fan).environment(\.orbStrips, orbs), "settings-\(page)\(on ? "" : "-off")-\(dark ? "dark" : "light")", width: 900, dark: dark)
            } }
        }
        FeelState.shared.wanted = true
    }
    @Test func apps() {
        for (chosen, tone) in [(nil, "list"), (7, "chosen")] as [(Int32?, String)] {
            for dark in [true, false] {
                AppsExample.fill(Pretend.model.apps, chosen: chosen, warned: true)
                picture(AppsWindow(apps: Pretend.model.apps).frame(height: 640), "apps-\(tone)-\(dark ? "dark" : "light")", width: 860, dark: dark)
            }
        }
    }
}

@MainActor @Suite(.serialized, .enabled(if: apart)) struct PanelPartPictures {
    /// The Settings list, its parts at rest and under the pointer, and the sliders while they are held.
    @Test func parts() {
        func slider(_ v: Int) -> some View { let hold = SliderHold(); hold.held = true; return heldSlider("All compute", v, hold: hold) }
        for dark in [true, false] {
            let t = dark ? "dark" : "light"
            let list = SettingsSidebar(selection: .constant("limits"), search: .constant("")).frame(height: 700)
            for on in [true, false] { picture(list.environment(\.feelLook, on).environment(\.feelLevel, on ? .full : .still), "list\(on ? "" : "-off")-\(t)", width: 200, dark: dark) }
            let drops = VStack(spacing: 18) { ForEach([0, 10, 20, 30, 50, 80, 90, 100], id: \.self) { slider($0) } }.padding(20).environment(\.feelLook, true).environment(\.feelLevel, .full)
            picture(drops, "drops-\(t)", width: 340, dark: dark)
            picture(drops.environment(\.textScale, 2), "drops-200-\(t)", width: 680, dark: dark)
            picture(HStack(spacing: 14) { Text("Rest"); Text("Beside a note").modifier(QuietPlate(lit: false, pressed: false, moving: false, resting: true)); Text("Pointer").modifier(QuietPlate(lit: true, pressed: false, moving: false)); Text("Pressed").modifier(QuietPlate(lit: true, pressed: true, moving: true)); Text("Keyboard").modifier(QuietPlate(lit: true, pressed: false, moving: false, focused: true)) }
                .font(.system(size: 12)).padding(14), "words-\(t)", width: 360, dark: dark)
            picture(list.environment(\.feelLook, true).environment(\.feelLevel, .light).environment(\.textScale, 2), "list-200-\(t)", width: 247, dark: dark)
            picture(list.environment(\.feelLook, true).environment(\.feelLevel, .light), "list-narrow-\(t)", width: 170, dark: dark)
            for (name, x, y) in [("left", -1.0, -1.0), ("right", 1.0, -1.0), ("left-low", -1.0, 1.0), ("right-low", 1.0, 1.0)] {
                let rows = VStack(alignment: .leading, spacing: 8) { ForEach(SettingsPage.allCases) { PageLabel(page: $0, chosen: $0 == .limits) } }.padding(14)
                picture(rows.environment(\.feelLook, true).environment(\.feelLevel, .full), "bubbles-\(name)-\(t)", width: 200, dark: dark, pointer: PointerPlace(x: x, y: y, inside: true))
            }
            // The chosen row as it is while the list has the keyboard: the accent colour, and white for `.primary`.
            let chosen = VStack(spacing: 4) { ForEach(SettingsPage.allCases) { PageLabel(page: $0, chosen: true).padding(5).background(Color(nsColor: .selectedContentBackgroundColor), in: RoundedRectangle(cornerRadius: 6)) } }
            picture(chosen.foregroundStyle(.white).padding(10).environment(\.backgroundProminence, .increased).environment(\.feelLook, true), "chosen-\(t)", width: 200, dark: dark)
        }
    }
}
