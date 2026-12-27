// Draws a view into a bitmap in a window that is never put on screen, and lets such a view move on. With
// PERFLIMITER_RENDER_DIR set, the picture is also written there.
import Testing
import SwiftUI
import AppKit
@testable import PerfLimiter

/// Lets time pass for a view in a window that is not on screen. macOS need not lay such a window out, nor ask it for the
/// next picture of a movement: a build machine did not always do it. So the view is laid out here, again and again.
@MainActor func pass(_ seconds: Double, for view: NSView) {
    // Not the picture of the computer itself: it would draw a frame for every layout asked for.
    func lay() { if !(view is MachineCanvas) { view.needsLayout = true }; view.layoutSubtreeIfNeeded() }
    let end = Date().addingTimeInterval(seconds)
    repeat {
        lay()
        RunLoop.current.run(until: min(end, Date().addingTimeInterval(0.02)))
    } while Date() < end
    lay()
}
/// An empty picture with this many dots to a point, for `cacheDisplay`, not as many as the screen of this Mac has.
@MainActor func paper(_ size: CGSize, scale: Int) -> NSBitmapImageRep? {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    rep?.size = size
    return rep
}
/// Waits for something to happen, however slow the machine is, and says whether it did. Between two looks the main
/// thread is really let go of, so that what was put off can run. Gives up after `most` seconds and two hundred looks.
@discardableResult @MainActor func until(_ view: NSView, most: Double = 20, _ what: @MainActor () throws -> Bool) async rethrows -> Bool {
    let end = Date().addingTimeInterval(most)
    var looks = 0
    while true {
        pass(0.02, for: view)
        if try what() { return true }
        looks += 1
        if looks >= 200, Date() > end { return false }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
}
/// The same as a check, with the words for the case that it never happens.
@MainActor func comes(_ view: NSView, _ words: Comment, at place: SourceLocation = #_sourceLocation, _ what: @MainActor () throws -> Bool) async rethrows {
    let came = try await until(view, what)
    if !came { Issue.record(words, sourceLocation: place) }
}
/// The picture once nothing in it has changed for half a second and ten looks. It fails if there is never such a time.
@MainActor func atRest(_ view: NSView, at place: SourceLocation = #_sourceLocation, _ picture: @MainActor () -> Data) async throws -> Data {
    var last = picture(), since = Date(), same = 0
    let calm = await until(view) {
        let now = picture()
        if now == last { same += 1 } else { last = now; since = Date(); same = 0 }
        return same >= 10 && Date().timeIntervalSince(since) >= 0.5
    }
    try #require(calm, "it never came to rest", sourceLocation: place)
    return last
}
/// The number of frames a view has drawn, once it draws no more. SceneKit draws on a thread of its own: a frame it had
/// begun is still counted after the view was hidden.
@MainActor func framesAtRest(_ canvas: MachineCanvas, at place: SourceLocation = #_sourceLocation) async throws -> Int {
    _ = try await atRest(canvas, at: place) { Data("\(canvas.frames.value)".utf8) }
    return canvas.frames.value
}

@MainActor func render<V: View>(_ view: V, width: CGFloat, name: String, dark: Bool = true) -> CGSize {
    _ = NSApplication.shared
    let framed = view.padding(16).frame(width: width).fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light)
    let host = NSHostingView(rootView: framed)
    host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let size = host.fittingSize
    host.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = host.appearance
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    host.layoutSubtreeIfNeeded()
    if let dir = ProcessInfo.processInfo.environment["PERFLIMITER_RENDER_DIR"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
        host.cacheDisplay(in: host.bounds, to: rep)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }
    return size
}
