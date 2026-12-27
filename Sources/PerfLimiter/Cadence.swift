// Cadence.swift — how often PerfLimiter looks, depending on who is looking.
//
// Every second only while somebody is looking or something is being worked out; a few seconds
// apart while the menu bar shows a reading or a limit is held; rarely when nothing is. Away from
// the screen it does not ask the helper for readings: the helper runs Apple's powermetrics for as
// long as it is asked, and that was the largest part of the idle cost. Safety does not depend on
// any of this: the heartbeat has its own timer and the helper checks limits and temperature by itself.
import Foundation

struct Activity: Equatable {
    /// The menu-bar panel or the Settings window is on screen: their readings include CPU power.
    var readingsShown = false
    /// The Apps window is on screen.
    var appsWindowShown = false
    /// The menu-bar item itself shows a CPU or GPU reading.
    var menuBarReading = false
    /// An app budget, a memory alert or a request on its way.
    var appsBusy = false
    /// Optimize is on, or a change is being applied.
    var managing = false
    /// The device check or the GPU calibration is running.
    var measuring = false
    /// A run of "Did it help?" is being timed: its energy needs readings close together.
    var comparing = false
    /// Something is held (limits, fans, GPU memory, Sustained performance, a brightness ceiling).
    var holding = false
    /// On battery, with "Read less often on battery" switched on.
    var savingOnBattery = false
}

enum Cadence {
    static let live: TimeInterval = 1
    /// The menu bar shows a reading, or something is held and its state is followed.
    static let menu: TimeInterval = 5
    /// Nothing to show and nothing held.
    static let idle: TimeInterval = 30

    static func interval(_ a: Activity) -> TimeInterval {
        let slower: Double = a.savingOnBattery ? 2 : 1
        if a.readingsShown || a.appsWindowShown || a.appsBusy || a.managing || a.measuring || a.comparing { return live * slower }
        return (a.menuBarReading || a.holding ? menu : idle) * slower
    }
    /// The new pace, or nil to leave the timer as it is. The first reading comes a second after the start, whatever is shown:
    /// a pace set before it would put it off by half a minute.
    static func change(from now: TimeInterval, to a: Activity, hasRead: Bool) -> TimeInterval? {
        let next = interval(a)
        return hasRead && abs(now - next) > 0.01 ? next : nil
    }
    static func asksHelper(_ a: Activity) -> Bool { a.readingsShown || a.measuring }
    /// How many one-second graph points a reading taken after `elapsed` seconds stands for.
    /// Usage and power are averages since the reading before, so repeating one is true to it.
    /// The graphs hold 90 points; one reading fills at most 60 of them.
    static func points(_ elapsed: TimeInterval) -> Int { max(1, min(60, Int(elapsed.rounded()))) }
}

/// "Every n seconds" that stays right when the timer changes its interval.
struct Schedule {
    private var last: [String: TimeInterval] = [:]
    mutating func due(_ name: String, every seconds: TimeInterval, now: TimeInterval) -> Bool {
        if let l = last[name], now - l < seconds - 0.25 { return false }      // timers arrive a little early or late
        last[name] = now
        return true
    }
}
