// The wheel beside a fan speed, with speeds made up here. Nothing is read from a fan and nothing is set.
import Testing
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private let range = 1200.0...5777.0

@Suite struct FanTurningTests {
    private func of(_ rpm: Double?, age: TimeInterval = 1) -> FanTurning { .of(rpm, age: age, range: range) }

    @Test func standingStillIsNotTheSameAsNotKnown() {
        #expect(of(0) == .stopped && of(0).turns == 0 && of(0).words == "off")
        #expect(of(nil) == .unknown && of(nil).turns == 0 && of(nil).words == "—" && of(nil).spoken == "no reading")
        #expect(FanTurning.fastest([], age: 0, ranges: [], hasFan: true) == .unknown && FanTurning.fastest([], age: 0, ranges: [], hasFan: false) == .absent)
        #expect(of(3000, age: 11) == .unknown && of(0, age: 11) == .unknown && of(.nan) == .unknown && of(-4) == .unknown)
    }
    @Test func aFasterFanNeverTurnsSlower() {
        let all = stride(from: 1.0, through: 8000, by: 37).map { of($0).turns }
        #expect(zip(all, all.dropFirst()).allSatisfy { $0 <= $1 } && all.first == FanTurning.slowest && all.last == FanTurning.quickest)
        #expect(of(1200).turns < of(3200).turns && of(3200).turns < of(5500).turns)
        #expect(FanTurning.of(2500, age: 0, range: nil).turns > FanTurning.slowest, "a fan that reports no range")
    }
    /// Two fans that differ: the fastest speaks for both, in its own range. Each alone has its own.
    @Test func twoFansThatDiffer() {
        let ranges = [1200.0...5777.0, 1300.0...6241.0]
        guard case .turning(let rpm, let share) = FanTurning.fastest([1300, 4000], age: 0, ranges: ranges, hasFan: true) else { Issue.record("it turns"); return }
        #expect(rpm == 4000 && abs(share - (4000 - 1300) / (6241.0 - 1300)) < 1e-9)
        #expect(FanTurning.fastest([.nan, 1500], age: 0, ranges: ranges, hasFan: true).words == String.localizedStringWithFormat("%.0f rpm", 1500.0))
        #expect(FanTurning.fastest([0, 0], age: 0, ranges: ranges, hasFan: true) == .stopped)
        #expect(FanTurning.fastest([2000], age: 0, ranges: ranges, hasFan: true).turns > 0, "one of two gave no speed")
    }
    @Test func theAngleGoesOnAndTheSpeedChangesSmoothly() {
        var s = FanSpin(), t = 10.0
        #expect(s.angle(at: t) == 0)
        for rpm in [1200.0, 3200, 5500] {
            let before = (s.angle(at: t).truncatingRemainder(dividingBy: 1), s.speed(at: t)), goal = of(rpm).turns
            let new = s.turn(goal, at: t); #expect(new)
            #expect(abs(s.angle(at: t) - before.0) < 1e-9 && abs(s.speed(at: t) - before.1) < 1e-9, "no jump at \(rpm)")
            #expect(abs(s.speed(at: t + 0.125) - (before.1 + goal) / 2) < 1e-9 && s.speed(at: t + 0.25) == goal)
            let steps = stride(from: 0.0, through: 1, by: 0.01).map { s.angle(at: t + $0) }
            #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 < $1 }, "it never turns back")
            let same = s, again = s.turn(goal, at: t + 0.7)
            #expect(!again && s == same, "the same speed again starts nothing")
            t += 1.37
        }
        let where_ = s.angle(at: t).truncatingRemainder(dividingBy: 1)
        s.turn(0, at: t)
        #expect(s.speed(at: t) == 0 && abs(s.angle(at: t + 9) - where_) < 1e-9, "at zero it stands at once, where it was")
    }
}

@MainActor @Suite struct FanRotorTests {
    private func stage(_ v: NSView) -> NSWindow {
        _ = NSApplication.shared
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; v.frame = NSRect(x: 0, y: 0, width: 28, height: 28); w.contentView?.addSubview(v); v.layoutSubtreeIfNeeded()
        return w
    }
    private func turning(_ rpm: Double?, age: TimeInterval = 0) -> FanTurning { .of(rpm, age: age, range: range) }

    @Test func itRestsGoesFasterAndStops() {
        let v = FanRotorView(frame: .zero), w = stage(v); _ = w
        var seen: [Double] = []
        for rpm in [0.0, 1200, 3200, 5500, 0] {
            v.show(turning(rpm), ink: .labelColor, moves: true, fresh: nil)
            #expect(v.spins == (rpm > 0)); seen.append(v.spin.to)
        }
        #expect(seen[0] == 0 && seen[1] < seen[2] && seen[2] < seen[3] && seen[4] == 0, "\(seen)")
    }
    @Test func itStaysStillWhenNothingMayMove() {
        let v = FanRotorView(frame: .zero), w = stage(v)
        v.show(turning(3000), ink: .labelColor, moves: false, fresh: nil); #expect(!v.spins, "Reduce Motion, Low Power Mode or a window out of sight")
        v.show(turning(3000), ink: .labelColor, moves: true, fresh: nil); #expect(v.spins)
        v.isHidden = true; #expect(!v.spins); v.isHidden = false; #expect(v.spins)
        v.show(turning(nil), ink: .labelColor, moves: true, fresh: nil); #expect(!v.spins && v.turning == .unknown)
        v.show(turning(3000), ink: .labelColor, moves: true, fresh: nil); v.removeFromSuperview(); #expect(!v.spins)
        _ = w
    }
    @Test func aSpeedThatIsTooOldStopsIt() async {
        let v = FanRotorView(frame: .zero), w = stage(v); _ = w
        v.show(turning(3000), ink: .labelColor, moves: true, fresh: Date().addingTimeInterval(0.3))
        #expect(v.spins)
        await comes(v, "it becomes a dash") { v.turning == .unknown && !v.spins }
        v.show(turning(3000), ink: .labelColor, moves: true, fresh: Date().addingTimeInterval(30)); #expect(v.spins)
    }
    /// The wheel, the still wheel and the dash do not look alike, and a fan that is not there has none of them.
    @Test func whatItLooksLike() throws {
        func dots(_ t: FanTurning) -> Data {
            let host = NSHostingView(rootView: FanRotor(turning: t, side: 24, ink: .black).padding(4)); host.frame = NSRect(x: 0, y: 0, width: 32, height: 32)
            let w = stage(host); _ = w; pass(0.1, for: host)
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep); return rep.tiffRepresentation!
        }
        let still = dots(.stopped), dash = dots(.unknown), none = dots(.absent)
        #expect(still != dash && dash != none && still != none)
        // In balance: the wheel after a fifth of a turn covers the same ground.
        let p = FanRotorView.impeller(20), box = p.boundingBoxOfPath
        #expect(abs(box.midX) < 1.2 && abs(box.midY) < 1.2 && box.width <= 20 && box.height <= 20)
    }
}
