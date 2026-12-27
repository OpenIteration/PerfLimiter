// Pictures of single views with made-up figures, for looking at. Skipped unless a folder is named:
//   PERFLIMITER_PICTURES=/some/folder swift test --filter Pictures
// The views sit in a window that is never put on screen, and nothing on the Mac is read for them.
import Testing
import SwiftUI
import AppKit
import Metal
import QuartzCore
import PerfLimiterShared
@testable import PerfLimiter

private let folder = ProcessInfo.processInfo.environment["PERFLIMITER_PICTURES"]

/// The view's layers put together by Core Animation into a bitmap, without a window on screen.
@MainActor func composited(_ view: NSView) -> NSBitmapImageRep? {
    guard let layer = view.layer, let device = MTLCreateSystemDefaultDevice() else { return nil }
    CATransaction.flush()
    let w = Int(view.bounds.width * 2), h = Int(view.bounds.height * 2)
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: d) else { return nil }
    let holder = CALayer()
    holder.bounds = CGRect(x: 0, y: 0, width: w, height: h); holder.position = CGPoint(x: w / 2, y: h / 2)
    view.removeFromSuperview()
    layer.removeFromSuperlayer()
    layer.anchorPoint = .zero; layer.position = .zero; layer.transform = CATransform3DMakeScale(2, 2, 1)
    holder.addSublayer(layer)
    let r = CARenderer(mtlTexture: texture, options: nil)
    r.layer = holder; r.bounds = holder.bounds
    CATransaction.flush()
    r.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame()
    if let q = device.makeCommandQueue(), let c = q.makeCommandBuffer() { c.commit(); c.waitUntilCompleted() }
    Thread.sleep(forTimeInterval: 0.2)
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    texture.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
    for i in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(i, i + 2) }
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: w * 4, bitsPerPixel: 32), let out = rep.bitmapData else { return nil }
    for y in 0..<h { bytes.withUnsafeBufferPointer { (out + (h - 1 - y) * w * 4).update(from: $0.baseAddress! + y * w * 4, count: w * 4) } }      // the renderer counts from below
    return rep
}

@MainActor func picture<V: View>(_ view: V, _ name: String, width: CGFloat, dark: Bool = true, pointer: PointerPlace? = nil) {
    guard let folder else { return }
    _ = NSApplication.shared
    let look = NSAppearance(named: dark ? .darkAqua : .aqua)
    let host = NSHostingView(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
    let size = host.fittingSize
    host.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = look
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    host.layoutSubtreeIfNeeded()
    if let pointer {
        func lean(_ v: NSView) { (v as? PointerSensor.Tracker)?.take(pointer); v.subviews.forEach(lean) }
        lean(host)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        // cacheDisplay ignores where a turned layer stands, so this one is drawn as the screen would.
        if let rep = composited(host) {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
        return
    }
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
}

@MainActor @Suite(.enabled(if: folder != nil)) struct Pictures {
    @Test func charging() {
        picture(Form { ChargingFeaturesSection(features: ChargingFeatureSample.all, openBatterySettings: {}) }.formStyle(.grouped), "charging", width: 620)
    }
    @Test func screenLinks() {
        picture(Form { ScreenLinksSection(refreshRate: "60 Hz now, up to 120 Hz") }.formStyle(.grouped), "screen-links", width: 620)
    }
    @Test func historyFrozen() {
        let store = HistoryStore()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<800 { store.add(HistorySample(time: start.addingTimeInterval(Double(i)), values: [.cpuPower: 6 + 4 * sin(Double(i) / 60)], estimated: [.cpuPower])) }
        let v = store.view(.cpuPower, .quarter, now: start.addingTimeInterval(800))
        picture(VStack { HistoryChart(view: v, lo: 0, hi: 20, color: Palette.cpu, hover: .constant(100)).frame(height: 130)
                         FrozenComparison(now: v, frozen: v, lo: 0, hi: 20, color: Palette.cpu)
                         HistoryTable(view: v) }.padding(), "history", width: 620)
    }
}

import PerfLimiterCore
enum ChargingFeatureSample { static let all = ChargingFeature.all(major: 27, minor: 0) }

@MainActor @Suite(.enabled(if: folder != nil)) struct ActivationPictures {
    @Test func card() {
        var c = LimitConfig(); c.linked = false; c.cpuLevel = 30; c.gpuLevel = 50
        let preview = CPULevelPreview(rule: c.cpuRule(level: 30), cores: 16)
        picture(ActivationCard(changes: ActivationPreview.changes(config: c, preview: preview, hasGPUCap: true), cancel: {}, proceed: {}).padding(), "activation", width: 360)
    }
}

@MainActor @Suite(.enabled(if: folder != nil)) struct OptimizePictures {
    @Test func decisionAndThresholds() {
        var state = PolicyState()
        let decision = Policy.evaluate(PolicyInput(time: 0, batteryPercent: 18, onAC: false, gpuSustained: true, allowed: [.gpuCap, .lowPowerMode]), state: &state)
        picture(Form { DecisionSection(decision: decision, ends: Date(timeIntervalSince1970: 1_800_000_000), undo: {})
                       ThresholdSections(thresholds: .constant(PolicyConfig())) }.formStyle(.grouped).frame(height: 620), "optimize", width: 700)
    }
}

private final class Choice { var tab = "limits"; var search = "" }
@MainActor @Suite(.enabled(if: folder != nil)) struct SidebarPictures {
    @Test func sidebar() {
        let c = Choice()
        picture(SettingsSidebar(selection: Binding(get: { c.tab }, set: { c.tab = $0 }), search: .constant("")).frame(height: 480), "sidebar", width: 200)
    }
}

@MainActor @Suite(.enabled(if: folder != nil)) struct OnboardingPictures {
    @Test func steps() {
        picture(VStack { ControlsStepCard(hasGPUCap: true, fans: 2, helperInstalled: false, install: {}, skip: {})
                         OptimizeStepCard(keepPreview: {}, disable: {}, skip: {}) }.padding(), "onboarding", width: 360)
    }
}

@MainActor @Suite(.enabled(if: folder != nil)) struct MemoryPictures {
    @Test func card() {
        let gib: UInt64 = 1_073_741_824, page: UInt64 = 16_384, perGiB = gib / page
        let m = MemoryBreakdown(internalPages: 20 * perGiB, purgeablePages: 2 * perGiB, wiredPages: 4 * perGiB, compressorPages: 3 * perGiB,
                                externalPages: 8 * perGiB, pageSize: page, totalBytes: 48 * gib)
        picture(MemoryCard(breakdown: m, swapGB: 0.4, peakGB: 31.2, rates: nil, top: [(name: "Exporter", bytes: 6 * gib), (name: "Browser", bytes: 3 * gib)]).padding(), "memory", width: 460)
    }
}

@MainActor @Suite(.enabled(if: folder != nil)) struct MenuBarPictures {
    @Test func stacked() {
        let i = MenuBarText.stackedImage(symbol: "gauge.with.dots.needle.67percent", top: "45", bottom: "100", bold: false, described: "CPU 45, GPU 100")
        picture(Image(nsImage: i).renderingMode(.template).foregroundStyle(.primary).padding(8), "menubar", width: 70)
    }
}

@MainActor @Suite(.enabled(if: folder != nil)) struct EverydayPictures {
    @Test func section() {
        let rows = PowerSettings(custom: "Battery Power:\n displaysleep 5\n womp 0\nAC Power:\n displaysleep 0\n womp 1\n").rows
        picture(Form { EverydaySettingsSection(rows: rows) }.formStyle(.grouped).frame(height: 340), "everyday", width: 620)
    }
}

private final class Chosen { var choice = PanelChoice() }
@MainActor @Suite(.enabled(if: folder != nil)) struct PanelChoicePictures {
    @Test func section() {
        let c = Chosen()
        picture(Form { PanelChoiceSection(choice: Binding(get: { c.choice }, set: { c.choice = $0 })) }.formStyle(.grouped).frame(height: 440), "panelchoice", width: 620)
    }
}

@MainActor @Suite(.enabled(if: folder != nil)) struct BusyPictures {
    @Test func card() {
        let a = WhatIsBusy.answer(apps: [.init(name: "Exporter", cores: 5.4, bytes: 1, limitable: true)], logicalCPUs: 16, gpuUsage: 0.8, memoryPressure: 1)
        picture(WhatIsBusyCard(answer: a, explain: true, understood: {}, tryIt: {}).padding(), "busy", width: 360)
    }
}

@MainActor @Suite(.enabled(if: folder != nil)) struct TrialPictures {
    @Test func outcome() {
        var time = 0.0
        let m = TrialModel(hands: .init(set: { _ in }, restore: {}, now: { time }, date: { Date(timeIntervalSince1970: time) },
            conditions: { ComparisonConditions(onAC: true, lowPowerMode: false, hot: false, system: "A") },
            power: { from, to in (1...20).map { TaskTrial.TracePoint(at: Double($0) * to.timeIntervalSince(from) / 20, watts: (time < 1 ? 0 : 30) + Double($0 % 5), seconds: to.timeIntervalSince(from) / 20) } }))
        m.begin()
        while let with = m.trial?.wantsSetting { m.start(); time += with ? 125 : 100; m.finishRun() }
        picture(Form { TrialSection(trials: m, unavailable: nil) { _ in } }.formStyle(.grouped), "trial", width: 560)
    }
}

@MainActor @Suite(.enabled(if: folder != nil)) struct ProfilePictures {
    @Test func page() {
        var levels = Levels(on: false, cpu: 100, gpu: 100)
        var s = ProfileSettings(); s.profiles[1].onAC = false; s.profiles[0].window = TimeWindow(start: 1320, end: 420, days: [2, 3])
        let m = ProfilesModel(settings: s, hands: .init(levels: { levels }, apply: { levels = $0 },
            context: { ProfileContext(onAC: true, minute: 600, weekday: 2) }, blocked: { nil }, save: { _ in },
            readBack: { "GPU power limit read back: 41 W, Low Power Mode off. Frame times unavailable: macOS does not give another app’s." }, now: { 0 }))
        m.choose(m.settings.profiles[0]); m.tick()
        picture(ProfilesPage(profiles: m), "profiles", width: 560)
        picture(ProfileMenu(profiles: m).padding(), "profilemenu", width: 300)
    }
}

@MainActor @Suite(.enabled(if: folder != nil)) struct CatalogPictures {
    @Test func rows() {
        picture(VStack(alignment: .leading, spacing: 12) {
            ForEach(ControlCatalog.entries.prefix(2)) { ControlEntryRow(entry: $0, fields: []) }
        }.padding(), "catalog", width: 560)
    }
}

/// The largest text size, on the views a test can build without the app.
@MainActor @Suite(.enabled(if: folder != nil)) struct LargestTextPictures {
    @Test func pages() {
        var levels = Levels(on: false, cpu: 100, gpu: 100)
        let m = ProfilesModel(settings: ProfileSettings(), hands: .init(levels: { levels }, apply: { levels = $0 },
            context: { ProfileContext(onAC: true, minute: 600, weekday: 2) }, blocked: { nil }, save: { _ in }, readBack: { "" }, now: { 0 }))
        picture(ProfilesPage(profiles: m).environment(\.textScale, TextSize.largest.scale), "profiles-200", width: 900 * 1.4 - 220)
        let a = WhatIsBusy.answer(apps: [.init(name: "Exporter", cores: 5.4, bytes: 1, limitable: true)], logicalCPUs: 16, gpuUsage: 0.8, memoryPressure: 1)
        picture(WhatIsBusyCard(answer: a, explain: true, understood: {}, tryIt: {}).padding().environment(\.textScale, 2), "busy-200", width: 720)
        picture(VStack(alignment: .leading) { ControlEntryRow(entry: ControlCatalog.entries[0], fields: []) }.padding().environment(\.textScale, 2), "catalog-200", width: 720)
    }
}

@MainActor @Suite(.enabled(if: folder != nil)) struct CPUPreviewPictures {
    @Test func rows() {
        let at = { (level: Int) in CPULevelPreview(rule: CPULevelRule(level: level, timeBudgetOn: true, lowPowerAtOrBelow: 50, backgroundAtOrBelow: 30), cores: 16, lowPowerAvailable: true) }
        picture(VStack(alignment: .leading, spacing: 12) { CPUPreviewRows(preview: at(80), limitsOn: false); CPUPreviewRows(preview: at(20), limitsOn: true) }.padding(), "m03-rows", width: 340)
    }
}

/// The cards of the panel in the look from before, at rest, and leaning to the pointer.
@MainActor @Suite(.enabled(if: folder != nil)) struct FeelPictures {
    @Test func cards() {
        let wave = (0..<90).map { 0.4 + 0.3 * sin(Double($0) / 9) }
        let cards = { VStack(spacing: 10) {
            MetricCard(title: "CPU", symbol: "cpu", color: Palette.cpu, ink: Ink.cpu, usage: 0.42, history: wave, power: "6.1 W", footnote: "P 3.2 GHz · E 1.1 GHz · 16 cores")
            MetricCard(title: "GPU", symbol: "square.stack.3d.up.fill", color: Palette.gpu, ink: Ink.gpu, usage: 0.8, history: wave.reversed(), power: "21 W", footnote: "1.3 GHz", readOnly: true)
            Card { LevelSlider(title: "CPU", symbol: "cpu", color: Palette.cpu, ink: Ink.cpu, value: 60, subtitle: "Example", enabled: true, onChange: { _ in }) }
            Card { VStack(alignment: .leading) { MechanismRow(m: MechanismStatus(id: "x", title: "GPU power cap", kind: .real, available: true, active: true, detail: "Example."))
                                                 MechanismRow(m: MechanismStatus(id: "y", title: "CPU time budget", kind: .approximate, available: true, active: false, detail: "Example.")) } }
            HStack { Button { } label: { Label("Bubble", systemImage: "sparkles") }.bubbleButton(before: .borderless)
                     Button("Tinted") { }.bubbleButton(tint: Palette.limited, before: .borderless) }
        }.padding(14) }
        for dark in [true, false] {
            let tone = dark ? "dark" : "light"
            picture(cards(), "feel-off-\(tone)", width: 360, dark: dark)
            picture(cards().environment(\.feelLook, true).environment(\.feelLevel, .full), "feel-rest-\(tone)", width: 360, dark: dark)
            for (name, x) in [("left", -1.0), ("right", 1.0)] {
                picture(cards().environment(\.feelLook, true).environment(\.feelLevel, .full), "feel-\(name)-\(tone)", width: 360, dark: dark, pointer: PointerPlace(x: x, y: -0.6, inside: true))
            }
        }
    }
}
