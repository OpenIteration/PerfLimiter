// MachineView.swift — shows the computer of MachineScene, and draws only when something about the picture changes.
//
//   • rendersContinuously and isPlaying stay false: SceneKit draws a frame for a change and for the length of a move, then stops.
//   • A new reading is no change: readings are ordinary text over the picture and never reach the scene.
//   • Out of its window the view lets go of the scene, and with it of all meshes, pictures and graphics memory.
//   • The page opens with a finished picture (MachineStill). The first thing a process draws with the graphics chip takes
//     macOS some hundred megabytes for a second, whatever it is, so nothing is drawn until a part is chosen or the picture turned.
//   • Without Metal there is FlatMachine, a drawing of the same parts from above.
import SwiftUI
import SceneKit
import Metal
import PerfLimiterCore

/// What the picture shows, complete. The same pose twice draws nothing.
struct MachinePose: Equatable {
    var camera: MachineCamera
    var chosen: MachinePart?
}

final class MachineCanvas: SCNView, SCNSceneRendererDelegate {
    private(set) var stage: MachineScene?
    private(set) var pose: MachinePose?
    private var shape: MachineShape?, dark = true
    private var tokens: [NSObjectProtocol] = []
    /// Its window was closed and has not come back.
    private var closed = false
    private var seen: Bool { window != nil && !closed && !isHiddenOrHasHiddenAncestor }
    var onPick: ((MachinePart?) -> Void)?
    var onTurn: ((_ right: Double, _ down: Double) -> Void)?
    /// Where the finished picture over this view leaves off. The scene begins there, and moves on once its first frame is seen.
    var entry: MachinePose?
    var onFirst: (() -> Void)?
    /// Build the scene a moment later, so that the click or the page is seen first.
    var raisesLater = false
    private var firstMove = 0.0
    /// Frames SceneKit has drawn for this view. Read by the tests; counted on SceneKit's own thread.
    let frames = FrameCount()
    final class FrameCount: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        var value: Int { lock.lock(); defer { lock.unlock() }; return n }
        func add() { lock.lock(); n += 1; lock.unlock() }
        private var first = false
        /// The next frame is the first one of a scene.
        var awaited: Bool { get { lock.lock(); defer { lock.unlock() }; return first } set { lock.lock(); first = newValue; lock.unlock() } }
    }

    init() {
        super.init(frame: .zero, options: nil)
        rendersContinuously = false; isPlaying = false; loops = false
        antialiasingMode = .multisampling4X
        allowsCameraControl = false; autoenablesDefaultLighting = false
        delegate = self
        setAccessibilityElement(false)          // the list beside it says the same in words
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    nonisolated func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        frames.add()
        if frames.awaited { frames.awaited = false; Self.next { [weak self] in self?.arrived() } }
    }
    /// In the next turn of the run loop, also while a menu is open or a hand drags.
    private nonisolated static func next(_ act: @escaping @MainActor @Sendable () -> Void) {
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { act() } }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
    private func arrived() {
        guard stage != nil else { return }
        let from = entry
        entry = nil; onFirst?()
        if let from, let pose, from != pose { move(to: pose, seconds: firstMove) }
    }

    /// `seconds` = 0 puts it there at once. A move in progress is left from where it is.
    func show(_ shape: MachineShape, dark: Bool, _ pose: MachinePose, seconds: Double) {
        let fresh = shape != self.shape || dark != self.dark || stage == nil
        self.shape = shape; self.dark = dark
        guard fresh || pose != self.pose else { return }
        self.pose = pose
        if entry != nil { firstMove = seconds; if stage != nil, !fresh { return } }      // it is on its way: `arrived` goes on to the newest pose
        guard seen else { return }                  // kept for later: a reading that comes in never builds a scene nobody sees
        if fresh { raiseSoon(); return }
        move(to: pose, seconds: seconds)
    }
    private func move(to pose: MachinePose, seconds: Double) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = seconds
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.0, 0.16, 1.0)
        stage?.look(pose.camera, chosen: pose.chosen)
        SCNTransaction.commit()
    }

    private func raiseSoon() {
        guard raisesLater else { raise(); return }
        Self.next { [weak self] in if let self, self.stage == nil || self.stage?.layout.shape != self.shape || self.stageDark != self.dark { self.raise() } }
    }
    private var stageDark = true
    private func raise() {
        guard seen, let shape, let pose else { return }
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0
        let s = MachineScene(MachineLayout(shape), dark: dark)
        let start = entry ?? pose
        s.look(start.camera, chosen: start.chosen)
        SCNTransaction.commit()
        frames.awaited = true; stageDark = dark
        stage = s; scene = s.scene; pointOfView = s.cameraNode
    }
    func drop() {
        guard stage != nil || scene != nil else { return }
        pointOfView = nil; scene = nil; stage = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tokens.forEach(NotificationCenter.default.removeObserver); tokens = []; closed = false
        guard let w = window else { drop(); return }
        if stage == nil { raiseSoon() }
        // A closed window may keep its views. The page itself is also taken out of a hidden window (SettingsView).
        func on(_ name: Notification.Name, _ act: @escaping @MainActor (MachineCanvas) -> Void) {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self { act(self) } } })
        }
        on(NSWindow.willCloseNotification) { $0.closed = true; $0.drop() }
        // The same window opened once more.
        for back in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
            on(back) { v in if v.closed, v.window?.isVisible == true { v.closed = false; if v.stage == nil { v.raise() } } }
        }
    }
    override func viewDidHide() { super.viewDidHide(); drop() }
    override func viewDidUnhide() { super.viewDidUnhide(); if stage == nil { raise() } }
    deinit { tokens.forEach(NotificationCenter.default.removeObserver) }

    // MARK: the hand

    private var down: NSPoint?, dragged = false
    override var acceptsFirstResponder: Bool { false }
    override func scrollWheel(with e: NSEvent) { nextResponder?.scrollWheel(with: e) }     // the page scrolls, the picture never holds it
    override func mouseDown(with e: NSEvent) { down = e.locationInWindow; dragged = false }
    override func mouseDragged(with e: NSEvent) {
        guard let d = down else { return }
        if !dragged, hypot(e.locationInWindow.x - d.x, e.locationInWindow.y - d.y) < 3 { return }
        dragged = true
        onTurn?(e.deltaX, e.deltaY)
    }
    override func mouseUp(with e: NSEvent) {
        defer { down = nil }
        if down != nil, !dragged { onPick?(part(at: convert(e.locationInWindow, from: nil))) }
    }
    func part(at p: NSPoint) -> MachinePart? {
        let hits = hitTest(p, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue, .ignoreHiddenNodes: true])
        return MachineScene.part(of: hits.first?.node)
    }
}

struct MachineView: NSViewRepresentable {
    let shape: MachineShape, pose: MachinePose, dark: Bool, moves: Bool
    /// True while a hand turns the picture: it follows at once.
    var held = false
    /// The pose of the finished picture that lies over this view until `onFirst`.
    var entry: MachinePose?
    var later = false
    var onFirst: () -> Void = {}
    let onPick: (MachinePart?) -> Void
    let onTurn: (Double, Double) -> Void

    static let hasMetal = MTLCreateSystemDefaultDevice() != nil

    func makeNSView(context: Context) -> MachineCanvas {
        let v = MachineCanvas()
        v.entry = entry; v.raisesLater = later
        return v
    }
    func updateNSView(_ v: MachineCanvas, context: Context) {
        v.onPick = onPick; v.onTurn = onTurn; v.onFirst = onFirst
        let way = (v.entry ?? v.pose).map { MachineCamera.seconds(from: $0.camera, to: pose.camera) } ?? 0
        v.show(shape, dark: dark, pose, seconds: moves && !held ? way : 0)
    }
    static func dismantleNSView(_ v: MachineCanvas, coordinator: ()) { v.onPick = nil; v.onTurn = nil; v.onFirst = nil; v.delegate = nil; v.drop() }

    /// One picture without a view, for the pictures of the documentation and of the tests.
    static func still(_ shape: MachineShape, _ pose: MachinePose, dark: Bool, size: CGSize, scale: CGFloat = 2) -> NSImage? {
        guard let device = MTLCreateSystemDefaultDevice(), size.width > 1, size.height > 1 else { return nil }
        let s = MachineScene(MachineLayout(shape), dark: dark), r = SCNRenderer(device: device, options: nil)
        s.look(pose.camera, chosen: pose.chosen)
        r.scene = s.scene; r.pointOfView = s.cameraNode
        let image = r.snapshot(atTime: 0, with: CGSize(width: size.width * scale, height: size.height * scale), antialiasingMode: .multisampling4X)
        image.size = size
        return image
    }
}

/// The whole computer as a finished picture: one file for each kind of case, number of fans, light and dark, drawn by this
/// app's own scene (MachineStillTests writes them). The camera of the overview is the same for every picture that is wider
/// than `narrowest` (but not for a desktop without a screen, which has none), so one wide file fits them all; what is too much at the sides is cut off.
enum MachineStill {
    static let narrowest = 1.25, aspect = 3.0, height = 344.0
    static let shapes = [0, 1, 2].map { MachineShape(form: .laptop, fans: $0) } + [1, 2].map { MachineShape(form: .desktop, fans: $0) }
    static func name(_ s: MachineShape, dark: Bool) -> String {
        "machine-\(s.form == .laptop ? "notebook" : "desktop")-\(s.fans)-\(dark ? "dark" : "light").heic"
    }
    static let folder = Bundle.main.resourceURL?.appendingPathComponent("look")
    /// Nil for a Mac there is no picture of. The scene is then shown from the start.
    @MainActor static func load(_ s: MachineShape, dark: Bool, in folder: URL? = folder) -> NSImage? {
        guard shapes.contains(s), let folder else { return nil }
        let file = folder.appendingPathComponent(name(s, dark: dark))
        if let k = kept, k.file == file { return k.image }
        guard let i = NSImage(contentsOf: file), let r = i.representations.first, abs(Double(r.pixelsWide) / Double(r.pixelsHigh) - aspect) < 0.01 else { return nil }
        kept = (file, i)
        return i
    }
    /// Only the newest one, because the page asks with every reading.
    @MainActor private static var kept: (file: URL, image: NSImage)?
    static func fits(_ size: CGSize) -> Bool { size.height > 1 && (narrowest...aspect).contains(size.width / size.height) }
}

/// The same parts seen from above, in plain shapes: for a Mac or a virtual machine without Metal.
struct FlatMachine: View {
    let layout: MachineLayout, chosen: MachinePart?
    let onPick: (MachinePart?) -> Void
    @Environment(\.colorScheme) private var scheme

    static let foot = 26.0
    static func middle(_ p: MachinePart, _ l: MachineLayout, in size: CGSize) -> CGPoint {
        guard let q = l.place(p) else { return .zero }
        let f = frame(q, l, in: size)
        return CGPoint(x: p == .memory ? f.maxX - f.width * 0.08 : f.midX, y: f.midY)
    }
    /// The screen would cover the rest from above, so it is a bar behind the case.
    static func frame(_ p: PartPlace, _ l: MachineLayout, in size: CGSize) -> CGRect {
        let deep = l.enclosure.z + 1.6, unit = min(size.width / (l.enclosure.x + 0.8), size.height / (deep + 0.6))
        let x0 = size.width / 2, y0 = size.height / 2 + 0.7 * unit
        if p.part == .display { return CGRect(x: x0 - l.enclosure.x / 2 * unit, y: y0 - (l.enclosure.z / 2 + 1.3) * unit, width: l.enclosure.x * unit, height: 0.8 * unit) }
        return CGRect(x: x0 + (p.middle.x - p.size.x / 2) * unit, y: y0 + (p.middle.z - p.size.z / 2) * unit, width: p.size.x * unit, height: p.size.z * unit)
    }
    var body: some View {
        GeometryReader { g in
            let shell = PartPlace(part: .cpu, middle: Point3(0, 0, 0), size: layout.enclosure, lift: 0), r = Self.frame(shell, layout, in: g.size)
            RoundedRectangle(cornerRadius: 14).fill(Color(cgColor: Paint.teal).opacity(scheme == .dark ? 0.9 : 0.75))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(cgColor: Paint.copper), lineWidth: 1.5))
                .frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY).onTapGesture { onPick(nil) }
            // The memory first: its box also covers the chip in its middle.
            ForEach(layout.places.sorted { ($0.part == .memory ? 0 : 1) < ($1.part == .memory ? 0 : 1) }, id: \.part) { p in
                let f = Self.frame(p, layout, in: g.size), on = chosen == p.part
                let shape = p.round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 3))
                shape.fill(Color(cgColor: tint(p.part))).overlay(shape.stroke(on ? Color.white : Color(cgColor: Paint.copper).opacity(0.8), lineWidth: on ? 2.5 : 1))
                    .frame(width: max(f.width, 6), height: max(f.height, 6)).position(x: f.midX, y: f.midY)
                    .onTapGesture { onPick(p.part) }
            }
        }
        .accessibilityHidden(true)
    }
    private func tint(_ p: MachinePart) -> CGColor {
        switch p {
        case .gpu: return Paint.rgb(0.12, 0.45, 0.44)
        case .cpu: return Paint.rgb(0.60, 0.33, 0.20)
        case .neural: return Paint.rgb(0.16, 0.42, 0.48)
        case .media: return Paint.rgb(0.32, 0.38, 0.39)
        case .sensor: return Paint.copper
        case .battery: return Paint.rgb(0.34, 0.41, 0.42)
        default: return Paint.rgb(0.09, 0.14, 0.15)
        }
    }
}
