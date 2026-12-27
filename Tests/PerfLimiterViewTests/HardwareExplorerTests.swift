// The Hardware explorer: what it says about invented Macs, when it draws, what it lets go of, and what it looks like.
// The picture is drawn in windows that are never put on screen. No sensor, helper or setting of this Mac is used.
import Testing
import SwiftUI
import AppKit
import SceneKit
@testable import PerfLimiterShared
@testable import PerfLimiter
@testable import PerfLimiterCore

@MainActor enum Made {
    static let day = Date(timeIntervalSince1970: 1_766_750_000)
    static func sample() -> TelemetrySample {
        var t = TelemetrySample()
        t.date = day; t.cpuUsage = 0.23; t.totalCores = 16; t.cpuPowerW = 14.2; t.gpuUsage = 0.71; t.gpuPowerW = 38.4; t.gpuPowerRead = true; t.anePowerW = 0.4; t.anePowerRead = true; t.aneActivity = 0.05
        t.pClusterMHz = 4120; t.eClusterMHz = 1890; t.gpuMHz = 1398; t.socTempC = 63; t.socTempMaxC = 71; t.socPowerW = 55; t.systemPowerW = 72; t.memUsedGB = 31.4; t.memTotalGB = 48; t.swapUsedGB = 0.2
        return t
    }
    static func seen(laptop: Bool = true, fans: Int = 2) -> HardwareFacts.Seen {
        var chip = ChipInfo()
        chip.name = "Apple M9 Test"; chip.generation = 9; chip.modelID = "Mac0,1"; chip.performanceCores = 12; chip.efficiencyCores = 4; chip.gpuCores = 40; chip.gpuDriver = "TestDriver"
        chip.memoryGB = 48; chip.hasGPUPowerCap = true; chip.hasNeuralEngine = true; chip.fanCount = fans
        var s = HardwareFacts.Seen(chip: chip, sample: sample())
        s.now = day.addingTimeInterval(1); s.build = "Test 1"
        s.fans = (0..<fans).map { FanInfo(index: $0, minRPM: 1350, maxRPM: 5777, actualRPM: $0 == 0 ? 1402 : 2210, targetRPM: 3000, mode: $0 == 0 ? 1 : 3) }
        s.fanNames = fans == 2 && laptop ? ["Left fan", "Right fan"] : (0..<fans).map { fans == 1 ? "Fan" : "Fan \($0 + 1)" }
        s.battery = BatteryReading(facts: BatteryFacts(hasBattery: laptop, modelIdentifier: "Mac0,1", chargePercent: laptop ? 80 : nil, maxCapacityPercent: laptop ? 91 : nil, cycleCount: laptop ? 94 : nil))
        s.battery.takenAt = day; s.battery.onAC = true; s.battery.adapterWatts = 140; s.battery.batteryWatts = laptop ? 12.3 : nil; s.battery.batteryVolts = laptop ? 12.87 : nil; s.fansReadAt = day
        var d = [HardwareItem(id: "cpu", symbol: "cpu", name: "Apple M9 Test CPU", detail: "12 performance + 4 efficiency cores", control: .limitsPage("")),
                 HardwareItem(id: "gpu-1", symbol: "square.stack.3d.up.fill", name: "Apple M9 Test GPU", detail: "Driver: TestDriver", control: .limitsPage("")),
                 HardwareItem(id: "ane", symbol: "brain", name: "Neural Engine", detail: "Activity is estimated from its power draw", control: .readOnly("No limit.")),
                 HardwareItem(id: "media", symbol: "film", name: "Media engines", detail: "Video encode and decode in the chip", control: .readOnly("No reading.")),
                 HardwareItem(id: "mem", symbol: "memorychip", name: "Memory", detail: "48 GB, shared by CPU and GPU", control: .readOnly("macOS manages memory."))]
        d += s.fans.map { HardwareItem(id: "fan-\($0.index)", symbol: "fan", name: "Fan \($0.index + 1)", detail: "1,350–5,777 RPM", control: .fans) }
        if fans == 0 { d.append(HardwareItem(id: "fan-none", symbol: "fan", name: "Fans", detail: "None reported", control: .readOnly("This Mac reports no controllable fans."))) }
        d.append(HardwareItem(id: "display-1", symbol: laptop ? "laptopcomputer" : "display", name: laptop ? "Built-in display" : "Desk screen", detail: "Screen", control: laptop ? .displayPage("") : .readOnly("Not changed."), mode: "3456 × 2234, 120 Hz"))
        if laptop { d.append(HardwareItem(id: "power-1", symbol: "battery.75percent", name: "Battery", detail: "InternalBattery-0", control: .batteryPage(""))) }
        s.devices = d
        var h = HelperStatus(); h.gpuMemoryRange = GPUMemoryRange(totalMB: 49_152, defaultMB: 36_864); h.gpuMemoryLimitMB = 0; s.status = h
        return s
    }
    static func checked(_ s: HardwareFacts.Seen, simulated: Bool = false) -> HardwareFacts.Seen {
        var s = s
        s.record = CheckRecord(mac: s.mac, date: day, simulated: simulated, outcomes: ["cpu": .works, "low": .works, "gpu": .works, "fans": .works, "memory": .works, "back": .works])
        return s
    }
    static func item(_ id: String, _ s: HardwareFacts.Seen) -> ExplorerItem? { HardwareFacts.items(s).first { $0.id == id } }
}

@MainActor @Suite struct HardwareFactsTests {
    @Test func everyDeviceOfTheOldListIsStillThere() {
        for s in [Made.seen(), Made.seen(laptop: false, fans: 1), Made.seen(fans: 0)] {
            let ids = HardwareFacts.items(s).map(\.id)
            #expect(Set(s.devices.map(\.id)).isSubset(of: ids) && ids.contains("sensor") && ids.contains("power") && Set(ids).count == ids.count)
        }
    }
    @Test func aFanShowsWhatItDoesAndWhatItWasToldApart() {
        let f = Made.item("fan-0", Made.seen())!, own = Made.item("fan-1", Made.seen())!
        #expect(f.facts[0].name == "Turning now" && f.now.contains(1402.formatted()) && f.facts[0].quality == .measured)
        #expect(f.facts[1].name == "Asked for" && f.facts[1].value.contains(3000.formatted()) && f.facts[1].quality == nil)
        #expect(own.facts[1].value.contains("macOS decides") && !own.facts.contains { $0.value.contains(3000.formatted()) })
        #expect(f.note == FanFinding.limits)
        var s = Made.seen(); s.fansWanted = [3000, 2500]
        #expect(Made.item("fan-1", s)!.facts.contains { $0.name.contains("not in force") && $0.value.contains(2500.formatted()) })
        s.fanSpots = [1, 0]                                    // sides swapped by the person
        #expect(Made.item("fan-0", s)!.part == .fan(1) && Made.item("fan-0", s)!.name == "Left fan")
    }
    @Test func missingReadingsAreNeverAZero() {
        var s = Made.seen(); s.sample = TelemetrySample(); s.sample.date = Made.day
        for id in ["cpu", "ane", "media", "mem", "sensor", "power"] { #expect(Made.item(id, s)!.facts[0].quality == .unavailable, "\(id)") }
        #expect(Made.item("sensor", s)!.capability.found.answer == .no && Made.item("power", s)!.now == "No reading")
        var old = Made.seen(); old.now = Made.day.addingTimeInterval(60)
        for id in ["cpu", "gpu-1", "mem", "sensor", "fan-0"] { #expect(Made.item(id, old)!.facts[0].quality == .stale && Made.item(id, old)!.now.hasSuffix("(stale)") && ExplorerTable.words(Made.item(id, old)!).contains("(stale)"), "\(id)") }
    }
    @Test func answersFollowTheHelperTheCheckAndTheSystem() {
        let s = Made.seen()
        #expect(Made.item("gpu-1", s)!.capability.opensControl && !Made.item("gpu-1", s)!.capability.proven)
        #expect(["cpu", "gpu-1", "mem", "fan-0"].allSatisfy { Made.item($0, Made.checked(s))!.capability.proven })
        #expect(["cpu", "gpu-1", "mem", "fan-0"].allSatisfy { !Made.item($0, Made.checked(s, simulated: true))!.capability.proven })
        var held = s; held.status?.undocumentedHeld = true
        #expect(!Made.item("fan-0", held)!.capability.opensControl && Made.item("fan-0", held)!.way?.page == "check" && Made.item("cpu", held)!.capability.opensControl)
        var alone = s; alone.helper = .missing; alone.status = nil
        #expect(Made.item("gpu-1", alone)!.way?.page == "helper" && !Made.item("gpu-1", alone)!.capability.opensControl)
        #expect(Made.item("display-1", alone)!.capability.opensControl)       // brightness needs no helper
        #expect(Made.item("ane", s)!.capability.changeable.answer == .no && Made.item("ane", s)!.way == nil && Made.item("battery", s) == nil)
        #expect(Made.item("power-1", s)!.way?.page == "battery" && Made.item("power-1", s)!.capability.changeable.answer == .no)
    }
    @Test func anUnknownDeviceIsListedWithoutAPlaceOrAWay() {
        var s = Made.seen()
        s.devices.append(HardwareItem(id: "gpu-2", symbol: "square.stack.3d.up.fill", name: "GPU 2", detail: "Driver: Other", control: .readOnly("macOS offers no power control for this device."), recognised: false))
        let i = Made.item("gpu-2", s)!
        #expect(i.part == nil && i.way == nil && !i.capability.opensControl && i.capability.found.why.contains("not a device PerfLimiter knows"))
    }
    @Test func aLimitIsOnlyDeniedByAHelperThatAnswers() {
        func asked(_ s: HardwareFacts.Seen) -> String? { Made.item("gpu-1", s)!.facts.first { $0.name == "Asked for" }?.value }
        var s = Made.seen(); #expect(asked(s) == "No limit")
        s.status?.gpuCapW = 20; #expect(asked(s) == "At most 20 W")
        s.helper = .missing; #expect(asked(s)?.contains("Unknown") == true)              // what it said last may no longer hold
        #expect(Made.item("mem", s)!.facts.allSatisfy { !$0.name.contains("GPU") })
        s.status = nil; #expect(asked(s)?.contains("Unknown") == true)
        s.helper = .ready; #expect(asked(s) == "Not known yet")
    }
    @Test func anotherScreenIsNeverTheLid() {
        let extra = HardwareItem(id: "display-2", symbol: "display", name: "Studio Screen", detail: "External display", control: .readOnly("Not changed."), mode: "5120 × 2880, 60 Hz")
        var s = Made.seen(); s.devices.insert(extra, at: 0)
        let out = Made.item("display-2", s)!, own = Made.item("display-1", s)!
        #expect(out.part == nil && own.part == .display && out.note!.contains("not in the picture"))
        #expect(out.capability.readable.answer == .yes && own.capability.readable.answer == .yes)       // one rule for the same facts
        s.devices.removeAll { $0.id == "display-1" }                             // the lid is shut
        #expect(Made.item("display-2", s)!.part == nil)
        s.devices[0].mode = nil; #expect(Made.item("display-2", s)!.capability.readable.answer == .no)
        var desk = Made.seen(laptop: false, fans: 1); desk.devices.append(extra)
        #expect(HardwareFacts.items(desk).filter { $0.part == .display }.map(\.id) == ["display-1"])
    }
    @Test func aFanSaysWhenItWasRead() {
        var s = Made.seen()
        #expect(Made.item("fan-0", s)!.updated == Made.day)
        s.fansReadAt = Made.day.addingTimeInterval(-60)                          // the controller stopped answering, the rest did not
        #expect(Made.item("fan-0", s)!.facts[0].quality == .stale && Made.item("cpu", s)!.facts[0].quality == .measured)
    }
    @Test func theProcessorNeedsBothItsChecks() {
        var s = Made.checked(Made.seen()); #expect(Made.item("cpu", s)!.capability.proven)
        s.record?.outcomes["low"] = .fails
        #expect(Made.item("cpu", s)!.capability.effect.answer == .no && Made.item("cpu", s)!.capability.effect.why.contains("Low Power Mode"))
    }
    @Test func memoryIsDescribedTheSameEverywhere() {
        let old = HardwareInventory.scan(chip: Made.seen().chip, fans: [], screens: []).first { $0.id == "mem" }
        guard case .readOnly(let why)? = old?.control else { Issue.record("no memory"); return }
        #expect(why.contains("GPU’s share") && Made.item("mem", Made.seen())!.capability.changeable.why.contains("Only the GPU’s share"))
    }
    @Test func aStoppedCheckThatLeftSomethingBehindIsRemembered() {
        let chip = Made.seen().chip, good: [(id: String, outcome: DeviceCheck.Outcome)] = [("gpu", .works), ("back", .works)], bad: [(id: String, outcome: DeviceCheck.Outcome)] = [("gpu", .partly), ("back", .fails)]
        let first = CheckMemory.next(after: nil, chip: chip, started: true, stopped: false, outcomes: good, simulated: false, now: Made.day)
        let r = CheckMemory.next(after: first, chip: chip, started: true, stopped: true, outcomes: bad, simulated: false)
        #expect(r?.outcomes == ["gpu": .works, "back": .fails] && r?.date == Made.day)
        #expect(CheckMemory.next(after: nil, chip: chip, started: true, stopped: true, outcomes: bad, simulated: false)?.outcomes == ["back": .fails])
        var other = first; other?.mac.model = "Mac0,2"
        #expect(CheckMemory.next(after: other, chip: chip, started: true, stopped: true, outcomes: bad, simulated: false)?.outcomes == ["back": .fails])
        #expect(CheckMemory.next(after: first, chip: chip, started: true, stopped: true, outcomes: good, simulated: false) == nil)
        #expect(CheckMemory.next(after: first, chip: chip, started: true, stopped: true, outcomes: bad, simulated: true) == nil)
    }
    @Test func theShapeFollowsTheMacAndNotItsReadings() {
        #expect(HardwareFacts.shape(Made.seen()) == MachineShape(form: .laptop, fans: 2))
        #expect(HardwareFacts.shape(Made.seen(laptop: false, fans: 1)) == MachineShape(form: .desktop, fans: 1))
        #expect(HardwareFacts.shape(Made.seen(fans: 0)).fans == 0)
        var hot = Made.seen(); hot.sample.socTempC = 104; hot.sample.gpuUsage = 1
        #expect(HardwareFacts.shape(hot) == HardwareFacts.shape(Made.seen()))
    }
    @Test func onlyAFinishedCheckIsKept() {
        let chip = Made.seen().chip, o: [(id: String, outcome: DeviceCheck.Outcome)] = [("gpu", .works), ("fans", .missing), ("low", .partly), ("back", .fails)]
        let r = CheckMemory.record(chip: chip, started: true, stopped: false, outcomes: o, simulated: false, now: Made.day)
        #expect(r?.outcomes == ["gpu": .works, "fans": .missing, "low": .unclear, "back": .fails] && r?.mac.model == "Mac0,1")
        #expect(CheckMemory.record(chip: chip, started: true, stopped: true, outcomes: o, simulated: false) == nil && CheckMemory.record(chip: chip, started: false, stopped: false, outcomes: o, simulated: false) == nil)
        let name = "pl-check-\(UUID().uuidString)", d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        #expect(CheckMemory.load(d) == nil)
        CheckMemory.save(r!, d)
        #expect(CheckMemory.load(d) == r)
    }
}

@MainActor @Suite struct ExplorerDeskTests {
    @Test func theArrowsWalkTheListAndClosingRemembersTheRow() {
        let desk = ExplorerDesk(asTable: false, keep: { _ in }), ids = ["a", "b", "c"]
        desk.step(1, in: ids); #expect(desk.chosen == "a")
        desk.step(1, in: ids); desk.step(1, in: ids); desk.step(1, in: ids); #expect(desk.chosen == "c")
        desk.choose(nil); #expect(desk.chosen == nil && desk.last == "c")
        desk.step(-1, in: ids); #expect(desk.chosen == "c")                       // it opens again where it was
        desk.step(-1, in: ids); #expect(desk.chosen == "b")
    }
    @Test func turningIsForgottenWithTheNextPart() {
        let desk = ExplorerDesk(asTable: false, keep: { _ in }), l = MachineLayout(MachineShape(form: .laptop, fans: 2))
        desk.turned(40, 10, by: true, from: .overview(l, aspect: 1.4))
        #expect(desk.isTurned && desk.held && desk.pose(l, part: nil, aspect: 1.4).camera != .overview(l, aspect: 1.4))
        desk.choose("gpu-1")
        #expect(!desk.isTurned && !desk.held && desk.pose(l, part: .gpu, aspect: 1.4).chosen == .gpu)
        #expect(desk.pose(l, part: .fan(7), aspect: 1.4).chosen == nil)           // a fan that is not drawn lifts nothing
    }
    @Test func turningPastTheStopCostsNothingOnTheWayBack() {
        let desk = ExplorerDesk(asTable: false, keep: { _ in }), l = MachineLayout(MachineShape(form: .laptop, fans: 2)), base = desk.base(l, part: nil, aspect: 1.4)
        func yaw() -> Double { desk.pose(l, part: nil, aspect: 1.4).camera.yaw }
        for _ in 0..<9 { desk.turned(-15, -40, by: false, from: base) }
        #expect(yaw() == MachineCamera.turnRange.upperBound)
        desk.turned(15, 20, by: false, from: base)
        #expect(yaw() == MachineCamera.turnRange.upperBound - 15 && desk.pose(l, part: nil, aspect: 1.4).camera.pitch == MachineCamera.pitchRange.lowerBound + 20)
    }
    @Test func theTagStaysInThePicture() {
        let size = CGSize(width: 200, height: 42), b = CGSize(width: 440, height: 344)
        for x in stride(from: 0.0, through: 440, by: 20) { for y in stride(from: 0.0, through: 344, by: 20) {
            let c = PartTag.corner(anchor: CGPoint(x: x, y: y), size: size, bounds: b)
            #expect(c.x >= 10 && c.x + size.width <= b.width - 10 && c.y >= 10 && c.y + size.height <= b.height - 40)
        } }
    }
}

// MARK: - the live picture

@MainActor private final class Bench {
    let window: NSWindow, canvas = MachineCanvas()
    let shape = MachineShape(form: .laptop, fans: 2)
    var layout: MachineLayout { MachineLayout(shape) }
    init() {
        _ = NSApplication.shared
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 340), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        canvas.frame = window.contentLayoutRect
    }
    func pose(_ p: MachinePart?) -> MachinePose { MachinePose(camera: p.flatMap { layout.place($0) }.map { MachineCamera.on($0, in: layout) } ?? .overview(layout), chosen: p) }
    func show(_ p: MachinePart?, seconds: Double = 0) { canvas.show(shape, dark: true, pose(p), seconds: seconds) }
}
@MainActor private func wait(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }

@MainActor @Suite(.serialized, .enabled(if: MachineView.hasMetal)) struct MachineDrawing {
    @Test func itDrawsForAChangeAndThenStandsStill() async throws {
        let b = Bench()
        b.show(nil); b.window.contentView = b.canvas; await until(b.canvas) { b.canvas.frames.value > 0 }
        #expect(!b.canvas.isPlaying && !b.canvas.rendersContinuously)
        let first = try await framesAtRest(b.canvas)
        #expect(first > 0)                                     // the counter works: the first picture was drawn
        wait(1.2)
        #expect(b.canvas.frames.value == first, "an idle view drew")
        for _ in 0..<50 { b.show(nil, seconds: 0.5) }          // what every new reading does: the same pose again
        wait(0.5)
        #expect(b.canvas.frames.value == first, "a reading made it draw")
        b.show(.gpu, seconds: 1); await until(b.canvas) { b.canvas.frames.value > first }
        let moved = try await framesAtRest(b.canvas)
        #expect(moved > first + 5, "a move is drawn in steps")
        wait(1)
        #expect(b.canvas.frames.value == moved, "it went on after the move")
    }
    @Test func hiddenItHasNoSceneAndDrawsNothing() async throws {
        let b = Bench()
        b.show(nil); b.window.contentView = b.canvas; wait(0.4)
        #expect(b.canvas.stage != nil)
        b.window.contentView = NSView(); wait(0.2)
        #expect(b.canvas.stage == nil && b.canvas.scene == nil && b.canvas.pointOfView == nil)
        let n = try await framesAtRest(b.canvas)
        b.show(.cpu, seconds: 0.4); wait(0.6)
        #expect(b.canvas.frames.value == n && b.canvas.stage == nil)
        b.window.contentView = b.canvas; await until(b.canvas) { b.canvas.frames.value > n }      // back again, in the pose asked for meanwhile
        #expect(b.canvas.stage?.chosen == .cpu && b.canvas.frames.value > n)
        b.canvas.isHidden = true
        #expect(b.canvas.stage == nil)
        b.canvas.isHidden = false
        #expect(b.canvas.stage != nil)
        // A reading that comes in while nobody can see it builds nothing either.
        b.canvas.isHidden = true
        b.show(.cpu); #expect(b.canvas.stage == nil)
        b.show(.gpu); #expect(b.canvas.stage == nil)
        b.canvas.isHidden = false
        #expect(b.canvas.stage?.chosen == .gpu)
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: b.window)
        #expect(b.canvas.stage == nil)
        b.show(.gpu); b.show(.cpu)
        #expect(b.canvas.stage == nil && b.canvas.scene == nil)
        b.window.contentView = NSView(); b.window.contentView = b.canvas       // shown once more
        #expect(b.canvas.stage?.chosen == .cpu)
    }
    @Test func aMoveCanBeTurnedAroundHalfWayWithoutAJump() async {
        let b = Bench()
        b.show(nil); b.window.contentView = b.canvas; wait(0.4)
        let far = b.layout.place(.gpu)!.lift
        b.show(.gpu, seconds: 2); await until(b.canvas) { b.canvas.stage!.height(of: .gpu, shown: true)! > far * 0.5 }
        let half = b.canvas.stage!.height(of: .gpu, shown: true)!
        #expect(half > far * 0.5 && half < far - 0.02, "\(half)")   // high enough that a fall to the bottom is seen below
        b.show(nil, seconds: 2); wait(0.03)
        let after = b.canvas.stage!.height(of: .gpu, shown: true)!
        #expect(after <= half + 0.35 && after > half - 0.45, "it jumped from \(half) to \(after)")
        await until(b.canvas) { abs(b.canvas.stage!.height(of: .gpu, shown: true)!) < 0.001 }
        #expect(abs(b.canvas.stage!.height(of: .gpu, shown: true)!) < 0.001 && b.canvas.stage!.chosen == nil)
        b.show(.gpu, seconds: 0)                               // Reduce Motion: there at once
        wait(0.05)
        #expect(abs(b.canvas.stage!.height(of: .gpu, shown: true)! - far) < 0.001)
    }
    @Test func aClickFindsThePartAndTheCaseIsNone() {
        let b = Bench()
        b.show(nil); b.window.contentView = b.canvas; wait(0.4)
        for p in [MachinePart.gpu, .fan(0), .fan(1), .battery, .display] {
            var at = b.layout.anchor(of: p)!; at.y -= b.layout.place(p)!.lift
            if case .fan = p { at.x += 0.02 }
            if p == .battery { at.x += 1.4 }                   // between two cells there is a gap
            if p == .display { at = Point3(at.x, at.y, at.z) }
            let q = b.pose(nil).camera.place(of: at, aspect: 440.0 / 340)!
            #expect(b.canvas.part(at: NSPoint(x: q.x * 440, y: (1 - q.y) * 340)) == p, "\(p)")
        }
        #expect(b.canvas.part(at: NSPoint(x: 4, y: 4)) == nil)
    }
    @Test func theNumbersAgreeWithTheRealCamera() {
        let b = Bench()
        b.show(.fan(1)); b.window.contentView = b.canvas; wait(0.3)
        let p = Point3(3, 1, -2), q = b.pose(.fan(1)).camera.place(of: p, aspect: 440.0 / 340)!, r = b.canvas.projectPoint(SCNVector3(p.x, p.y, p.z))
        #expect(abs(r.x - q.x * 440) < 1.5 && abs(r.y - (1 - q.y) * 340) < 1.5, "\(r) \(q)")
    }
    @Test func aHundredOpeningsLeaveNothingBehind() {
        @MainActor final class Weak { weak var view: MachineCanvas?; weak var stage: MachineScene?; weak var scene: SCNScene?; weak var host: NSView? }
        var kept: [Weak] = []
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 340), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let shape = MachineShape(form: .laptop, fans: 2), l = MachineLayout(shape)
        func open(_ i: Int) {
            autoreleasepool {
                let pose = MachinePose(camera: .overview(l), chosen: i % 2 == 0 ? .gpu : nil), w = Weak()
                let host = NSHostingView(rootView: MachineView(shape: shape, pose: pose, dark: i % 4 < 2, moves: true, onPick: { _ in }, onTurn: { _, _ in }).frame(width: 440, height: 340))
                window.contentView = host; host.layoutSubtreeIfNeeded(); wait(i % 10 == 0 ? 0.1 : 0.012)
                @MainActor func find(_ v: NSView) -> MachineCanvas? { if let c = v as? MachineCanvas { return c }; for x in v.subviews { if let c = find(x) { return c } }; return nil }
                let c = find(host)
                w.view = c; w.stage = c?.stage; w.scene = c?.scene; w.host = host
                #expect(w.stage != nil && w.scene != nil, "opening \(i) showed nothing")
                kept.append(w)
                window.contentView = NSView()
            }
        }
        for i in 0..<10 { open(i) }
        // The figure is that of the whole test program, and other tests may run in it. A leak grows in every round, their memory does not.
        var grown = 0.0
        for round in 0..<3 where round == 0 || grown >= 60 {
            wait(0.4); let before = Double(footprint())
            for i in 10..<100 { open(i) }
            wait(1); grown = (Double(footprint()) - before) / 1_048_576
            print("PICTURE MEMORY, unoptimised, round \(round + 1): \(Int(before / 1_048_576)) MB before 90 openings, \(Int(before / 1_048_576 + grown)) MB after")
        }
        let alive = (view: kept.filter { $0.view != nil }.count, stage: kept.filter { $0.stage != nil }.count, scene: kept.filter { $0.scene != nil }.count, host: kept.filter { $0.host != nil }.count)
        #expect(alive == (0, 0, 0, 0), "\(alive)")
        #expect(grown < 60, "\(grown) MB more after 90 further openings, three times in a row")
    }
    private func footprint() -> UInt64 {
        var u = rusage_info_v4()
        return withUnsafeMutablePointer(to: &u) { p in p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } } == 0 ? u.ri_phys_footprint : 0
    }
}

/// The keyboard and the visible part of the page, in a window as large as Settings that is never put on screen.
@MainActor @Suite(.serialized) struct ExplorerKeys {
    private func shown(_ desk: ExplorerDesk, still: Bool = true, size: NSSize = NSSize(width: 700, height: 520), text: TextSize = .standard) -> (NSWindow, NSView) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Form { Section { ExplorerView(desk: desk, seen: Made.seen(), still: still) { _ in } } }.formStyle(.grouped).frame(width: size.width, height: size.height).appAccessibility(text))
        window.contentView = host; pass(0.3, for: host)
        return (window, host)
    }
    private func find<V: NSView>(_ v: NSView, _ t: V.Type) -> V? { if let c = v as? V { return c }; for x in v.subviews { if let c = find(x, t) { return c } }; return nil }
    private func key(_ code: UInt16, _ c: String, _ w: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!
    }
    /// Asked until the card is there: its button takes Esc once the window was laid out.
    @Test func escClosesAPartWhereverTheKeyboardIs() async {
        for table in [false, true] {
            let desk = ExplorerDesk(asTable: table, keep: { _ in }), (w, host) = shown(desk)
            desk.choose("gpu-1"); pass(0.1, for: host)
            w.makeFirstResponder(nil)
            await comes(host, "nothing took Esc") { w.performKeyEquivalent(with: key(53, "\u{1b}", w)) }
            await until(host) { desk.chosen == nil }
            #expect(desk.chosen == nil && desk.last == "gpu-1")
        }
    }
    @Test(.enabled(if: MachineView.hasMetal)) func aClickInThePictureBringsTheKeyboardAlong() async {
        let desk = ExplorerDesk(asTable: false, keep: { _ in }), (w, host) = shown(desk, still: false)
        w.makeFirstResponder(nil)
        find(host, MachineCanvas.self)!.onPick?(.gpu); await until(host) { desk.chosen == "gpu-1" && w.firstResponder !== w }; pass(0.1, for: host)
        #expect(desk.chosen == "gpu-1" && w.firstResponder !== w, "\(String(describing: w.firstResponder))")
        w.firstResponder?.keyDown(with: key(125, "\u{F701}", w)); await until(host) { desk.chosen != "gpu-1" }
        #expect(desk.chosen == "ane")
        w.firstResponder?.keyDown(with: key(53, "\u{1b}", w)); await until(host) { desk.chosen == nil }
        #expect(desk.chosen == nil)
        w.contentView = NSView()
    }
    @Test func atTheLargestTextTheHeadOfTheCardIsInSight() {
        for id in ["cpu", "power"] {
            let desk = ExplorerDesk(asTable: false, keep: { _ in }), (w, host) = shown(desk, size: NSSize(width: 1000, height: 660), text: .largest)
            desk.choose(id); pass(0.7, for: host)
            guard let spot = find(host, Reveal.Spot.self) else { Issue.record("no card for \(id)"); continue }
            let at = spot.convert(spot.bounds, to: nil)
            #expect(at.maxY <= 660 && at.maxY > 80, "\(id): the head of the card is at \(at.maxY) of 660")
            w.contentView = NSView()
        }
    }
    @Test func theCardOfTheTableOpensInSight() {
        for id in ["cpu", "gpu-1", "fan-1", "power"] {
            let desk = ExplorerDesk(asTable: true, keep: { _ in }), (w, host) = shown(desk)
            desk.choose(id); pass(0.7, for: host)
            guard let spot = find(host, Reveal.Spot.self) else { Issue.record("no card for \(id)"); continue }
            let at = spot.convert(spot.bounds, to: nil)
            #expect(at.maxY <= 520 && at.maxY > 200, "\(id): the head of the card is at \(at.maxY) of 520")
            if let dir = ProcessInfo.processInfo.environment["PERFLIMITER_RENDER_DIR"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("window-table-\(id).png"))
            }
            w.contentView = NSView()
        }
    }
}

// MARK: - the finished picture

private let lookFolder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/look")

@MainActor @Suite(.serialized, .enabled(if: MachineView.hasMetal)) struct MachineStillTests {
    /// Written anew with PERFLIMITER_WRITE_STILLS=1 after a change of the scene.
    @Test func everyFinishedPictureIsWhatTheSceneDraws() throws {
        let h = MachineStill.height, size = CGSize(width: h * MachineStill.aspect, height: h)
        for s in MachineStill.shapes { for dark in [true, false] {
            let l = MachineLayout(s), name = MachineStill.name(s, dark: dark), file = lookFolder.appendingPathComponent(name)
            guard let i = MachineView.still(s, MachinePose(camera: .overview(l, aspect: MachineStill.aspect), chosen: nil), dark: dark, size: size), let c = i.cgImage(forProposedRect: nil, context: nil, hints: nil) else { Issue.record("no picture of \(name)"); continue }
            if ProcessInfo.processInfo.environment["PERFLIMITER_WRITE_STILLS"] == "1", let d = CGImageDestinationCreateWithURL(file as CFURL, "public.heic" as CFString, 1, nil) {
                CGImageDestinationAddImage(d, c, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
                #expect(CGImageDestinationFinalize(d))
            }
            let kept = try #require(MachineStill.load(s, dark: dark, in: lookFolder), "\(name) is missing").cgImage(forProposedRect: nil, context: nil, hints: nil)
            let far = zip(Self.small(c), Self.small(try #require(kept))).map { abs(Int($0) - Int($1)) }
            #expect(Double(far.reduce(0, +)) / Double(far.count) < 5, "\(name) no longer shows the scene")
        } }
    }
    private static func small(_ i: CGImage) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: 300 * 100 * 4)
        let c = CGContext(data: &p, width: 300, height: 100, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .high; c.draw(i, in: CGRect(x: 0, y: 0, width: 300, height: 100))
        return withExtendedLifetime(c) { p }
    }
    private func find<V: NSView>(_ v: NSView, _ t: V.Type) -> V? { if let c = v as? V { return c }; for x in v.subviews { if let c = find(x, t) { return c } }; return nil }
    /// Really lets go of the main thread, so that what was put off can run.
    private func rest(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    private func shown(_ desk: ExplorerDesk, finished: Bool = true, wide: Bool = true) async -> (NSWindow, NSView) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 520), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ExplorerView(desk: desk, seen: Made.seen(), finished: { finished ? MachineStill.load($0, dark: $1, in: lookFolder) : nil }) { _ in }.frame(width: wide ? 700 : nil, height: 520))
        window.contentView = host; host.layoutSubtreeIfNeeded(); await rest(0.3); pass(0.05, for: host)
        return (window, host)
    }
    @Test func thePageOpensWithoutASceneAndLetsGoOfItAgain() async {
        let desk = ExplorerDesk(asTable: false, keep: { _ in }); desk.patience = .milliseconds(300)
        let (w, host) = await shown(desk)
        #expect(find(host, MachineCanvas.self) == nil && !desk.awake, "opening the page used the graphics chip")
        let lift = MachineLayout(MachineShape(form: .laptop, fans: 2)).place(.gpu)!.lift
        desk.choose("gpu-1")
        await until(host) { abs((find(host, MachineCanvas.self)?.stage?.height(of: .gpu, shown: true) ?? 0) - lift) < 0.01 }
        let live = find(host, MachineCanvas.self)
        #expect(live?.stage?.chosen == .gpu && desk.drawn)
        #expect(abs((live?.stage?.height(of: .gpu, shown: true) ?? 0) - lift) < 0.01, "it did not arrive at the part")
        desk.choose(nil); pass(0.05, for: host); desk.choose("cpu"); await rest(0.6); pass(0.1, for: host)
        #expect(find(host, MachineCanvas.self) != nil && live?.stage?.chosen == .cpu, "it was let go with a part open")
        desk.choose(nil); await until(host) { !desk.awake && find(host, MachineCanvas.self) == nil && live?.stage == nil }
        #expect(find(host, MachineCanvas.self) == nil && !desk.awake && !desk.drawn && live?.stage == nil)
        desk.turned(15, 0, by: false, from: desk.base(MachineLayout(MachineShape(form: .laptop, fans: 2)), part: nil, aspect: 1.4)); await until(host) { desk.drawn && find(host, MachineCanvas.self)?.stage != nil }
        #expect(find(host, MachineCanvas.self)?.stage != nil && desk.drawn, "turning did not bring the live picture")
        w.contentView = NSView()
    }
    /// Too narrow for the finished picture at first, then wide enough while a part is open, as when the sidebar is dragged.
    @Test func theFinishedPictureNeverCoversAnOpenPart() async {
        let desk = ExplorerDesk(asTable: false, keep: { _ in }); desk.patience = .milliseconds(300)
        let (w, _) = await shown(desk, wide: false)
        guard let host = w.contentView else { return }
        w.setContentSize(NSSize(width: 560, height: 520)); host.layoutSubtreeIfNeeded()
        await until(host) { desk.drawn }
        #expect(find(host, MachineCanvas.self) != nil && desk.drawn && !desk.awake, "the live picture was there at once and has drawn")
        desk.choose("gpu-1"); await rest(0.2)
        let live = find(host, MachineCanvas.self)
        w.setContentSize(NSSize(width: 700, height: 520)); host.layoutSubtreeIfNeeded(); await rest(0.3)
        #expect(find(host, MachineCanvas.self) === live && desk.awake && desk.drawn, "a picture of the whole computer lies over the part")
        // Closed again: the live one goes, and the finished one is there and not nothing.
        desk.choose(nil); await until(host) { find(host, MachineCanvas.self) == nil }
        #expect(!desk.awake && !desk.drawn)
        w.contentView = NSView()
    }
    @Test func aUPSDoesNotTakeThePlaceOfTheMacsPower() throws {
        var ups = try #require(HardwareFacts.items(Made.seen()).first { $0.id == "power" })
        let own = ups; ups.id = "power-1"
        #expect(ExplorerView.picked(.power, in: [ups, own])?.id == "power")
    }
    @Test(arguments: [true, false]) func itSitsWhereTheLiveOneDoes(dark: Bool) {
        func page(_ still: Bool) -> some View {
            Form { Section { ExplorerView(desk: ExplorerDesk(asTable: false, keep: { _ in }), seen: Made.seen(), still: still, finished: { MachineStill.load($0, dark: $1, in: lookFolder) }) { _ in } } }.formStyle(.grouped).scrollDisabled(true)
        }
        let look = dark ? "dark" : "light"
        #expect(render(page(false), width: 740, name: "opening-\(look)", dark: dark) == render(page(true), width: 740, name: "opening-live-\(look)", dark: dark))
    }
    /// A Mac without a finished picture: the live one is there from the start, a moment after the page.
    @Test func withoutAFinishedPictureItIsLiveFromTheStart() async {
        let desk = ExplorerDesk(asTable: false, keep: { _ in }), (w, host) = await shown(desk, finished: false)
        await until(host) { find(host, MachineCanvas.self)?.stage != nil }
        #expect(find(host, MachineCanvas.self)?.stage != nil)
        w.contentView = NSView()
    }
}

// MARK: - what it looks like

@MainActor @Suite struct ExplorerPictures {
    private func page(_ s: HardwareFacts.Seen, _ chosen: String?, table: Bool = false, metal: Bool = true, size: TextSize = .standard) -> some View {
        let desk = ExplorerDesk(asTable: table, keep: { _ in })
        desk.choose(chosen)
        return Form { Section { ExplorerView(desk: desk, seen: s, still: true, metal: metal) { _ in } } header: { Text("Inside this Mac") } }.formStyle(.grouped).scrollDisabled(true).appAccessibility(size)
    }
    @Test(.enabled(if: MachineView.hasMetal), arguments: [true, false]) func aNotebook(dark: Bool) {
        let look = dark ? "dark" : "light", s = Made.checked(Made.seen())
        #expect(render(page(s, nil), width: 740, name: "explorer-notebook-\(look)", dark: dark).height > 380)
        for id in ["gpu-1", "fan-0", "sensor", "mem"] { #expect(render(page(s, id), width: 740, name: "explorer-\(id)-\(look)", dark: dark).height > 480) }
        #expect(render(page(s, "gpu-1", table: true), width: 740, name: "explorer-table-\(look)", dark: dark).width == 740)
        #expect(render(page(s, nil, table: true), width: 640, name: "explorer-table-narrow-\(look)", dark: dark).width == 640)      // the sidebar at its widest
    }
    @Test func aSecondScreen() {
        var s = Made.seen(); s.devices.insert(HardwareItem(id: "display-2", symbol: "display", name: "Studio Screen", detail: "External display", control: .readOnly("Not changed."), mode: "5120 × 2880, 60 Hz"), at: 7)
        #expect(render(page(s, "display-2"), width: 740, name: "explorer-second-screen").height > 380)
    }
    @Test func otherMacs() {
        _ = render(page(Made.seen(laptop: false, fans: 1), "fan-0"), width: 740, name: "explorer-desktop")
        _ = render(page(Made.seen(fans: 0), "fan-none"), width: 740, name: "explorer-fanless", dark: false)
        var bare = Made.seen(laptop: false, fans: 2); bare.helper = .missing; bare.status = nil
        _ = render(page(bare, "gpu-1", metal: false), width: 740, name: "explorer-no-metal", dark: false)
        _ = render(page(bare, nil, metal: false), width: 740, name: "explorer-no-metal-dark")
        var none = Made.seen(); none.devices = []
        #expect(render(page(none, nil), width: 740, name: "explorer-looking").height > 300)
    }
    @Test func theTableSaysEverythingTheCardSays() {
        for i in HardwareFacts.items(Made.seen()) {
            let w = ExplorerTable.words(i)
            #expect(i.facts.allSatisfy { w.contains($0.name + ": " + $0.value) } && DeviceCapability.Question.allCases.allSatisfy { w.contains($0.title + ": " + i.capability[$0].answer.word) })
        }
    }
    @Test func atTheLargestTextNothingIsWiderThanThePage() {
        let s = Made.checked(Made.seen())
        #expect(render(page(s, "gpu-1", size: .largest), width: 1040, name: "explorer-largest", dark: false).width == 1040)
        #expect(render(page(s, nil, table: true, size: .largest), width: 1040, name: "explorer-table-largest").width == 1040)
        #expect(render(page(s, "fan-0", size: .larger), width: 940, name: "explorer-larger").width == 940)
    }
}

/// The page itself with the app's own model, only in a run that is cut off from the helper and from this Mac's settings.
@MainActor @Suite(.serialized, .enabled(if: HelperClient.isolated && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil)) struct HardwarePage {
    @Test func thePageShowsTheModelsDevices() {
        let made = Made.seen(), model = AppModel(helper: HelperClient())
        model.stopMonitoring()
        model.helperInstalled = false; model.helperReachable = false      // whatever this Mac has installed
        model.sample = made.sample; model.fans = made.fans; model.battery = made.battery; model.hardware = made.devices
        let seen = model.hardwareSeen
        #expect(seen.helper == .missing, "\(seen.helper)")
        #expect(HardwareFacts.items(seen).map(\.id).sorted() == (made.devices.map(\.id) + ["sensor", "power"]).sorted())
        #expect(HardwareFacts.items(seen).allSatisfy { !$0.capability.proven })
        for dark in [true, false] {
            #expect(render(HardwareTab().environmentObject(model).frame(height: 1500), width: 740, name: "hardware-page-\(dark ? "dark" : "light")", dark: dark).height >= 1500)
        }
        // Another size or rate of a screen: the list is made anew, with this Mac's own devices in place of the invented ones.
        let host = NSHostingView(rootView: HardwareTab().environmentObject(model).frame(width: 740, height: 900)), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; host.layoutSubtreeIfNeeded(); wait(0.2)
        #expect(model.hardware.first?.name == "Apple M9 Test CPU")
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil); wait(0.2)
        #expect(model.hardware.first?.name != "Apple M9 Test CPU" && !model.hardware.isEmpty)
        window.contentView = NSView()
    }
}
