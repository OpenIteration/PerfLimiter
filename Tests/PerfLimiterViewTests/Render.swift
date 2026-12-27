// Draws a view into a bitmap in a window that is never put on screen. With PERFLIMITER_RENDER_DIR
// set, the picture is also written there.
import SwiftUI
import AppKit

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
