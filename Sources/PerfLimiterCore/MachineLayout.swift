// MachineLayout.swift: where the parts stand in the picture of a computer on the Hardware page, and where the
// camera looks from. A drawing made from what the Mac reports (notebook or not, how many fans), never a plan of
// the real inside: Apple does not publish one and nothing here guesses it. Numbers only; Scene draws them.
import Foundation

public enum MachinePart: Hashable, Sendable {
    case cpu, gpu, neural, media, memory, sensor, fan(Int), battery, display, power
    /// Also the name of the part in the scene, so that a click can be traced back to it.
    public var id: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "gpu"
        case .neural: return "neural"
        case .media: return "media"
        case .memory: return "memory"
        case .sensor: return "sensor"
        case .fan(let i): return "fan-\(i)"
        case .battery: return "battery"
        case .display: return "display"
        case .power: return "power"
        }
    }
    public init?(id: String) {
        let plain: [MachinePart] = [.cpu, .gpu, .neural, .media, .memory, .sensor, .battery, .display, .power]
        if let p = plain.first(where: { $0.id == id }) { self = p; return }
        guard id.hasPrefix("fan-"), let i = Int(id.dropFirst(4)), i >= 0 else { return nil }
        self = .fan(i)
    }
}

/// What the drawing depends on. No reading is in it: a warm chip looks exactly like a cold one.
public struct MachineShape: Equatable, Sendable {
    public enum Form: Sendable { case laptop, desktop }
    public var form: Form
    public var fans: Int
    public var hasDisplay: Bool
    public var hasNeuralEngine: Bool
    public init(form: Form, fans: Int, hasDisplay: Bool = true, hasNeuralEngine: Bool = true) {
        self.form = form; self.fans = max(0, fans); self.hasDisplay = hasDisplay || form == .laptop; self.hasNeuralEngine = hasNeuralEngine
    }
    /// No notebook has more than two fans, and more than four cannot be told apart in the picture.
    public var drawnFans: Int { min(fans, form == .laptop ? 2 : 4) }
    public static let label = "Schematic. Not your Mac’s exact layout."
}

public struct Point3: Equatable, Sendable {
    public var x, y, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
}

/// One part: the middle of its box, the size of the box, and how far it rises when it is chosen.
public struct PartPlace: Equatable, Sendable {
    public var part: MachinePart
    public var middle: Point3
    public var size: Point3
    public var lift: Double
    /// Seen from above the part is a disc.
    public var round = false
    public init(part: MachinePart, middle: Point3, size: Point3, lift: Double, round: Bool = false) {
        self.part = part; self.middle = middle; self.size = size; self.lift = lift; self.round = round
    }
    public func overlaps(_ o: PartPlace) -> Bool {
        abs(middle.x - o.middle.x) < (size.x + o.size.x) / 2 - 1e-6 && abs(middle.z - o.middle.z) < (size.z + o.size.z) / 2 - 1e-6
            && abs(middle.y - o.middle.y) < (size.y + o.size.y) / 2 - 1e-6
    }
}

/// x to the right, y up, z toward the person. The floor of the case is y = 0.
public struct MachineLayout: Equatable, Sendable {
    public let shape: MachineShape
    /// Outer size of the case.
    public let enclosure: Point3
    public let places: [PartPlace]
    /// The chip's carrier, drawn larger than life so that its areas can be told apart. Not a part of its own.
    public let package: PartPlace
    public func place(_ p: MachinePart) -> PartPlace? { places.first { $0.part == p } }

    public static let boardTop = 0.34
    static let carrier = 0.20, dieHeight = 0.16
    /// The screen of a notebook: how tall, and how many degrees it leans back.
    public static let lidHeight = 7.4, lidTilt = 34.0

    public init(_ shape: MachineShape) {
        self.shape = shape
        var all: [PartPlace] = []
        let chipAt: (x: Double, z: Double)
        switch shape.form {
        case .laptop:
            enclosure = Point3(12.8, 0.95, 8.8)
            chipAt = (0, -2.0)
            let spots = [(-4.35, -2.35), (4.35, -2.35)]
            // A single fan sits on the right, where the picture has room for it.
            let used = shape.drawnFans == 1 ? [spots[1]] : Array(spots.prefix(shape.drawnFans))
            for (i, s) in used.enumerated() { all.append(Self.fan(i, s.0, s.1, 2.7)) }
            all.append(PartPlace(part: .battery, middle: Point3(0, 0.42, 2.25), size: Point3(11.5, 0.46, 3.2), lift: 1.5))
            let up = Self.lidHeight * cos(Self.lidTilt * .pi / 180), back = Self.lidHeight * sin(Self.lidTilt * .pi / 180)
            all.append(PartPlace(part: .display, middle: Point3(0, 0.68 + up / 2, -4.5 - back / 2), size: Point3(12.8, up, back), lift: 0))
            all.append(PartPlace(part: .power, middle: Point3(-6.05, 0.45, -2.35), size: Point3(0.5, 0.34, 2.7), lift: 0.9))
        case .desktop:
            enclosure = Point3(9.6, 2.5, 9.6)
            chipAt = (-2.0, -2.1)
            let spots: [(Double, Double, Double)]
            switch shape.drawnFans {
            case 0: spots = []
            case 1: spots = [(2.35, -2.0, 3.9)]
            case 2: spots = [(2.75, -3.0, 2.7), (2.75, 0.1, 2.7)]
            default: spots = [(1.5, -3.25, 1.85), (1.5, -0.8, 1.85), (3.45, -3.25, 1.85), (3.45, -0.8, 1.85)]
            }
            for (i, s) in spots.prefix(shape.drawnFans).enumerated() { all.append(Self.fan(i, s.0, s.1, s.2)) }
            all.append(PartPlace(part: .power, middle: Point3(0, 0.95, 3.0), size: Point3(7.8, 1.3, 2.3), lift: 1.6))
            if shape.hasDisplay { all.append(PartPlace(part: .display, middle: Point3(0, 5.4, -7.6), size: Point3(13.0, 7.6, 0.4), lift: 0)) }
        }
        // The chip: memory on both sides of the die, which is what "unified" looks like from above.
        let top = Self.boardTop + Self.carrier, y = top + Self.dieHeight / 2
        package = PartPlace(part: .cpu, middle: Point3(chipAt.x, Self.boardTop + Self.carrier / 2, chipAt.z), size: Point3(4.4, Self.carrier, 2.9), lift: 0)
        func area(_ p: MachinePart, _ x: Double, _ z: Double, _ w: Double, _ d: Double, lift: Double = 1.25) {
            all.append(PartPlace(part: p, middle: Point3(chipAt.x + x, y, chipAt.z + z), size: Point3(w, Self.dieHeight, d), lift: lift))
        }
        area(.gpu, -0.52, 0, 1.36, 2.36)
        area(.cpu, 0.68, -0.52, 0.96, 1.32)
        if shape.hasNeuralEngine {
            area(.neural, 0.68, 0.44, 0.96, 0.52)
            area(.media, 0.68, 0.96, 0.96, 0.44)
        } else { area(.media, 0.68, 0.68, 0.96, 1.0) }
        // One part with two halves; its box covers both, so it is checked apart from the die (see the tests).
        all.append(PartPlace(part: .memory, middle: Point3(chipAt.x, y, chipAt.z), size: Point3(4.1, 0.24, 2.4), lift: 1.0))
        all.append(PartPlace(part: .sensor, middle: Point3(chipAt.x + 0.18, y + 0.22, chipAt.z + 0.16), size: Point3(0.16, 0.16, 0.16), lift: 0, round: true))
        places = all
    }

    private static func fan(_ i: Int, _ x: Double, _ z: Double, _ size: Double) -> PartPlace {
        PartPlace(part: .fan(i), middle: Point3(x, 0.48, z), size: Point3(size, 0.5, size), lift: 1.5, round: true)
    }
    /// The corners of everything that is drawn, for fitting the picture around it.
    public var outline: [Point3] {
        var boxes = [PartPlace(part: .cpu, middle: Point3(0, enclosure.y / 2 - 0.15, 0), size: Point3(enclosure.x, enclosure.y + 0.1, enclosure.z), lift: 0)]
        if let d = place(.display) { boxes.append(d) }
        return boxes.flatMap { b in [-0.5, 0.5].flatMap { x in [-0.5, 0.5].flatMap { y in [-0.5, 0.5].map { z in Point3(b.middle.x + x * b.size.x, b.middle.y + y * b.size.y, b.middle.z + z * b.size.z) } } } }
    }
    /// The two halves of the memory, by their middle and size on the board.
    public var memoryHalves: [(x: Double, z: Double, width: Double, depth: Double)] {
        [-1.72, 1.72].map { (package.middle.x + $0, package.middle.z, 0.66, 2.4) }
    }
}

/// Where the picture is looked at from: around a point, at a height, from a distance.
public struct MachineCamera: Equatable, Sendable {
    public var target: Point3
    /// Degrees. 0 = from the front, positive = from the right; pitch 90 = from straight above.
    public var yaw: Double
    public var pitch: Double
    public var distance: Double
    public static let fieldOfView = 26.0
    public static let turnRange = -55.0...55.0, pitchRange = 14.0...74.0

    public init(target: Point3, yaw: Double, pitch: Double, distance: Double) {
        self.target = target; self.yaw = yaw; self.pitch = pitch; self.distance = distance
    }

    /// The whole computer, as large as it fits into a picture of this shape (its width divided by its height).
    public static func overview(_ l: MachineLayout, aspect: Double = 1.5) -> MachineCamera {
        var c = l.shape.form == .laptop ? MachineCamera(target: Point3(0, 2, -2), yaw: 24, pitch: 37, distance: 34)
            : MachineCamera(target: Point3(0, 2.5, -2), yaw: 27, pitch: 33, distance: 36)
        for _ in 0..<12 {
            let seen = l.outline.compactMap { c.place(of: $0, aspect: aspect) }
            guard let x0 = seen.map(\.x).min(), let x1 = seen.map(\.x).max(), let y0 = seen.map(\.y).min(), let y1 = seen.map(\.y).max() else { break }
            // Move sideways and up in the plane of the picture, then nearer or farther.
            let high = 2 * tan(fieldOfView / 2 * .pi / 180) * c.distance, right = ((x0 + x1) / 2 - 0.5) * high * aspect, down = ((y0 + y1) / 2 - 0.5) * high
            let y = c.yaw * .pi / 180, t = c.pitch * .pi / 180
            c.target.x += right * cos(y) + down * sin(t) * sin(y); c.target.z += -right * sin(y) + down * sin(t) * cos(y); c.target.y -= down * cos(t)
            c.distance *= max(x1 - x0, y1 - y0) / (1 - 2 * margin)
        }
        return c
    }
    /// Left free on every side, as a share of the picture.
    public static let margin = 0.045
    /// Close enough to see the part, far enough to see where it belongs.
    public static func on(_ p: PartPlace, in l: MachineLayout) -> MachineCamera {
        let base = overview(l), t = Point3(p.middle.x, p.middle.y + p.lift * 0.75, p.middle.z)
        switch p.part {
        case .display: return MachineCamera(target: Point3(t.x, t.y * 0.75, t.z), yaw: 14, pitch: 18, distance: 27)
        case .battery: return MachineCamera(target: t, yaw: 20, pitch: 38, distance: 22)
        case .power: return l.shape.form == .laptop ? MachineCamera(target: Point3(t.x + 1.9, t.y, t.z + 0.4), yaw: -24, pitch: 40, distance: 15) : MachineCamera(target: t, yaw: 24, pitch: 34, distance: 21)
        case .fan: return MachineCamera(target: t, yaw: p.middle.x < 0 ? -14 : base.yaw, pitch: 40, distance: 13 + p.size.x)
        case .sensor: return MachineCamera(target: t, yaw: 20, pitch: 44, distance: 10.5)
        default: return MachineCamera(target: t, yaw: 20, pitch: 42, distance: 12.5)
        }
    }

    /// Turned by hand. It stops at the sides, so that the case is never seen from behind or below.
    public func turned(yaw dy: Double, pitch dp: Double) -> MachineCamera {
        var c = self
        c.yaw = min(Self.turnRange.upperBound, max(Self.turnRange.lowerBound, yaw + dy))
        c.pitch = min(Self.pitchRange.upperBound, max(Self.pitchRange.lowerBound, pitch + dp))
        return c
    }

    /// Seconds for a move, by how far it goes: 0.35 to 0.6.
    public static func seconds(from a: MachineCamera, to b: MachineCamera) -> Double {
        let way = hypot(hypot(a.target.x - b.target.x, a.target.y - b.target.y), a.target.z - b.target.z) / 12
        let far = max(way, abs(a.distance - b.distance) / 18, abs(a.yaw - b.yaw) / 60, abs(a.pitch - b.pitch) / 60)
        return 0.35 + 0.25 * min(1, far)
    }

    /// Where a point is in a picture, in shares of its width and height from the upper left. Nil behind the camera.
    /// The field of view is the vertical one.
    public func place(of p: Point3, aspect: Double) -> (x: Double, y: Double)? {
        let y = yaw * .pi / 180, t = pitch * .pi / 180
        let d = (x: p.x - target.x, y: p.y - target.y, z: p.z - target.z)
        // First back around the vertical axis, then around the horizontal one.
        let x1 = d.x * cos(y) - d.z * sin(y), z1 = d.x * sin(y) + d.z * cos(y)
        let y2 = d.y * cos(t) - z1 * sin(t), z2 = d.y * sin(t) + z1 * cos(t)
        let depth = distance - z2
        guard depth > 0.1, aspect > 0 else { return nil }
        let half = tan(Self.fieldOfView / 2 * .pi / 180) * depth
        return (0.5 + x1 / (half * aspect) / 2, 0.5 - y2 / half / 2)
    }

    /// The way of a look through a point of the picture: where it starts and where it goes. The other way round of `place`.
    func ray(x: Double, y: Double, aspect: Double) -> (from: Point3, along: Point3) {
        let a = yaw * .pi / 180, t = pitch * .pi / 180, half = tan(Self.fieldOfView / 2 * .pi / 180)
        func back(_ x1: Double, _ y2: Double, _ z2: Double) -> Point3 {
            let z1 = z2 * cos(t) - y2 * sin(t)
            return Point3(x1 * cos(a) + z1 * sin(a), y2 * cos(t) + z2 * sin(t), z1 * cos(a) - x1 * sin(a))
        }
        let e = back(0, 0, distance)
        return (Point3(target.x + e.x, target.y + e.y, target.z + e.z), back((x - 0.5) * 2 * half * aspect, (0.5 - y) * 2 * half, -1))
    }
}

extension MachineLayout {
    /// The part at a point of the picture (in shares of its width and height from the upper left), worked out from the
    /// places alone. For the finished picture, which has no scene to ask.
    public func part(x: Double, y: Double, camera: MachineCamera, aspect: Double) -> MachinePart? {
        guard aspect > 0 else { return nil }
        let (o, d) = camera.ray(x: x, y: y, aspect: aspect)
        /// How far away a box is met.
        func meets(_ m: Point3, _ s: Point3) -> Double? {
            var near = 0.0, far = Double.infinity
            for (o, d, m, s) in [(o.x, d.x, m.x, s.x), (o.y, d.y, m.y, s.y), (o.z, d.z, m.z, s.z)] {
                if abs(d) < 1e-9 { if abs(o - m) > s / 2 { return nil }; continue }
                let a = (m - s / 2 - o) / d, b = (m + s / 2 - o) / d
                near = max(near, min(a, b)); far = min(far, max(a, b))
            }
            return near <= far ? near : nil
        }
        func distance(_ p: PartPlace) -> Double? {
            switch p.part {
            case .memory: return memoryHalves.compactMap { meets(Point3($0.x, p.middle.y, $0.z), Point3($0.width, p.size.y, $0.depth)) }.min()
            case .display where shape.form == .laptop:      // it leans back: a sheet and no box
                let up = p.size.y, back = p.size.z, foot = Point3(p.middle.x, p.middle.y - up / 2, p.middle.z + back / 2)
                let down = d.y * back + d.z * up
                guard abs(down) > 1e-9 else { return nil }
                let t = ((foot.y - o.y) * back + (foot.z - o.z) * up) / down
                return t > 0 && abs(o.x + d.x * t - foot.x) <= p.size.x / 2 && (0...up).contains(o.y + d.y * t - foot.y) ? t : nil
            default:
                guard let t = meets(p.middle, p.size) else { return nil }
                return !p.round || hypot(o.x + d.x * t - p.middle.x, o.z + d.z * t - p.middle.z) <= p.size.x / 2 ? t : nil
            }
        }
        return places.compactMap { p in distance(p).map { (p.part, $0) } }.min { $0.1 < $1.1 }?.0
    }
}
