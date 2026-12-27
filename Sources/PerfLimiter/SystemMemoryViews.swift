// SystemMemoryViews.swift: the whole-Mac memory warning on the Monitor page.
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared

extension AppModel {
    static func stored<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    func setSystemMemory(_ change: (inout SystemMemoryRule) -> Void) {
        var r = systemMemoryRule
        change(&r)
        r = r.fitted(installed: ProcessInfo.processInfo.physicalMemory)
        guard r != systemMemoryRule else { return }
        let turnedOn = r.enabled && !systemMemoryRule.enabled
        systemMemoryRule = r
        UserDefaults.standard.set(try? JSONEncoder().encode(r), forKey: "systemMemory.rule")
        if !r.enabled { systemMemoryText = nil }
        if !r.keepSpikes { eraseMemorySpikes() }
        if turnedOn { ReminderNotifier.shared.request { [weak self] s in self?.notificationStatus = s } }
    }

    func eraseMemorySpikes() {
        memorySpikes = SpikeLog()
        UserDefaults.standard.removeObject(forKey: "systemMemory.spikes")
    }

    /// With each reading of the whole Mac.
    func watchSystemMemory(_ s: TelemetrySample) {
        guard s.memTotalGB > 0, !apps.example else { return }
        let installed = ProcessInfo.processInfo.physicalMemory
        // Saved by an earlier version, it may be more than this Mac has.
        let fitted = systemMemoryRule.fitted(installed: installed)
        if fitted != systemMemoryRule { systemMemoryRule = fitted }
        let used = UInt64(min(max(s.memUsedGB / s.memTotalGB, 0), 1) * Double(installed))
        guard memoryWatch.add(usedBytes: used, rule: systemMemoryRule, installed: installed, now: ProcessInfo.processInfo.systemUptime, date: Date()) else {
            if !memoryWatch.isWarning, systemMemoryText != nil { systemMemoryText = nil }
            return
        }
        let text = "Memory in use is \(AppText.megabytes(used)) of \(AppText.megabytes(installed)). macOS manages memory; PerfLimiter has closed nothing."
        systemMemoryText = text
        // The history holds no app names, so only the sentence goes there.
        logEvent(.reminder, text)
        if !HelperClient.readOnly { ReminderNotifier.shared.post(note: text, title: "Memory is nearly full", id: "system-memory") }
        if systemMemoryRule.keepSpikes { recordSpike(used: used) }
    }

    private func recordSpike(used: UInt64) {
        let at = Date()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let top = SpikeApp.top(ProcessTable().read(uid: getuid()).map { ($0.name, $0.path, $0.footprint) })
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.systemMemoryRule.keepSpikes else { return }      // switched off meanwhile
                    self.memorySpikes.add(MemorySpike(time: at, usedBytes: used, apps: top))
                    UserDefaults.standard.set(try? JSONEncoder().encode(self.memorySpikes), forKey: "systemMemory.spikes")
                }
            }
        }
    }
}

struct SystemMemorySection: View {
    @EnvironmentObject var model: AppModel

    /// The app runs for days: a clock time alone would pass for today's.
    static func when(_ d: Date, now: Date = Date()) -> String {
        if Calendar.current.isDate(d, inSameDayAs: now) { return "at " + d.formatted(date: .omitted, time: .shortened) }
        return "on " + d.formatted(date: .abbreviated, time: .shortened)
    }

    private func binding<T>(_ key: WritableKeyPath<SystemMemoryRule, T>) -> Binding<T> {
        Binding(get: { model.systemMemoryRule[keyPath: key] }, set: { v in model.setSystemMemory { $0[keyPath: key] = v } })
    }

    var body: some View {
        let r = model.systemMemoryRule
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Text("Memory warning").scaledFont(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.muted).accessibilityAddTraits(.isHeader)
                if let at = model.memoryWatch.peakAt {
                    Text("Highest since PerfLimiter started: \(AppText.megabytes(model.memoryWatch.peakBytes)), \(Self.when(at)). Peaks for other periods are on the History page.")
                        .scaledFont(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Warn when the Mac’s memory in use stays high", isOn: binding(\.enabled))
                if r.enabled {
                    Picker("Above", selection: binding(\.inPercent)) { Text("Percent").tag(true); Text("GB").tag(false) }.pickerStyle(.segmented)
                    if r.inPercent {
                        Stepper("\(Int(r.percent)) %", value: binding(\.percent), in: 50...98, step: 1)
                    } else {
                        Stepper("\(Int(r.gigabytes)) GB", value: binding(\.gigabytes), in: 2...SystemMemoryRule.mostGigabytes(installed: ProcessInfo.processInfo.physicalMemory), step: 1)
                    }
                    if let t = model.systemMemoryText { WarningLine("memorychip", t) }
                    Toggle("Keep the largest apps at each warning", isOn: binding(\.keepSpikes))
                    Text("Up to \(SpikeLog.most) entries with app names and sizes, on this Mac only. Switching this off erases them. An app being large then does not show that it caused the rise.")
                        .scaledFont(.caption2).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }
                if !model.memorySpikes.spikes.isEmpty {
                    ForEach(Array(model.memorySpikes.spikes.suffix(5).reversed().enumerated()), id: \.offset) { _, s in
                        Text("\(s.time.formatted(date: .abbreviated, time: .shortened)), \(AppText.megabytes(s.usedBytes)) in use: "
                             + s.apps.map { "\($0.name) \(AppText.megabytes($0.bytes))" }.joined(separator: ", "))
                            .scaledFont(.caption).fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Erase the list") { model.eraseMemorySpikes() }.controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
