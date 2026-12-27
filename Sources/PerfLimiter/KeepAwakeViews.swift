// KeepAwakeViews.swift: the macOS side of "Keep awake", the charging sound and their settings.
import AppKit
import SwiftUI
import IOKit.ps
import IOKit.pwr_mgt
import PerfLimiterCore
import PerfLimiterShared

/// The same request `caffeinate -i` makes. macOS drops it by itself at the time given and when
/// PerfLimiter ends, however it ends.
final class IOKitSleepAssertion: SleepAssertion {
    private var id = IOPMAssertionID(0)
    func take(seconds: Double) -> Bool {
        drop()
        return IOPMAssertionCreateWithDescription(kIOPMAssertPreventUserIdleSystemSleep as CFString, "PerfLimiter: keep awake" as CFString,
                                                  "You asked PerfLimiter to keep this Mac awake for a while." as CFString, nil, nil,
                                                  seconds, kIOPMAssertionTimeoutActionRelease as CFString, &id) == kIOReturnSuccess
    }
    func drop() {
        if id != 0 { IOPMAssertionRelease(id) }
        id = 0
    }
}

enum ChargingSound {
    /// Only on the change to the adapter, never for how things were at launch.
    static func plays(wasOnAC: Bool?, onAC: Bool) -> Bool { wasOnAC == false && onAC }
}

/// Listens for a change of power source while the sound is switched on.
@MainActor final class PowerSourceWatcher {
    private var source: CFRunLoopSource?
    private var wasOnAC: Bool?

    func set(_ on: Bool) {
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes); source = nil }
        guard on else { return }
        wasOnAC = BatteryReader.read().onAC
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let watcher = Unmanaged<PowerSourceWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.changed() }
        }, context)?.takeRetainedValue()
        if let s = source { CFRunLoopAddSource(CFRunLoopGetMain(), s, .commonModes) }
    }
    private func changed() {
        let onAC = BatteryReader.read().onAC
        if ChargingSound.plays(wasOnAC: wasOnAC, onAC: onAC) { NSSound(named: "Glass")?.play() }
        wasOnAC = onAC
    }
}

struct KeepAwakeSection: View {
    var endsAt: Date?
    var lastEnd: String?
    var start: (Int) -> Void
    var cancel: () -> Void
    var body: some View {
        Section {
            if let endsAt {
                LabeledContent("Awake until \(endsAt.formatted(date: .omitted, time: .shortened))") { Button("End now", action: cancel) }
            } else {
                LabeledContent("Keep the Mac awake") {
                    HStack {
                        Button("30 minutes") { start(30) }
                        Button("1 hour") { start(60) }
                        Button("4 hours") { start(240) }
                    }
                    .controlSize(.small)
                }
                if let lastEnd { Text(lastEnd).scaledFont(.caption).foregroundStyle(Ink.muted) }
            }
            Text("Stops the Mac from sleeping because it is idle; the screen may still sleep, and closing the lid still sleeps. It ends at the time shown, with Restore everything, when you quit, or if macOS says the Mac is too hot.")
                .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        } header: { Text("Keep awake").spot(.keepAwake) }
    }
}
