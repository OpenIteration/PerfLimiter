// MachineScene.swift — the computer on the Hardware page, built in code from the places in MachineLayout: a case that is
// cut open, the board, the chip with its areas, fans, battery and screen. Everything is original geometry.
//
// It is handed a shape, a chosen part and a camera, and never a reading: a fan does not turn and nothing gets redder,
// because either would look like a measurement. It draws nothing by itself; the view that shows it does (MachineView).
import AppKit
import SceneKit
import PerfLimiterCore

@MainActor final class MachineScene {
    let scene = SCNScene()
    let layout: MachineLayout
    let cameraNode = SCNNode()
    private let targetNode = SCNNode(), yawNode = SCNNode(), pitchNode = SCNNode()
    private let surfaces = MachineSurfaces()
    private var parts: [MachinePart: SCNNode] = [:]
    private var marks: [MachinePart: SCNNode] = [:]
    private(set) var chosen: MachinePart?

    init(_ layout: MachineLayout, dark: Bool) {
        self.layout = layout
        light(dark: dark)
        table(dark: dark)
        if layout.shape.form == .laptop { laptopCase() } else { desktopCase() }
        board()
        chip()
        for p in layout.places {
            switch p.part {
            case .fan: fan(p)
            case .battery: battery(p)
            case .display: display(p)
            case .power: power(p)
            default: break
            }
        }
        cooling()
        for p in layout.places where p.part != .display { mark(p) }
        scene.rootNode.addChildNode(targetNode)
        targetNode.addChildNode(yawNode); yawNode.addChildNode(pitchNode); pitchNode.addChildNode(cameraNode)
        let c = SCNCamera()
        c.fieldOfView = MachineCamera.fieldOfView; c.projectionDirection = .vertical
        c.zNear = 1; c.zFar = 90
        c.wantsHDR = true; c.wantsExposureAdaptation = false; c.exposureOffset = 0.35; c.averageGray = 0.18; c.whitePoint = 1.15
        c.bloomIntensity = 0.12; c.bloomThreshold = 1.0; c.bloomBlurRadius = 6
        c.screenSpaceAmbientOcclusionIntensity = 1.5; c.screenSpaceAmbientOcclusionRadius = 0.55; c.screenSpaceAmbientOcclusionNormalThreshold = 0.25
        c.screenSpaceAmbientOcclusionDepthThreshold = 0.2; c.screenSpaceAmbientOcclusionBias = 0.10
        cameraNode.camera = c
        look(.overview(layout), chosen: nil)
    }

    // MARK: what changes

    /// The only two things that ever move. Called inside a transaction it glides, from wherever the picture is just now.
    func look(_ v: MachineCamera, chosen part: MachinePart?) {
        targetNode.position = SCNVector3(v.target.x, v.target.y, v.target.z)
        yawNode.eulerAngles.y = v.yaw * .pi / 180
        pitchNode.eulerAngles.x = -v.pitch * .pi / 180
        cameraNode.position.z = v.distance
        for (p, node) in parts { node.position.y = p == part ? layout.place(p)?.lift ?? 0 : 0 }
        for (p, node) in marks { node.opacity = p == part ? 1 : 0 }
        chosen = part
    }
    func height(of part: MachinePart, shown: Bool = false) -> Double? { parts[part].map { Double((shown ? $0.presentation : $0).position.y) } }
    /// The part a node in the scene belongs to.
    static func part(of node: SCNNode?) -> MachinePart? {
        var n = node
        while let x = n { if let name = x.name, let p = MachinePart(id: name) { return p }; n = x.parent }
        return nil
    }
    var triangles: Int {
        var n = 0
        scene.rootNode.enumerateHierarchy { node, _ in n += node.geometry?.elements.reduce(0) { $0 + $1.primitiveCount } ?? 0 }
        return n
    }

    // MARK: the room

    private func light(dark: Bool) {
        scene.lightingEnvironment.contents = Paint.room(dark: dark)
        scene.lightingEnvironment.intensity = dark ? 2.3 : 2.6
        scene.background.contents = Paint.backdrop(dark: dark)
        let key = SCNLight()                                   // warm, from the upper left, a little in front
        key.type = .directional; key.color = Paint.rgb(1, 0.90, 0.76); key.intensity = dark ? 2100 : 2300
        key.castsShadow = true; key.shadowMode = .forward; key.shadowMapSize = CGSize(width: 2048, height: 2048)
        key.shadowSampleCount = 32; key.shadowRadius = 16; key.shadowColor = Paint.rgb(0, 0.02, 0.03, dark ? 0.62 : 0.42)
        key.automaticallyAdjustsShadowProjection = false; key.orthographicScale = 13; key.zNear = 2; key.zFar = 60; key.shadowBias = 12
        let k = SCNNode(); k.light = key; k.position = SCNVector3(-15, 24, 11); k.look(at: SCNVector3(0, 0, -1.5))
        scene.rootNode.addChildNode(k)
        let rim = SCNLight()                                   // cool and weak, from behind on the right: only for the edges
        rim.type = .directional; rim.color = Paint.rgb(0.62, 0.88, 0.95); rim.intensity = dark ? 420 : 300
        let r = SCNNode(); r.light = rim; r.position = SCNVector3(14, 9, -16); r.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(r)
    }

    private func table(dark: Bool) {
        let e = layout.enclosure
        let plane = SCNPlane(width: e.x * 1.65, height: e.z * 1.75)
        let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = Paint.contact(); m.blendMode = .alpha; m.writesToDepthBuffer = false
        m.transparency = dark ? 1 : 0.62
        plane.firstMaterial = m
        let n = SCNNode(geometry: plane)
        n.eulerAngles.x = -.pi / 2; n.position = SCNVector3(0.5, -0.32, 0.25); n.castsShadow = false; n.renderingOrder = -1
        scene.rootNode.addChildNode(n)
        // The shadow the lamp itself throws, on an otherwise invisible table.
        let ground = SCNPlane(width: 60, height: 60), g = SCNMaterial(); g.lightingModel = .shadowOnly; ground.firstMaterial = g
        let t = SCNNode(geometry: ground); t.eulerAngles.x = -.pi / 2; t.position.y = -0.34; t.castsShadow = false; t.renderingOrder = -2
        scene.rootNode.addChildNode(t)
    }

    // MARK: shapes

    /// A flat shape seen from above, pulled up from `y`.
    private func slab(_ path: NSBezierPath, y: Double, height: Double, edge: Double, _ top: SCNMaterial, side: SCNMaterial? = nil, cut: SCNMaterial? = nil) -> SCNNode {
        path.flatness = 0.005
        let s = SCNShape(path: path, extrusionDepth: height)
        s.chamferRadius = min(edge, height / 2); s.chamferMode = .both
        s.materials = [top, top, side ?? top, cut ?? side ?? top, cut ?? side ?? top]      // the last two are the bevels
        let n = SCNNode(geometry: s)
        n.eulerAngles.x = -.pi / 2; n.position.y = y + height / 2
        return n
    }
    /// A path in x and z; SceneKit's shapes have y up, which becomes -z once they lie down.
    private func round(_ x: Double, _ z: Double, _ w: Double, _ d: Double, _ r: Double) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x - w / 2, y: -z - d / 2, width: w, height: d), xRadius: r, yRadius: r)
    }
    private func disc(_ x: Double, _ z: Double, _ r: Double) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: x - r, y: -z - r, width: 2 * r, height: 2 * r)) }
    private func ring(_ outer: NSBezierPath, _ inner: NSBezierPath) -> NSBezierPath {
        let p = outer.copy() as! NSBezierPath; p.append(inner.reversed); return p
    }
    private func box(_ x: Double, _ y: Double, _ z: Double, _ w: Double, _ h: Double, _ d: Double, edge: Double, _ m: SCNMaterial, top: SCNMaterial? = nil) -> SCNNode {
        let b = SCNBox(width: w, height: h, length: d, chamferRadius: edge); b.chamferSegmentCount = 3
        b.materials = top.map { [m, m, m, m, $0, m] } ?? [m]
        let n = SCNNode(geometry: b); n.position = SCNVector3(x, y, z)
        return n
    }
    private func tube(_ points: [CGPoint], width: Double, y: Double, height: Double, _ m: SCNMaterial) -> SCNNode {
        let p = CGMutablePath(); p.move(to: CGPoint(x: points[0].x, y: -points[0].y))
        for i in 1..<points.count {
            let a = points[i], next = i + 1 < points.count ? points[i + 1] : nil
            if let next { p.addArc(tangent1End: CGPoint(x: a.x, y: -a.y), tangent2End: CGPoint(x: next.x, y: -next.y), radius: 0.7) } else { p.addLine(to: CGPoint(x: a.x, y: -a.y)) }
        }
        return slab(NSBezierPath(cgPath: p.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 2)), y: y, height: height, edge: height * 0.48, m)
    }
    /// One mesh for things that never move apart from each other.
    private func still(_ nodes: [SCNNode], name: String? = nil) -> SCNNode {
        let g = SCNNode(); nodes.forEach(g.addChildNode)
        let f = g.flattenedClone(); f.name = name
        return f
    }
    private func add(_ p: MachinePart, _ nodes: [SCNNode]) {
        let n = still(nodes, name: p.id); parts[p] = n; scene.rootNode.addChildNode(n)
    }
    private func screw(_ x: Double, _ z: Double, _ y: Double) -> SCNNode {
        let c = SCNCylinder(radius: 0.12, height: 0.07); c.radialSegmentCount = 24; c.firstMaterial = surfaces.steel
        let n = SCNNode(geometry: c); n.position = SCNVector3(x, y, z); return n
    }

    // MARK: the case

    private func laptopCase() {
        let e = layout.enclosure, s = surfaces
        var all = [slab(round(0, 0, e.x, e.z, 0.95), y: -0.22, height: 0.22, edge: 0.10, s.shell, side: s.wall),
                   slab(round(0, 0, e.x - 0.5, e.z - 0.5, 0.75), y: 0.02, height: 0.07, edge: 0.01, s.inside)]
        // The wall, and the bright line where it was cut.
        all.append(slab(ring(round(0, 0, e.x, e.z, 0.95), round(0, 0, e.x - 0.42, e.z - 0.42, 0.76)), y: 0.0, height: 0.70, edge: 0.05, s.shell, side: s.wall, cut: s.cut))
        all.append(slab(ring(round(0, 0, e.x - 0.10, e.z - 0.10, 0.90), round(0, 0, e.x - 0.32, e.z - 0.32, 0.80)), y: 0.67, height: 0.05, edge: 0.02, s.copper))
        for x in [-5.75, 5.75] { for z in [-3.75, 3.95 as Double] where !(x < 0 && z < 0) { all.append(screw(x, z, 0.62)) } }
        for x in [-4.6, 4.6] {      // the hinges
            let c = SCNCylinder(radius: 0.17, height: 2.0); c.firstMaterial = s.hinge; c.radialSegmentCount = 32
            let n = SCNNode(geometry: c); n.eulerAngles.z = .pi / 2; n.position = SCNVector3(x, 0.62, -4.45); all.append(n)
        }
        // A strip between the rear and the battery stiffens a real case, and gives the eye a line to rest on here.
        all.append(box(0, 0.24, 0.42, 12.2, 0.26, 0.16, edge: 0.04, s.shell))
        scene.rootNode.addChildNode(still(all))
    }

    private func desktopCase() {
        let e = layout.enclosure, s = surfaces, r = 1.5
        var all = [slab(round(0, 0, e.x, e.z, r), y: -0.22, height: 0.22, edge: 0.10, s.shell, side: s.wall),
                   slab(round(0, 0, e.x - 0.5, e.z - 0.5, r - 0.2), y: 0.06, height: 0.07, edge: 0.01, s.inside)]
        // The walls behind and on the right stand; the two toward the viewer are cut low.
        let low = ring(round(0, 0, e.x, e.z, r), round(0, 0, e.x - 0.6, e.z - 0.6, r - 0.3))
        all.append(slab(low, y: 0, height: 0.62, edge: 0.05, s.shell, side: s.wall, cut: s.cut))
        func corner(_ inset: Double, _ width: Double) -> NSBezierPath {
            let x = e.x / 2 - inset, z = e.z / 2 - inset, p = CGMutablePath()
            p.move(to: CGPoint(x: -x, y: -0.6)); p.addLine(to: CGPoint(x: -x, y: z - r + 0.1))
            p.addArc(tangent1End: CGPoint(x: -x, y: z), tangent2End: CGPoint(x: -x + r, y: z), radius: r - inset); p.addLine(to: CGPoint(x: x - r, y: z))
            p.addArc(tangent1End: CGPoint(x: x, y: z), tangent2End: CGPoint(x: x, y: z - r), radius: r - inset); p.addLine(to: CGPoint(x: x, y: 2.0))
            return NSBezierPath(cgPath: p.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .round, miterLimit: 2))
        }
        all.append(slab(corner(0.15, 0.30), y: 0.5, height: e.y - 0.6, edge: 0.05, s.shell, side: s.wall, cut: s.cut))
        all.append(slab(corner(0.15, 0.16), y: e.y - 0.12, height: 0.05, edge: 0.02, s.copper))
        all.append(slab(ring(round(0, 0, e.x - 0.14, e.z - 0.14, r - 0.07), round(0, 0, e.x - 0.42, e.z - 0.42, r - 0.21)), y: 0.60, height: 0.05, edge: 0.02, s.copper))
        for x in [-3.9, 3.9] { all.append(screw(x, 3.9, 0.3)) }
        scene.rootNode.addChildNode(still(all))
    }

    // MARK: board and chip

    private func board() {
        let s = surfaces, laptop = layout.shape.form == .laptop, c = layout.package.middle
        // The board fills what the fans leave free.
        let fans = layout.places.filter { if case .fan = $0.part { return true }; return false }
        let left: Double, right: Double, back: Double, front: Double
        if laptop {
            left = fans.contains { $0.middle.x < 0 } ? -2.85 : -5.7; right = fans.contains { $0.middle.x > 0 } ? 2.85 : 5.7; back = -3.9; front = 0.22
        } else { left = -4.35; right = fans.isEmpty ? 4.2 : 0.42; back = -4.3; front = 1.55 }
                let top = s.painted(Paint.board(metal: false, width: 1536, height: 1536), rough: 0.42, metalness: 0)
        top.metalness.contents = Paint.board(metal: true, width: 1536, height: 1536)
        // Its picture lies over the whole width, so that the traces run on from the middle into the arms.
        func sheet(_ l: Double, _ r: Double, _ b: Double, _ f: Double) -> [SCNNode] {
            let face = SCNPlane(width: r - l - 0.1, height: f - b - 0.1); face.cornerRadius = 0.16
            let m = top.copy() as! SCNMaterial, u = SCNMatrix4Translate(SCNMatrix4MakeScale((r - l) / 12, (f - b) / 12, 1), (l + 6) / 12, (6 - f) / 12, 0)
            m.diffuse.contentsTransform = u; m.metalness.contentsTransform = u; face.firstMaterial = m
            let n = SCNNode(geometry: face); n.eulerAngles.x = -.pi / 2; n.position = SCNVector3((l + r) / 2, MachineLayout.boardTop - 0.012, (b + f) / 2)
            return [slab(round((l + r) / 2, (b + f) / 2, r - l, f - b, 0.2), y: 0.12, height: 0.20, edge: 0.03, s.carrier), n]
        }
        var fields = [(left, right, back, front)]
        if laptop, left > -5 || right < 5 { fields = [(left, right, back, -0.98), (-5.7, 5.7, -0.94, front)] }
        var all = fields.flatMap { sheet($0.0, $0.1, $0.2, $0.3) }
        // Small parts around the chip: never under it, never over the edge. Placed, not measured.
        var dice = Dice(5), taken = [(c.x, c.z, 2.55, 1.85)]
        func free(_ px: Double, _ pz: Double, _ a: Double, _ b: Double) -> Bool {
            fields.contains { px - a > $0.0 + 0.15 && px + a < $0.1 - 0.15 && pz - b > $0.2 + 0.12 && pz + b < $0.3 - 0.12 } && !taken.contains { abs($0.0 - px) < $0.2 + a + 0.05 && abs($0.1 - pz) < $0.3 + b + 0.05 }
        }
        for i in 0..<620 {
            let px = dice.roll(laptop ? -5.7 : left, laptop ? 5.7 : right), pz = dice.roll(back, front), kind = i < 90 ? 0 : i < 210 ? 1 : 2
            let a = [0.34, 0.15, 0.07][kind] * dice.roll(0.8, 1.2), b = [0.26, 0.15, 0.04][kind] * dice.roll(0.8, 1.2)
            guard free(px, pz, a, b) else { continue }
            taken.append((px, pz, a, b))
            switch kind {
            case 0: all.append(box(px, 0.40, pz, a * 2, 0.13, b * 2, edge: 0.02, s.dark))
            case 1: all.append(box(px, 0.39, pz, a * 2, 0.13, b * 2, edge: 0.02, dice.roll() < 0.5 ? s.hinge : s.dark))
            default: all.append(box(px, 0.36, pz, a * 2, 0.06, b * 2, edge: 0.01, dice.roll() < 0.6 ? s.dullCopper : s.steel))
            }
        }
        scene.rootNode.addChildNode(still(all))
    }

    private func chip() {
        let s = surfaces, p = layout.package
        var base = [slab(round(p.middle.x, p.middle.z, p.size.x, p.size.z, 0.12), y: MachineLayout.boardTop, height: p.size.y, edge: 0.03, s.carrier)]
        // A copper frame around the die, and the dark bed that shows when an area is lifted out.
        base.append(slab(ring(round(p.middle.x + 0.18, p.middle.z, 2.62, 2.62, 0.10), round(p.middle.x + 0.18 - 0.0, p.middle.z, 2.46, 2.46, 0.05)), y: MachineLayout.boardTop + p.size.y - 0.01, height: 0.09, edge: 0.02, s.copper))
        base.append(box(p.middle.x + 0.18 - 0.02, MachineLayout.boardTop + p.size.y + 0.004, p.middle.z, 2.44, 0.02, 2.44, edge: 0.004, s.dark))
        for i in 0..<9 { for side in [-1.0, 1] {     // contacts along both long sides
            base.append(box(p.middle.x - 1.92 + Double(i) * 0.48, MachineLayout.boardTop + p.size.y, p.middle.z + side * 1.37, 0.22, 0.03, 0.06, edge: 0.01, s.dullCopper))
        } }
        scene.rootNode.addChildNode(still(base))
        for q in layout.places {
            let kind: Paint.Block
            switch q.part { case .cpu: kind = .cpu; case .gpu: kind = .gpu; case .neural: kind = .neural; case .media: kind = .media; default: continue }
            let top = s.painted(Paint.die(kind, width: Int(q.size.x * 300), height: Int(q.size.z * 300)), rough: 0.34, metalness: 0.62, glossy: 1)
            add(q.part, [box(q.middle.x, q.middle.y + 0.02, q.middle.z, q.size.x, q.size.y, q.size.z, edge: 0.018, s.dark, top: top)])
        }
        if let m = layout.place(.memory) {
            let top = s.painted(Paint.die(.memory, width: 210, height: 720), rough: 0.42, metalness: 0.2, glossy: 0.35)
            add(.memory, layout.memoryHalves.map { box($0.x, m.middle.y + 0.04, $0.z, $0.width, m.size.y, $0.depth, edge: 0.03, s.dark, top: top) })
        }
        if let m = layout.place(.sensor) {              // one bead on a pin: a reading at one place, not a warm area
            let ball = SCNSphere(radius: 0.085); ball.segmentCount = 32; ball.firstMaterial = s.copper
            let b = SCNNode(geometry: ball); b.position = SCNVector3(m.middle.x, m.middle.y, m.middle.z)
            let pin = SCNCylinder(radius: 0.02, height: 0.22); pin.firstMaterial = s.steel
            let n = SCNNode(geometry: pin); n.position = SCNVector3(m.middle.x, m.middle.y - 0.13, m.middle.z)
            add(.sensor, [b, n])
        }
    }

    // MARK: cooling, power, screen

    private func fan(_ p: PartPlace) {
        let s = surfaces, r = p.size.x / 2, x = p.middle.x, z = p.middle.z
        var all = [slab(disc(x, z, r), y: 0.14, height: 0.06, edge: 0.02, s.inside),
                   slab(ring(disc(x, z, r), disc(x, z, r * 0.88)), y: 0.14, height: 0.58, edge: 0.045, s.ring, cut: s.steel),
                   slab(ring(disc(x, z, r * 0.955), disc(x, z, r * 0.925)), y: 0.71, height: 0.025, edge: 0.01, s.copper),
                   slab(disc(x, z, r * 0.30), y: 0.18, height: 0.50, edge: 0.05, s.ring, cut: s.steel),
                   slab(disc(x, z, r * 0.17), y: 0.66, height: 0.035, edge: 0.02, s.copper, cut: s.tip)]
        all.append(blades(x: x, z: z, from: r * 0.28, to: r * 0.86, count: 31))
        add(p.part, all)
    }

    /// All blades of one fan as a single mesh: thin, swept back, each leaning a little like a real one.
    private func blades(x: Double, z: Double, from a: Double, to b: Double, count: Int) -> SCNNode {
        var points: [SCNVector3] = [], normals: [SCNVector3] = [], index: [Int32] = [], tips: [Int32] = []
        let steps = 9, low = 0.24, high = 0.60, thick = 0.017
        func quad(_ p: [SCNVector3], tip: Bool = false) {
            let u = SCNVector3(p[1].x - p[0].x, p[1].y - p[0].y, p[1].z - p[0].z), v = SCNVector3(p[3].x - p[0].x, p[3].y - p[0].y, p[3].z - p[0].z)
            let n = SCNVector3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x), long = max(1e-9, sqrt(n.x * n.x + n.y * n.y + n.z * n.z))
            let first = Int32(points.count)
            points += p; normals += Array(repeating: SCNVector3(n.x / long, n.y / long, n.z / long), count: 4)
            let two = [0, 1, 2, 0, 2, 3].map { first + $0 }
            if tip { tips += two } else { index += two }
        }
        for k in 0..<count {
            let start = Double(k) / Double(count) * 2 * .pi
            func at(_ q: Double, _ y: Double, _ side: Double) -> SCNVector3 {
                let rad = a + (b - a) * q, turn = start - 0.70 * q * q - 0.12 * q + (y == high ? -0.17 : 0) + side * thick / rad
                return SCNVector3(x + cos(turn) * rad, y, z + sin(turn) * rad)
            }
            for i in 0..<steps {
                let q = Double(i) / Double(steps), e = Double(i + 1) / Double(steps)
                quad([at(q, low, 1), at(e, low, 1), at(e, high, 1), at(q, high, 1)].reversed())
                quad([at(q, low, -1), at(e, low, -1), at(e, high, -1), at(q, high, -1)])
                quad([at(q, high, 1), at(e, high, 1), at(e, high, -1), at(q, high, -1)], tip: true)
            }
            quad([at(1, low, -1), at(1, low, 1), at(1, high, 1), at(1, high, -1)])
        }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: points), SCNGeometrySource(normals: normals)], elements: [index, tips].map { SCNGeometryElement(indices: $0, primitiveType: .triangles) })
        g.materials = [surfaces.blade, surfaces.tip]        // the upper edges catch the light
        return SCNNode(geometry: g)
    }

    /// Copper pipes from the chip to the fans. A Mac without a fan has a plate that spreads the warmth instead.
    private func cooling() {
        let s = surfaces, c = layout.package.middle
        var all: [SCNNode] = []
        let fans = layout.places.filter { if case .fan = $0.part { return true }; return false }
        if layout.shape.form == .laptop {
            // One pair of pipes, from fan to fan or from the chip to the only one.
            let inner = fans.map { $0.middle.x < 0 ? $0.middle.x + $0.size.x / 2 - 0.55 : $0.middle.x - $0.size.x / 2 + 0.55 }
            if let l = inner.count > 1 ? inner.min() : c.x - 0.9, let r = inner.max() {
                for z in [-3.64, -3.36] { all.append(tube([CGPoint(x: l, y: z), CGPoint(x: r, y: z)], width: 0.21, y: 0.40, height: 0.15, s.copper)) }
            }
            // The fins at the rear edge, where the air leaves.
            for f in fans { for i in 0..<26 { all.append(box(f.middle.x - 1.25 + Double(i) * 0.10, 0.42, -4.02, 0.03, 0.40, 0.34, edge: 0.004, s.dullCopper)) } }
            if fans.isEmpty {
                for side in [-1.0, 1] {
                    all.append(slab(round(side * 4.05, -1.85, 2.9, 3.6, 0.3), y: 0.46, height: 0.07, edge: 0.03, s.cell))
                    all.append(slab(ring(round(side * 4.05, -1.85, 2.7, 3.4, 0.24), round(side * 4.05, -1.85, 2.62, 3.32, 0.2)), y: 0.525, height: 0.012, edge: 0.004, s.copper))
                }
            }
        } else {
            for (f, z) in zip(fans, [c.z - 1.70, c.z + 1.72]) {
                let r = f.size.x / 2 - 0.12, off = min(abs(z - f.middle.z), r * 0.95)
                all.append(tube([CGPoint(x: c.x - 0.6, y: z), CGPoint(x: f.middle.x - sqrt(r * r - off * off), y: z)], width: 0.24, y: 0.40, height: 0.17, s.copper))
            }
            if fans.isEmpty { for i in 0..<16 { all.append(box(1.15 + Double(i) * 0.2, 0.75, -1.7, 0.06, 0.9, 4.0, edge: 0.01, s.steel)) } }
        }
        if !all.isEmpty { scene.rootNode.addChildNode(still(all)) }
    }

    private func battery(_ p: PartPlace) {
        let s = surfaces, n = 4, gap = 0.14, w = (p.size.x - gap * Double(n - 1)) / Double(n)
        let label = s.painted(Paint.cell(), rough: 0.36, metalness: 0.75, glossy: 0.25)
        var all: [SCNNode] = []
        for i in 0..<n {
            let x = p.middle.x - p.size.x / 2 + w / 2 + Double(i) * (w + gap)
            all.append(slab(round(x, p.middle.z, w, p.size.z, 0.22), y: 0.15, height: p.size.y, edge: 0.10, s.cell))
            let paper = SCNPlane(width: w - 0.5, height: p.size.z - 0.5); paper.cornerRadius = 0.08; paper.firstMaterial = label
            let sheet = SCNNode(geometry: paper); sheet.eulerAngles.x = -.pi / 2; sheet.position = SCNVector3(x, 0.15 + p.size.y + 0.004, p.middle.z); all.append(sheet)
            all.append(slab(ring(round(x, p.middle.z, w - 0.34, p.size.z - 0.34, 0.14), round(x, p.middle.z, w - 0.44, p.size.z - 0.44, 0.12)), y: 0.15 + p.size.y - 0.004, height: 0.012, edge: 0.004, s.ring))
            all.append(box(x, 0.50, p.middle.z - p.size.z / 2 - 0.03, 0.5, 0.06, 0.18, edge: 0.01, s.copper))
        }
        add(.battery, all)
    }

    private func display(_ p: PartPlace) {
        let s = surfaces, laptop = layout.shape.form == .laptop
        let w = p.size.x, h = laptop ? MachineLayout.lidHeight : p.size.y
        func upright(_ path: NSBezierPath, z: Double, depth: Double, edge: Double, _ m: SCNMaterial) -> SCNNode {
            path.flatness = 0.004
            let g = SCNShape(path: path, extrusionDepth: depth); g.chamferRadius = edge; g.firstMaterial = m
            let n = SCNNode(geometry: g); n.position = SCNVector3(0, h / 2, z); return n
        }
        func sheet(_ inset: Double, _ r: Double) -> NSBezierPath { NSBezierPath(roundedRect: NSRect(x: -w / 2 + inset, y: -h / 2 + inset, width: w - 2 * inset, height: h - 2 * inset), xRadius: r, yRadius: r) }
        let body = still([upright(sheet(0, 0.7), z: 0, depth: 0.22, edge: 0.08, s.shell), upright(sheet(0.10, 0.62), z: 0.115, depth: 0.02, edge: 0.004, s.glass)])
        let picture = SCNPlane(width: w - 0.56, height: h - 0.62); picture.cornerRadius = 0.34
        // Not lit by the room: the large window in it would lie over the whole screen as a grey veil.
        let m = SCNMaterial(); m.lightingModel = .constant
        m.diffuse.contents = Paint.screen(); m.diffuse.mipFilter = .linear; m.diffuse.maxAnisotropy = 8; m.diffuse.intensity = 0.72
        picture.firstMaterial = m
        let face = SCNNode(geometry: picture); face.position = SCNVector3(0, h / 2, 0.128)
        let all = SCNNode(); all.name = p.part.id; all.addChildNode(body); all.addChildNode(face)
        if laptop { all.position = SCNVector3(0, 0.68, -4.5); all.eulerAngles.x = -MachineLayout.lidTilt * .pi / 180 }
        else {
            all.position = SCNVector3(0, p.middle.y - h / 2, p.middle.z)
            let foot = still([slab(round(0, 0.6, 4.4, 2.6, 0.5), y: -p.middle.y + h / 2 - 0.22, height: 0.14, edge: 0.06, s.shell), box(0, -0.75, -0.35, 1.5, 2.4, 0.2, edge: 0.08, s.shell)])
            all.addChildNode(foot)
        }
        // It stays where it is; only a line of light around it shows that it is chosen.
        let line = surfaces.light(Paint.rgb(1, 0.56, 0.29), 1.0)
        let border = still([upright({ let q = sheet(0.20, 0.52); q.append(sheet(0.25, 0.48).reversed); return q }(), z: 0.135, depth: 0.012, edge: 0, line)])
        border.castsShadow = false; border.opacity = 0; marks[p.part] = border; all.addChildNode(border)
        scene.rootNode.addChildNode(all)
    }

    private func power(_ p: PartPlace) {
        let s = surfaces
        var all: [SCNNode] = []
        if layout.shape.form == .laptop {
            for i in 0..<3 {
                let z = p.middle.z - 0.9 + Double(i) * 0.9
                // A folded metal sleeve with its seam, the opening in the wall, and the tongue that meets the board.
                all.append(slab(round(p.middle.x + 0.05, z, 0.62, 0.66, 0.07), y: 0.24, height: 0.22, edge: 0.035, s.hinge, cut: s.steel))
                all.append(box(p.middle.x + 0.05, 0.462, z, 0.50, 0.012, 0.03, edge: 0.002, s.dark))
                for side in [-0.17, 0.17] { all.append(box(p.middle.x + 0.02, 0.462, z + side, 0.16, 0.012, 0.09, edge: 0.002, s.dark)) }
                all.append(box(p.middle.x - 0.24, 0.35, z, 0.10, 0.10, 0.44, edge: 0.05, s.dark))
                all.append(box(p.middle.x + 0.40, 0.28, z, 0.16, 0.05, 0.46, edge: 0.01, s.copper))
            }
        } else {
            all.append(slab(round(p.middle.x, p.middle.z, p.size.x, p.size.z, 0.35), y: 0.2, height: p.size.y, edge: 0.10, s.cell))
            for i in 0..<30 { all.append(box(p.middle.x - 3.3 + Double(i) * 0.2, 0.2 + p.size.y + 0.02, p.middle.z - 0.25, 0.07, 0.10, 1.35, edge: 0.01, s.dark)) }
            all.append(slab(ring(round(p.middle.x, p.middle.z, p.size.x - 0.3, p.size.z - 0.3, 0.25), round(p.middle.x, p.middle.z, p.size.x - 0.37, p.size.z - 0.37, 0.22)), y: 0.2 + p.size.y - 0.004, height: 0.014, edge: 0.004, s.dullCopper))
            for i in 0..<2 { let x = 2.2 + Double(i) * 0.85
                all.append(box(x, 0.62, p.middle.z + p.size.z / 2 + 0.02, 0.6, 0.26, 0.12, edge: 0.06, s.steel)); all.append(box(x, 0.62, p.middle.z + p.size.z / 2 + 0.07, 0.4, 0.10, 0.06, edge: 0.03, s.dark))
            }
        }
        add(p.part, all)
    }

    // MARK: the mark of a chosen part

    /// A thin line of light around the place the part came from, and four threads up to where it is now.
    private func mark(_ p: PartPlace) {
        let bead = p.part == .sensor, line = surfaces.light(Paint.rgb(1, 0.56, 0.29), 1.0), y = p.middle.y - p.size.y / 2 + (bead ? 0.07 : 0.02)
        let w = bead ? 0.52 : p.size.x + 0.10, d = p.size.z + 0.10, t = min(0.05, w * (bead ? 0.07 : 0.03))
        let g = SCNNode()
        let outer = p.round ? disc(p.middle.x, p.middle.z, w / 2) : round(p.middle.x, p.middle.z, w, d, 0.1), inner = p.round ? disc(p.middle.x, p.middle.z, w / 2 - t) : round(p.middle.x, p.middle.z, w - 2 * t, d - 2 * t, 0.08)
        let frame = slab(ring(outer, inner), y: y, height: 0.012, edge: 0, line)
        g.addChildNode(frame)
        let k = p.round ? 0.7071 : 1.0
        if p.lift > 0 { for sx in [-0.5, 0.5] { for sz in [-0.5, 0.5] {
            let c = SCNCylinder(radius: t * 0.28, height: p.lift); c.radialSegmentCount = 8; c.firstMaterial = line
            let n = SCNNode(geometry: c); n.position = SCNVector3(p.middle.x + sx * (w - t) * k, y + p.lift / 2, p.middle.z + sz * (d - t) * k); g.addChildNode(n)
        } } }
        let f = g.flattenedClone()
        f.castsShadow = false; f.opacity = 0
        marks[p.part] = f; scene.rootNode.addChildNode(f)
    }
}
