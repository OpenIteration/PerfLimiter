// The drawing of the computer as numbers: what is in it, that nothing overlaps, and where the camera goes.
import Testing
import Foundation
@testable import PerfLimiterCore

private let shapes: [MachineShape] = [0, 1, 2, 5].flatMap { n in [MachineShape(form: .laptop, fans: n), MachineShape(form: .desktop, fans: n), MachineShape(form: .desktop, fans: n, hasDisplay: false, hasNeuralEngine: false)] }

@Suite struct MachineLayouts {
    @Test(arguments: shapes) func nothingOverlapsAndAllIsInsideTheCase(shape: MachineShape) {
        let l = MachineLayout(shape)
        #expect(Set(l.places.map(\.part)).count == l.places.count)
        // The memory stands on both sides of the die, so its halves are compared, not their common box.
        var boxes = l.places.filter { $0.part != .memory && $0.part != .sensor }
        boxes += l.memoryHalves.map { PartPlace(part: .memory, middle: Point3($0.x, 0.62, $0.z), size: Point3($0.width, 0.24, $0.depth), lift: 0) }
        for (i, a) in boxes.enumerated() {
            for b in boxes.dropFirst(i + 1) { #expect(!a.overlaps(b), "\(a.part) and \(b.part) in \(shape)") }
            if a.part != .display {
                #expect(abs(a.middle.x) + a.size.x / 2 <= l.enclosure.x / 2 + 0.01 && abs(a.middle.z) + a.size.z / 2 <= l.enclosure.z / 2 + 0.01, "\(a.part) in \(shape)")
            }
        }
    }
    @Test func onlyWhatTheMacHasIsDrawn() {
        let fanless = MachineLayout(MachineShape(form: .laptop, fans: 0)), studio = MachineLayout(MachineShape(form: .desktop, fans: 2, hasDisplay: false))
        #expect(fanless.place(.fan(0)) == nil && fanless.place(.battery) != nil)
        #expect(studio.place(.fan(1)) != nil && studio.place(.battery) == nil && studio.place(.display) == nil)
        #expect(MachineLayout(MachineShape(form: .desktop, fans: 9)).places.filter { if case .fan = $0.part { return true }; return false }.count == 4)
        #expect(MachineShape(form: .laptop, fans: -1).fans == 0 && MachineShape(form: .laptop, fans: 0, hasDisplay: false).hasDisplay)
        #expect(MachineLayout(MachineShape(form: .laptop, fans: 1, hasNeuralEngine: false)).place(.neural) == nil)
        #expect(MachineShape.label.contains("Schematic") && MachineShape.label.contains("Not your Mac"))
    }
    @Test func aPartIsFoundAgainByItsName() {
        for p in [MachinePart.cpu, .gpu, .neural, .media, .memory, .sensor, .battery, .display, .power, .fan(0), .fan(3)] { #expect(MachinePart(id: p.id) == p) }
        for bad in ["", "fan-", "fan-x", "fan--1", "case"] { #expect(MachinePart(id: bad) == nil) }
    }
}

@Suite struct MachineCameras {
    @Test(arguments: shapes) func theWholeComputerFitsAtEverySize(shape: MachineShape) {
        let l = MachineLayout(shape)
        for aspect in [0.8, 1.2, 1.5, 2.4] {
            let c = MachineCamera.overview(l, aspect: aspect)
            for p in l.outline {
                let at = c.place(of: p, aspect: aspect)
                #expect(at != nil && at!.x > 0.01 && at!.x < 0.99 && at!.y > 0.01 && at!.y < 0.99, "\(shape) at \(aspect): \(String(describing: at))")
            }
        }
    }
    @Test(arguments: shapes) func aChosenPartIsInViewWithItsReading(shape: MachineShape) {
        let l = MachineLayout(shape)
        for p in l.places {
            let at = MachineCamera.on(p, in: l).place(of: Point3(p.middle.x, p.middle.y + p.lift, p.middle.z), aspect: 1.35)
            #expect(at != nil && (0.12...0.88).contains(at!.x) && (0.12...0.88).contains(at!.y), "\(p.part): \(String(describing: at))")
        }
    }
    @Test(arguments: shapes) func aClickInTheFinishedPictureFindsThePart(shape: MachineShape) {
        let l = MachineLayout(shape), c = MachineCamera.overview(l)
        for p in l.places {
            var at = Point3(p.middle.x, p.middle.y + p.size.y / 2, p.middle.z)
            if p.part == .memory { at.x = l.memoryHalves[0].x }
            if p.part == .display { at = p.middle }
            let q = c.place(of: at, aspect: 1.5)!
            #expect(l.part(x: q.x, y: q.y, camera: c, aspect: 1.5) == p.part, "\(p.part)")
        }
        #expect(l.part(x: 0.01, y: 0.02, camera: c, aspect: 1.5) == nil)
    }
    /// One wide picture is cut to every width, so the camera must not depend on it.
    @Test(arguments: shapes.filter(\.hasDisplay)) func theOverviewIsTheSameForEveryWidePicture(shape: MachineShape) {
        let l = MachineLayout(shape), a = MachineCamera.overview(l, aspect: 3)
        for w in [1.25, 1.4, 1.9, 2.6] {
            let b = MachineCamera.overview(l, aspect: w)
            #expect(abs(a.distance - b.distance) < 0.01 && abs(a.target.x - b.target.x) < 0.01 && abs(a.target.y - b.target.y) < 0.01)
        }
    }
    @Test func aPointInTheMiddleIsInTheMiddle() {
        let c = MachineCamera(target: Point3(1, 2, 3), yaw: 31, pitch: 40, distance: 20), at = c.place(of: Point3(1, 2, 3), aspect: 1.5)!
        #expect(abs(at.x - 0.5) < 1e-9 && abs(at.y - 0.5) < 1e-9)
        #expect(c.place(of: Point3(1, 3, 3), aspect: 1.5)!.y < 0.5)              // higher is higher
        let front = MachineCamera(target: Point3(0, 0, 0), yaw: 0, pitch: 0, distance: 10)
        #expect(front.place(of: Point3(1, 0, 0), aspect: 1)!.x > 0.5 && front.place(of: Point3(0, 0, 11), aspect: 1) == nil)
    }
    @Test func turningStopsAtTheSides() {
        let c = MachineCamera(target: Point3(0, 0, 0), yaw: 20, pitch: 40, distance: 10)
        #expect(c.turned(yaw: 500, pitch: 500) == MachineCamera(target: c.target, yaw: 55, pitch: 74, distance: 10))
        #expect(c.turned(yaw: -500, pitch: -500).pitch == 14 && c.turned(yaw: 5, pitch: -5).yaw == 25)
    }
    @Test(arguments: shapes) func aMoveTakesBetween350And600Milliseconds(shape: MachineShape) {
        let l = MachineLayout(shape), all = [MachineCamera.overview(l)] + l.places.map { MachineCamera.on($0, in: l) }
        for a in all { for b in all { #expect((0.35...0.60001).contains(MachineCamera.seconds(from: a, to: b))) } }
        #expect(MachineCamera.seconds(from: all[0], to: all[0]) == 0.35)
        #expect(MachineCamera.seconds(from: all[0], to: MachineCamera.on(l.place(.gpu)!, in: l)) > 0.45)
    }
}
