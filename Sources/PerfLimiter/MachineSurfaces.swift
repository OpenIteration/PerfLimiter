// MachineSurfaces.swift — what the parts of the computer on the Hardware page are made of: materials, the pictures on
// them and the room they reflect. All of it is painted here from numbers; no file and no picture from elsewhere.
// Nothing in here is given a reading, so no colour can stand for a temperature.
import AppKit
import SceneKit

/// The same numbers every time, so that the picture is the same every time.
struct Dice {
    private var s: UInt64
    init(_ seed: UInt64) { s = seed }
    mutating func roll() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 33) / Double(1 << 31) }
    mutating func roll(_ a: Double, _ b: Double) -> Double { a + (b - a) * roll() }
    mutating func pick(_ n: Int) -> Int { min(n - 1, Int(roll() * Double(n))) }
}

enum Paint {
    static func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    static let teal = rgb(0.055, 0.235, 0.245), copper = rgb(0.93, 0.56, 0.36), amber = rgb(0.98, 0.72, 0.42)

    static func image(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage? {
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        draw(c)
        return c.makeImage()
    }
    static func glow(_ c: CGContext, _ at: CGPoint, _ rx: Double, _ ry: Double, _ color: CGColor) {
        guard let clear = color.copy(alpha: 0), let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [color, color, clear] as CFArray, locations: [0, 0.45, 1]) else { return }
        c.saveGState(); c.translateBy(x: at.x, y: at.y); c.scaleBy(x: rx, y: ry)
        c.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
        c.restoreGState()
    }

    /// The studio around the computer, wrapped into one picture: a large warm window in the upper left, a narrow cool one
    /// at the right for the edges, and a dark floor.
    static func room(dark: Bool) -> CGImage? {
        image(1024, 512) { c in
            let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [rgb(0.42, 0.45, 0.45), rgb(0.26, 0.31, 0.32), rgb(0.08, 0.10, 0.105)] as CFArray, locations: [0, 0.5, 1])!
            c.drawLinearGradient(sky, start: CGPoint(x: 0, y: 512), end: .zero, options: [])
            for wrap in [-1024.0, 0, 1024] {
                glow(c, CGPoint(x: 330 + wrap, y: 400), 190, 100, rgb(1, 0.93, 0.80, 0.95))
                c.setFillColor(rgb(1, 0.96, 0.88)); c.fill(CGRect(x: 245 + wrap, y: 370, width: 170, height: 74))
                c.setFillColor(rgb(0.78, 0.95, 1)); c.fill(CGRect(x: 742 + wrap, y: 268, width: 26, height: 170))
                glow(c, CGPoint(x: 755 + wrap, y: 340), 80, 130, rgb(0.55, 0.80, 0.86, 0.55))
                c.setFillColor(rgb(1, 0.80, 0.60, 0.8)); c.fill(CGRect(x: 520 + wrap, y: 286, width: 120, height: 10))
            }
            c.setFillColor(rgb(1, 0.97, 0.92, 0.85)); c.fill(CGRect(x: 0, y: 482, width: 1024, height: 12))
        }
    }

    /// Behind the computer: darker or lighter toward the edges, a little warm where the light comes from.
    static func backdrop(dark: Bool) -> CGImage? {
        image(1024, 640) { c in
            let colors = dark ? [rgb(0.075, 0.115, 0.120), rgb(0.030, 0.050, 0.054)] : [rgb(0.800, 0.795, 0.770), rgb(0.690, 0.715, 0.708)]
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: [0, 1])!
            c.drawLinearGradient(g, start: CGPoint(x: 0, y: 640), end: CGPoint(x: 600, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            glow(c, CGPoint(x: 260, y: 560), 640, 420, dark ? rgb(0.42, 0.30, 0.19, 0.30) : rgb(0.93, 0.885, 0.81, 0.55))
            glow(c, CGPoint(x: 560, y: 210), 560, 260, dark ? rgb(0.15, 0.27, 0.28, 0.70) : rgb(0.90, 0.905, 0.89, 0.55))
            guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return }
            var d = Dice(3)                                    // one step of grain, or the long gradients show bands
            for y in 0..<640 { for x in 0..<1024 { let i = y * c.bytesPerRow + x * 4, v = d.pick(3) - 1; for k in 0..<3 { p[i + k] = UInt8(clamping: Int(p[i + k]) + v) } } }
        }
    }

    /// The soft shadow on the table, painted because a shadow this wide would cost a much larger shadow map.
    static func contact() -> CGImage? {
        image(256, 256) { c in
            for (r, a) in [(126.0, 0.20), (112, 0.24), (98, 0.30)] { glow(c, CGPoint(x: 128, y: 128), r, r, rgb(0, 0.02, 0.025, a)) }
        }
    }

    /// Fine grain for rough metal: grey is the roughness.
    static func grain(_ middle: Double, _ spread: Double, brushed: Bool) -> CGImage? {
        var d = Dice(11)
        return image(512, 512) { c in
            c.setFillColor(rgb(middle, middle, middle)); c.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
            for i in 0..<(brushed ? 1500 : 9000) {
                let v = middle + d.roll(-spread, spread)
                c.setFillColor(rgb(v, v, v, 0.55))
                if brushed { c.fill(CGRect(x: d.roll(-200, 512), y: Double(i % 512), width: d.roll(90, 420), height: 1)) }
                else { c.fill(CGRect(x: d.roll(0, 512), y: d.roll(0, 512), width: d.roll(1, 3), height: d.roll(1, 3))) }
            }
        }
    }

    /// The board: lacquer, copper traces that turn by 45 degrees, vias and the outlines of small parts. `metal` paints the
    /// same drawing in black and white, for what shines.
    static func board(metal: Bool, width: Int, height: Int) -> CGImage? {
        var d = Dice(42)
        let w = Double(width), h = Double(height)
        return image(width, height) { c in
            c.setFillColor(metal ? rgb(0, 0, 0) : rgb(0.018, 0.115, 0.122)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            if !metal {     // the copper layer below shows through the lacquer
                for _ in 0..<26 {
                    c.setFillColor(rgb(0.03, 0.175, 0.18, 0.55))
                    c.addPath(CGPath(roundedRect: CGRect(x: d.roll(-50, w), y: d.roll(-50, h), width: d.roll(60, 260), height: d.roll(40, 170)), cornerWidth: 10, cornerHeight: 10, transform: nil)); c.fillPath()
                }
            } else { for _ in 0..<26 * 4 { _ = d.roll() } }
            c.setLineCap(.round); c.setLineJoin(.round)
            // Bundles of parallel traces, as on a real board, not single stray lines.
            for _ in 0..<34 {
                let n = 3 + d.pick(7), step = 7.0, thick = d.roll() < 0.2 ? 3.4 : 1.9
                var x = (d.roll(0, w) / 8).rounded() * 8, y = (d.roll(0, h) / 8).rounded() * 8
                var turn = Double(d.pick(4)) * .pi / 2
                var points = [CGPoint(x: x, y: y)], angles = [turn]
                for _ in 0..<(2 + d.pick(3)) {
                    let long = d.roll(50, 210)
                    x += cos(turn) * long; y += sin(turn) * long; points.append(CGPoint(x: x, y: y)); angles.append(turn)
                    turn += (d.roll() < 0.5 ? 1 : -1) * .pi / 4
                }
                c.setStrokeColor(metal ? rgb(0.30, 0.30, 0.30) : rgb(0.20, 0.33, 0.28, 0.80)); c.setFillColor(metal ? rgb(1, 1, 1) : rgb(0.86, 0.60, 0.38)); c.setLineWidth(thick)
                for k in 0..<n {
                    let off = Double(k) * step
                    let moved = points.enumerated().map { i, p -> CGPoint in
                        let a = angles[min(i + 1, angles.count - 1)], b = angles[i == 0 ? min(1, angles.count - 1) : i], m = (a + b) / 2, s = 1 / max(0.5, cos((a - b) / 2))
                        return CGPoint(x: p.x - sin(m) * off * s, y: p.y + cos(m) * off * s)
                    }
                    c.addLines(between: moved); c.strokePath()
                    for p in [moved.first!, moved.last!] { c.fillEllipse(in: CGRect(x: p.x - 3.6, y: p.y - 3.6, width: 7.2, height: 7.2)) }
                }
            }
            for _ in 0..<150 {      // vias
                let p = CGPoint(x: (d.roll(0, w) / 12).rounded() * 12, y: (d.roll(0, h) / 12).rounded() * 12)
                c.setFillColor(metal ? rgb(1, 1, 1) : rgb(0.80, 0.52, 0.33)); c.fillEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
                c.setFillColor(rgb(0, 0.03, 0.03)); c.fillEllipse(in: CGRect(x: p.x - 1.2, y: p.y - 1.2, width: 2.4, height: 2.4))
            }
        }
    }

    enum Block { case cpu, gpu, neural, media, memory }
    /// An invented floor plan for one area of the chip: the CPU as a few large cores, the GPU as many equal ones, and so on.
    /// The number of blocks is no figure.
    static func die(_ kind: Block, width: Int, height: Int) -> CGImage? {
        var d = Dice(UInt64(7 + width))
        let w = Double(width), h = Double(height)
        let ground: CGColor, line: CGColor, tones: [(Double, Double, Double)], columns: Int, rows: Int
        switch kind {
        case .gpu: (ground, line, tones, columns, rows) = (rgb(0.035, 0.20, 0.205), copper, [(0.10, 0.42, 0.42), (0.08, 0.36, 0.38), (0.12, 0.47, 0.45)], 4, 7)
        case .cpu: (ground, line, tones, columns, rows) = (rgb(0.16, 0.075, 0.045), amber, [(0.56, 0.31, 0.18), (0.52, 0.285, 0.165), (0.60, 0.34, 0.20)], 2, 3)
        case .neural: (ground, line, tones, columns, rows) = (rgb(0.045, 0.16, 0.20), amber, [(0.16, 0.45, 0.50), (0.13, 0.39, 0.46)], 8, 3)
        case .media: (ground, line, tones, columns, rows) = (rgb(0.10, 0.12, 0.125), amber, [(0.36, 0.42, 0.43), (0.30, 0.36, 0.37)], 3, 1)
        case .memory: (ground, line, tones, columns, rows) = (rgb(0.045, 0.055, 0.06), copper, [(0.085, 0.10, 0.105), (0.095, 0.11, 0.115)], 1, 2)
        }
        return image(width, height) { c in
            c.setFillColor(ground); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let edge = 0.055 * min(w, h), gap = 0.028 * min(w, h)
            let bw = (w - 2 * edge + gap) / Double(columns), bh = (h - 2 * edge + gap) / Double(rows)
            for r in 0..<rows { for k in 0..<columns {
                let box = CGRect(x: edge + Double(k) * bw, y: edge + Double(r) * bh, width: bw - gap, height: bh - gap), t = tones[d.pick(tones.count)]
                c.saveGState(); c.addPath(CGPath(roundedRect: box, cornerWidth: 5, cornerHeight: 5, transform: nil)); c.clip()
                c.setFillColor(rgb(t.0, t.1, t.2)); c.fill(box)
                if kind != .memory {
                    // Inside a block: equal rows of cells, a few of them joined, and a brighter spine.
                    let high = box.height / max(3, (box.height / 13).rounded()), wide = box.width / max(3, (box.width / 15).rounded())
                    var y = box.minY
                    while y < box.maxY - 1 {
                        var x = box.minX
                        while x < box.maxX - 1 {
                            let n = d.roll() < 0.10 ? 2.0 : 1, f = d.roll(0.88, 1.09)
                            c.setFillColor(rgb(min(1, t.0 * f), min(1, t.1 * f), min(1, t.2 * f))); c.fill(CGRect(x: x + 1, y: y + 1, width: wide * n - 2, height: high - 2)); x += wide * n
                        }
                        y += high
                    }
                    c.setFillColor(line.copy(alpha: 0.55)!)
                    if box.height > box.width { c.fill(CGRect(x: box.midX - 1.2, y: box.minY + 6, width: 2.4, height: box.height - 12)) } else { c.fill(CGRect(x: box.minX + 6, y: box.midY - 1.2, width: box.width - 12, height: 2.4)) }
                } else {
                    c.setStrokeColor(line.copy(alpha: 0.35)!); c.setLineWidth(1.5); c.stroke(box.insetBy(dx: 9, dy: 9))
                    c.setFillColor(line.copy(alpha: 0.8)!); c.fillEllipse(in: CGRect(x: box.minX + 17, y: box.maxY - 27, width: 9, height: 9))
                }
                c.restoreGState()
            } }
            c.setStrokeColor(line.copy(alpha: 0.75)!); c.setLineWidth(3); c.stroke(CGRect(x: 2, y: 2, width: w - 4, height: h - 4))
        }
    }

    /// The wrap of a battery cell: brushed foil, a printed frame and the two poles.
    static func cell() -> CGImage? {
        var d = Dice(21)
        return image(384, 416) { c in
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [rgb(0.215, 0.265, 0.270), rgb(0.120, 0.152, 0.158), rgb(0.175, 0.217, 0.222)] as CFArray, locations: [0, 0.55, 1])!
            c.drawLinearGradient(g, start: CGPoint(x: 0, y: 416), end: CGPoint(x: 384, y: 0), options: [])
            for y in 0..<416 { let v = d.roll() < 0.5 ? 1.0 : 0; c.setFillColor(rgb(v, v, v, d.roll(0, 0.035))); c.fill(CGRect(x: 0, y: y, width: 384, height: 1)) }
            c.setStrokeColor(rgb(0.62, 0.70, 0.70, 0.55)); c.setLineWidth(4); c.setLineCap(.round)
            c.addLines(between: [CGPoint(x: 40, y: 372), CGPoint(x: 64, y: 372)]); c.addLines(between: [CGPoint(x: 52, y: 360), CGPoint(x: 52, y: 384)])
            c.addLines(between: [CGPoint(x: 320, y: 372), CGPoint(x: 344, y: 372)]); c.strokePath()
            // A copper band across the foot of the wrap.
            c.setFillColor(rgb(0.72, 0.42, 0.27, 0.85)); c.fill(CGRect(x: 0, y: 34, width: 384, height: 5))
            c.setFillColor(rgb(0.72, 0.42, 0.27, 0.30)); c.fill(CGRect(x: 0, y: 24, width: 384, height: 3))
        }
    }

    /// What the screen shows: hills before an evening sky. No window, no reading.
    static func screen() -> CGImage? {
        image(1024, 640) { c in
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let sky = CGGradient(colorsSpace: space, colors: [rgb(0.02, 0.09, 0.11), rgb(0.05, 0.24, 0.26), rgb(0.80, 0.50, 0.32), rgb(0.98, 0.78, 0.52)] as CFArray, locations: [0, 0.48, 0.85, 1])!
            c.drawLinearGradient(sky, start: CGPoint(x: 0, y: 640), end: CGPoint(x: 0, y: 235), options: [.drawsAfterEndLocation])
            glow(c, CGPoint(x: 330, y: 318), 150, 150, rgb(1, 0.90, 0.70, 0.85))
            let hills: [(Double, Double, Double, CGColor)] = [(300, 34, 0.0068, rgb(0.42, 0.33, 0.27)), (252, 44, 0.0053, rgb(0.13, 0.30, 0.30)), (190, 52, 0.0044, rgb(0.06, 0.21, 0.22)), (116, 56, 0.0036, rgb(0.025, 0.125, 0.135)), (44, 40, 0.0050, rgb(0.012, 0.065, 0.072))]
            for (i, r) in hills.enumerated() {
                let p = CGMutablePath(); p.move(to: .zero)
                for x in stride(from: 0.0, through: 1024, by: 8) { p.addLine(to: CGPoint(x: x, y: r.0 + r.1 * sin(x * r.2 + Double(i) * 1.7) + r.1 * 0.35 * sin(x * r.2 * 2.3 + Double(i)))) }
                p.addLine(to: CGPoint(x: 1024, y: 0)); p.closeSubpath()
                c.setFillColor(r.3); c.addPath(p); c.fillPath()
            }
            // The room in the glass: one broad, faint slant of light.
            c.saveGState()
            c.move(to: CGPoint(x: 560, y: 640)); c.addLine(to: CGPoint(x: 1024, y: 640)); c.addLine(to: CGPoint(x: 1024, y: 330)); c.addLine(to: CGPoint(x: 800, y: 0)); c.addLine(to: CGPoint(x: 330, y: 0)); c.closePath(); c.clip()
            let sheen = CGGradient(colorsSpace: space, colors: [rgb(1, 1, 1, 0.09), rgb(1, 1, 1, 0.0)] as CFArray, locations: [0, 1])!
            c.drawLinearGradient(sheen, start: CGPoint(x: 760, y: 640), end: CGPoint(x: 640, y: 60), options: [])
            c.restoreGState()
        }
    }
}

/// The materials, made once for each picture and gone with it.
@MainActor final class MachineSurfaces {
    static func metal(_ r: Double, _ g: Double, _ b: Double, rough: Double, metalness: Double = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = Paint.rgb(r, g, b); m.metalness.contents = metalness; m.roughness.contents = rough
        return m
    }
    let shell: SCNMaterial = {
        let m = metal(0.125, 0.43, 0.43, rough: 0.4, metalness: 0.9)
        m.roughness.contents = Paint.grain(0.44, 0.10, brushed: false)
        for p in [m.roughness] { p.wrapS = .repeat; p.wrapT = .repeat; p.contentsTransform = SCNMatrix4MakeScale(0.35, 0.35, 1); p.mipFilter = .linear }
        return m
    }()
    /// The same metal for upright faces, where the grain would be drawn out into stripes.
    let wall = metal(0.125, 0.43, 0.43, rough: 0.44, metalness: 0.9)
    /// The edges of the case, cut bright after the colour was put on: a thin line of light all the way around.
    let cut = metal(0.46, 0.80, 0.78, rough: 0.16)
    let hinge = metal(0.20, 0.25, 0.255, rough: 0.42)
    let inside = metal(0.075, 0.175, 0.18, rough: 0.6, metalness: 0.7)
    let copper = metal(0.93, 0.52, 0.31, rough: 0.30)
    let dullCopper = metal(0.80, 0.44, 0.27, rough: 0.46)
    let steel = metal(0.62, 0.66, 0.66, rough: 0.34)
    let dark = metal(0.025, 0.032, 0.034, rough: 0.48, metalness: 0.15)
    let ring = metal(0.085, 0.115, 0.12, rough: 0.36, metalness: 0.9)
    let blade = metal(0.34, 0.45, 0.45, rough: 0.38, metalness: 0.75)
    let tip = metal(0.80, 0.88, 0.87, rough: 0.28)
    let cell = metal(0.10, 0.125, 0.13, rough: 0.34, metalness: 0.7)
    /// Black at every angle: the window in the room would turn it grey.
    let glass: SCNMaterial = { let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = Paint.rgb(0.010, 0.014, 0.016); return m }()
    let carrier = metal(0.045, 0.19, 0.17, rough: 0.5, metalness: 0.1)

    /// `glossy`: under a thin clear layer that has its own, sharper reflection.
    func painted(_ image: CGImage?, rough: Double, metalness: Double, glossy: Double = 0) -> SCNMaterial {
        let m = Self.metal(1, 1, 1, rough: rough, metalness: metalness)
        if glossy > 0 { m.clearCoat.contents = glossy; m.clearCoatRoughness.contents = 0.08 }
        m.diffuse.contents = image; m.diffuse.mipFilter = .linear; m.diffuse.maxAnisotropy = 8
        return m
    }
    /// Lit by itself, for the marks around a chosen part.
    func light(_ color: CGColor, _ strength: Double = 1) -> SCNMaterial {
        let m = SCNMaterial(); m.lightingModel = .constant
        m.diffuse.contents = color; m.diffuse.intensity = strength
        m.writesToDepthBuffer = false
        return m
    }
}
