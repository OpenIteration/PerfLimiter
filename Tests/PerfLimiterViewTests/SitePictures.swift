// The app's pictures for README.md, docs/images and the website, with the made-up Mac and apps of LooksPictures.swift.
// Nothing of this Mac is shown and no window is put on screen. web/pictures.py cuts and packs what this draws:
//   CFFIXED_USER_HOME=<empty folder> PERFLIMITER_SNAPSHOT_DIR=<folder> PERFLIMITER_SNAPSHOT_ISOLATED=1 PERFLIMITER_APPS=example \
//   PERFLIMITER_PICTURES=<folder> swift test --filter SitePictures
import Testing
import SwiftUI
import AppKit
@testable import PerfLimiterCore
@testable import PerfLimiterShared
@testable import PerfLimiter

private let env = ProcessInfo.processInfo.environment
private let apart = env["PERFLIMITER_PICTURES"] != nil && env["CFFIXED_USER_HOME"] != nil && HelperClient.pictures && HelperClient.isolated && env["PERFLIMITER_APPS"] == "example"

/// Never put on screen. It only says that it is in front, because AppKit draws the switches of any other window grey.
private final class FrontWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    @objc(_hasActiveAppearance) func active() -> Bool { true }
    @objc(hasKeyAppearance) func keyLook() -> Bool { true }
}

@MainActor @Suite(.serialized, .enabled(if: apart)) struct SitePictures {
    /// Draws as in a window in front, so that switches and buttons have the colours they have in use.
    private func draw(_ v: some View, _ name: String, _ m: AppModel, size: NSSize? = nil, dark: Bool, wait: Double = 1) async {
        let look = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: v.environmentObject(m).environment(\.controlActiveState, .key).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = look; host.frame = NSRect(origin: .zero, size: size ?? host.fittingSize)
        let w = FrontWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = look; w.contentView = host
        func settle() { MadeUp.settle(m, onAC: true); m.everydaySettings = MadeUp.everyday; host.layoutSubtreeIfNeeded() }
        for i in 0..<5 { if i >= 3 { settle() }; host.layoutSubtreeIfNeeded(); try? await Task.sleep(nanoseconds: UInt64(wait / 5 * 1e9)) }
        settle()
        if size == nil { host.frame.size = host.fittingSize; host.layoutSubtreeIfNeeded() }
        // Three pixels a point, so that a cut-out can be shown larger than in the app.
        let b = host.bounds, k = 3.0
        guard let folder = env["PERFLIMITER_PICTURES"],
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * k), pixelsHigh: Int(b.height * k), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB) else { return }
        rep.size = b.size
        host.cacheDisplay(in: b, to: rep)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        w.contentView = nil
    }
    private func page(_ name: String, _ tab: String, _ m: AppModel, width: CGFloat = 960, height: CGFloat, dark: Bool, wait: Double = 1) async {
        m.settingsTab = tab
        await draw(SettingsView(tall: height), name, m, size: NSSize(width: width, height: height), dark: dark, wait: wait)
    }

    @Test func panel() async {
        for dark in [true, false] {
            let off = MadeUp.model(apps: false); off.config.cpuLevel = 100; off.config.gpuLevel = 100; off.helperStatus?.config = off.config
            await draw(PopoverView(), "panel-off", off, dark: dark)
            await draw(PopoverView(), "panel-on", MadeUp.model(limits: true, apps: false), dark: dark)
            await draw(PopoverView(), "panel-budgets", MadeUp.model(), dark: dark)
            // Sustained performance with both of its extras.
            let long = MadeUp.model(apps: false); long.config.overclock = true; long.config.gpuLevel = 100; long.config.cpuLevel = 100; MadeUp.holdMore(long)
            long.config.fanRPM = 5777; for i in 0..<2 { long.fans[i].actualRPM = 5760; long.fans[i].targetRPM = 5777 }; long.sample.fanRPM = [5760, 5760]
            long.helperStatus?.highPowerMode = true; long.helperStatus?.config = long.config
            await draw(PopoverView(), "panel-sustained", long, dark: dark)
        }
    }
    @Test func pages() async {
        for dark in [true, false] {
            await page("now", "monitor", MadeUp.model(), height: 1100, dark: dark)
            await page("ai", "ai", MadeUp.model(), height: 1500, dark: dark)
            await page("check", "check", MadeUp.model(), height: 700, dark: dark)
            let goal = MadeUp.model(); goal.goals.preview(goal.goals.goals.first { $0.task == .quiet } ?? goal.goals.goals[0])
            await page("goals", "goals", goal, height: 1500, dark: dark)
        }
    }
    @Test func replayAndInside() async {
        for dark in [true, false] {
            let m = MadeUp.model(), now = m.sample.date
            m.settingsTab = "replay"; m.replay.show()
            m.replay.move(to: now.addingTimeInterval(-420)); m.replay.pin(.a)
            m.replay.move(to: now.addingTimeInterval(-150)); m.replay.pin(.b)
            await page("replay", "replay", m, height: 1500, dark: dark)
            m.replay.move(to: now.addingTimeInterval(-420)); m.showMomentInside()
            await page("inside-past", "hardware", m, height: 1100, dark: dark, wait: 2)
            let live = MadeUp.model(); live.showInside(.gpuUse, from: .now)
            await page("inside", "hardware", live, height: 1100, dark: dark, wait: 2.5)
        }
    }
    @Test func compareAndFind() async {
        for dark in [true, false] {
            let desk = RunDesk(); desk.showExample(); desk.goal.protectsPrompts = true
            await draw(CompareRunsPage(desk: desk).frame(width: 640, height: 820).padding(20), "compare", MadeUp.model(filled: false), dark: dark)
            let m = MadeUp.model(limits: true); m.settingsTab = "monitor"; m.workspace.open(m.paletteItems); m.workspace.type("fan")
            await draw(SettingsView(), "find", m, size: NSSize(width: 960, height: 600), dark: dark)
        }
    }
    @Test func apps() async {
        let m = MadeUp.model(filled: false)
        await draw(AppsWindow(apps: m.apps), "apps-list", m, size: NSSize(width: 860, height: 640), dark: true)
        AppsExample.fill(m.apps, chosen: 1)
        await draw(AppsWindow(apps: m.apps), "apps-chosen", m, size: NSSize(width: 860, height: 1040), dark: true)
    }
}
