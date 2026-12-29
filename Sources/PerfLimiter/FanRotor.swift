// FanRotor.swift: the small wheel beside a live fan speed. It turns as fast as the fan was last measured to turn.
//
// It shows a speed and nothing else: what was asked for, the load and the pointer never move it. A fan that stands still has a
// wheel that stands still. A speed that is not known, or is too old, has a dash. Core Animation turns the wheel; there is no
// timer that draws and nothing here reads the hardware. The gate of Feel.swift decides whether it may move at all.
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared

/// What is known of a fan. Standing still is a reading; no reading is something else.
enum FanTurning: Equatable {
    /// This Mac has no such fan.
    case absent
    /// There is one, without a speed that holds now.
    case unknown
    case stopped
    /// `share` is the place of the speed in the range the fan reports, from 0 to 1.
    case turning(rpm: Double, share: Double)

    static func of(_ rpm: Double?, age: TimeInterval, range: ClosedRange<Double>?, hasFan: Bool = true) -> FanTurning {
        guard hasFan else { return .absent }
        guard let rpm, rpm.isFinite, rpm >= 0, age <= ReadingQuality.staleAfter else { return .unknown }
        guard rpm >= 1 else { return .stopped }
        guard let range, range.upperBound > range.lowerBound else { return .turning(rpm: rpm, share: min(1, rpm / 6000)) }
        return .turning(rpm: rpm, share: min(1, max(0, (rpm - range.lowerBound) / (range.upperBound - range.lowerBound))))
    }
    /// The fastest of the readings that are readings, with the range of that fan.
    static func fastest(_ all: [Double], age: TimeInterval, ranges: [ClosedRange<Double>], hasFan: Bool) -> FanTurning {
        guard let best = all.enumerated().filter({ $0.element.isFinite && $0.element >= 0 }).max(by: { $0.element < $1.element }) else {
            return of(nil, age: age, range: nil, hasFan: hasFan)
        }
        // With one reading missing it is not known whose speed this is.
        let range = ranges.count == all.count ? ranges[best.offset] : ranges.max { $0.upperBound < $1.upperBound }
        return of(best.element, age: age, range: range)
    }
    /// Turns in a second: slow enough to be followed by the eye, and always more for a faster fan.
    static let slowest = 0.35, quickest = 2.4
    var turns: Double {
        if case .turning(_, let share) = self { return Self.slowest + share * (Self.quickest - Self.slowest) }
        return 0
    }
    /// The exact figure. The wheel is only a sign for it.
    var words: String {
        switch self {
        case .absent, .unknown: return "—"
        case .stopped: return "off"
        case .turning(let rpm, _): return String.localizedStringWithFormat("%.0f rpm", rpm)
        }
    }
    var spoken: String { self == .unknown ? "no reading" : words }
}

/// Where the wheel stands at any time. A new speed starts from the angle and the speed the wheel has at that moment.
struct FanSpin: Equatable {
    static let ease = 0.25
    private(set) var since = 0.0, angle = 0.0, from = 0.0, to = 0.0

    /// In turns.
    func angle(at t: Double) -> Double {
        let d = max(0, t - since)
        guard to > 0, from != to else { return angle + to * d }
        let e = min(d, Self.ease)
        return angle + from * e + (to - from) * e * e / (2 * Self.ease) + to * max(0, d - Self.ease)
    }
    func speed(at t: Double) -> Double {
        let d = max(0, t - since)
        return to <= 0 || d >= Self.ease ? to : from + (to - from) * d / Self.ease
    }
    /// A fan that stands still stops the wheel at once. True when there is something new to show.
    @discardableResult mutating func turn(_ turns: Double, at t: Double) -> Bool {
        guard turns != to else { return false }
        let a = angle(at: t).truncatingRemainder(dividingBy: 1), v = speed(at: t)
        self = FanSpin(since: t, angle: a, from: turns > 0 ? v : 0, to: turns)
        return true
    }
}

final class FanRotorView: NSView {
    private let wheel = CAShapeLayer(), hub = CAShapeLayer(), dash = CAShapeLayer()
    private(set) var spin = FanSpin(), turning = FanTurning.unknown
    private var moves = false, ink = NSColor.labelColor, expires: Date?, expiry: DispatchWorkItem?
    static let blades = 5

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        for l in [wheel, hub, dash] { layer?.addSublayer(l) }
        setAccessibilityHidden(true)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    deinit { expiry?.cancel() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); paint() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); paint() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); run() }
    override func viewDidHide() { super.viewDidHide(); run() }
    override func viewDidUnhide() { super.viewDidUnhide(); run() }

    /// Blades of one shape, one fifth of a turn apart, so that the wheel is in balance.
    static func impeller(_ side: CGFloat) -> CGPath {
        let r = side / 2, all = CGMutablePath()
        for i in 0..<blades {
            let one = CGMutablePath()
            one.move(to: CGPoint(x: 0, y: r * 0.20))
            one.addCurve(to: CGPoint(x: r * 0.62, y: r * 0.74), control1: CGPoint(x: r * 0.02, y: r * 0.62), control2: CGPoint(x: r * 0.26, y: r * 0.96))
            one.addCurve(to: CGPoint(x: r * 0.20, y: 0), control1: CGPoint(x: r * 0.66, y: r * 0.44), control2: CGPoint(x: r * 0.46, y: r * 0.10))
            one.closeSubpath()
            all.addPath(one, transform: CGAffineTransform(rotationAngle: CGFloat(i) * 2 * .pi / CGFloat(blades)))
        }
        return all
    }
    private func still(_ work: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); work(); CATransaction.commit() }
    private func paint() {
        let side = min(bounds.width, bounds.height), scale = window?.backingScaleFactor ?? 2
        guard side > 0 else { return }
        var c = ink.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { c = ink.cgColor }
        let known = turning != .unknown && turning != .absent
        still {
            for l in [wheel, hub, dash] {
                l.bounds = CGRect(x: -side / 2, y: -side / 2, width: side, height: side); l.position = CGPoint(x: bounds.midX, y: bounds.midY)
                l.fillColor = c; l.contentsScale = scale
            }
            wheel.path = Self.impeller(side)
            hub.path = CGPath(ellipseIn: CGRect(x: -side * 0.09, y: -side * 0.09, width: side * 0.18, height: side * 0.18), transform: nil)
            dash.path = CGPath(roundedRect: CGRect(x: -side * 0.32, y: -side * 0.06, width: side * 0.64, height: side * 0.12), cornerWidth: side * 0.06, cornerHeight: side * 0.06, transform: nil)
            wheel.isHidden = !known; hub.isHidden = !known; dash.isHidden = turning != .unknown
        }
    }

    /// `fresh`: until when this speed describes now.
    func show(_ t: FanTurning, ink: NSColor, moves: Bool, fresh: Date?, now: Double = CACurrentMediaTime()) {
        let changed = t != turning || ink != self.ink || moves != self.moves
        turning = t; self.ink = ink; self.moves = moves
        expect(fresh)
        guard changed else { return }
        paint(); run(now)
    }
    /// One look when the reading becomes too old, and none before: a wheel must not go on for a speed that nobody measures.
    private func expect(_ date: Date?) {
        guard date != expires else { return }
        expiry?.cancel(); expiry = nil; expires = date
        guard let date, turning != .unknown, turning != .absent else { return }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.expired() } }
        expiry = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, date.timeIntervalSinceNow) + 0.05, execute: w)
    }
    func expired() { expiry = nil; turning = .unknown; paint(); run() }

    /// The wheel turns for the tests' eyes too: this is the animation, not what is meant.
    var spins: Bool { wheel.animation(forKey: "spin") != nil }

    private func run(_ now: Double = CACurrentMediaTime()) {
        let want = moves && window != nil && !isHiddenOrHasHiddenAncestor ? turning.turns : 0
        guard spin.turn(want, at: now) || (want > 0 && !spins) else { return }
        still { wheel.setAffineTransform(CGAffineTransform(rotationAngle: -CGFloat(spin.angle * 2 * .pi))) }
        guard want > 0 else { wheel.removeAllAnimations(); return }
        let start = wheel.convertTime(now, from: nil), round = 2 * Double.pi
        let eased = spin.angle(at: spin.since + FanSpin.ease), way = eased - spin.angle
        // A straight change of speed is a parabola, which a curve with these two points draws exactly.
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = -spin.angle * round; a.toValue = -eased * round; a.duration = FanSpin.ease; a.beginTime = start
        a.timingFunction = CAMediaTimingFunction(controlPoints: 1 / 3, Float(spin.from * FanSpin.ease / 3 / way), 2 / 3, Float(1 - spin.to * FanSpin.ease / 3 / way))
        a.fillMode = .both; a.isRemovedOnCompletion = false
        let b = CABasicAnimation(keyPath: "transform.rotation.z")
        b.fromValue = -eased * round; b.toValue = -(eased + 1) * round; b.duration = 1 / spin.to; b.repeatCount = .infinity; b.beginTime = start + FanSpin.ease
        wheel.removeAnimation(forKey: "spin")
        wheel.add(a, forKey: "ease"); wheel.add(b, forKey: "spin")
    }
}

/// As large as the sign it stands for. The words beside it say the speed, so nothing is said here.
struct FanRotor: View {
    let turning: FanTurning, side: CGFloat, ink: Color
    /// When the speed was read.
    var read: Date? = nil
    @Environment(\.feelLevel) private var level
    @Environment(\.textScale) private var textScale
    var body: some View {
        if turning != .absent {
            Wheel(turning: turning, ink: NSColor(ink), moves: level > .still, fresh: read?.addingTimeInterval(ReadingQuality.staleAfter))
                .frame(width: side * textScale, height: side * textScale).accessibilityHidden(true)
        }
    }
    private struct Wheel: NSViewRepresentable {
        let turning: FanTurning, ink: NSColor, moves: Bool, fresh: Date?
        func makeNSView(context: Context) -> FanRotorView { let v = FanRotorView(frame: .zero); updateNSView(v, context: context); return v }
        func updateNSView(_ v: FanRotorView, context: Context) { v.show(turning, ink: ink, moves: moves, fresh: fresh) }
        func sizeThatFits(_ p: ProposedViewSize, nsView: FanRotorView, context: Context) -> CGSize? { CGSize(width: p.width ?? 14, height: p.height ?? 14) }
    }
}

/// Asks for the state of the fans where it is drawn, so that a row can be made from a sample alone.
struct FanNow<Content: View>: View {
    @EnvironmentObject var model: AppModel
    let sample: TelemetrySample
    @ViewBuilder let show: (FanTurning) -> Content
    var body: some View { show(model.fanTurning(sample, now: Date())) }
}

extension AppModel {
    /// The fastest fan as it was last measured, for the tile, the row and the small readings.
    var fanTurning: FanTurning { fanTurning(sample, now: Date()) }
    func fanTurning(_ s: TelemetrySample, now: Date) -> FanTurning {
        .fastest(s.fanRPM, age: now.timeIntervalSince(s.date), ranges: fanRanges, hasFan: chip.fanCount > 0)
    }
    /// One fan with its own measurement.
    func fanTurning(fan i: Int, now: Date = Date()) -> FanTurning {
        guard let f = fans.first(where: { $0.index == i }) else { return i < chip.fanCount ? .unknown : .absent }
        return .of(f.actualRPM, age: fansReadAt.map { now.timeIntervalSince($0) } ?? .infinity, range: Self.range(f))
    }
    private var fanRanges: [ClosedRange<Double>] { fans.sorted { $0.index < $1.index }.map(Self.range) }
    private static func range(_ f: FanInfo) -> ClosedRange<Double> { min(f.minRPM, f.maxRPM)...max(f.minRPM, f.maxRPM) }
}
