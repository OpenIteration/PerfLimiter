// Draws the app icon from the layers in ../Icon. Nothing is shown on screen.
//   swift make-icon.swift out.png            the framed 1024 px icon the app is built with
//   swift make-icon.swift --renders folder   the icon and the menu-bar template at 16…1024 px, 1x and 2x
import AppKit

let layers = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Icon").standardized
func layer(_ name: String) -> NSImage {
    guard let i = NSImage(contentsOf: layers.appendingPathComponent(name)) else { fatalError("cannot read Icon/\(name)") }
    return i
}

/// A PNG of exactly `pixels` square.
func png(_ pixels: Int, _ draw: (CGFloat) -> Void) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(CGFloat(pixels))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let appLayers = ["1-background.svg", "2-track.svg", "3-level.svg", "4-needle.svg"].map(layer)
/// The layers inside macOS's rounded square, with the margin an .icns carries itself.
func framed(_ pixels: Int) -> Data {
    png(pixels) { side in
        let k = side / 1024
        NSBezierPath(roundedRect: NSRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k), xRadius: 185 * k, yRadius: 185 * k).addClip()
        for l in appLayers { l.draw(in: NSRect(x: 0, y: 0, width: side, height: side)) }
    }
}

let args = Array(CommandLine.arguments.dropFirst())
if args.count == 2, args[0] == "--renders" {
    let out = URL(fileURLWithPath: args[1])
    try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let template = layer("menubar-template.svg")
    for points in [16, 32, 64, 128, 256, 512, 1024] {
        for scale in [1, 2] {
            let name = "\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
            try! framed(points * scale).write(to: out.appendingPathComponent("icon_" + name))
            try! png(points * scale) { template.draw(in: NSRect(x: 0, y: 0, width: $0, height: $0)) }.write(to: out.appendingPathComponent("menubar_" + name))
        }
    }
} else if args.count == 1 {
    try! framed(1024).write(to: URL(fileURLWithPath: args[0]))
} else {
    fputs("usage: make-icon.swift out.png | make-icon.swift --renders folder\n", stderr)
    exit(2)
}
