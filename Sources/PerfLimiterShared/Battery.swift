// Battery.swift — read-only battery facts. No subprocess, no serial numbers, nothing written.
// Sources: IOPowerSources (documented) for charge, source, condition, time estimate and adapter;
// the AppleSmartBattery registry entry for cycle count and capacity (labelled as such).
import Foundation
import IOKit
import IOKit.ps

public struct BatteryReading: Sendable {
    public var facts: BatteryFacts
    public var onAC = false
    public var isCharging = false
    public var fullyCharged = false
    /// Positive = charging, negative = discharging (W). nil when not reported.
    public var batteryWatts: Double?
    /// Energy left: the charge the controller reports times the voltage now. An estimate; nil when not reported.
    public var remainingWh: Double?
    /// Voltage of the battery (V). nil when not reported.
    public var batteryVolts: Double?
    public var adapterWatts: Int?
    /// Minutes; nil = unknown or still calculating.
    public var minutesRemaining: Int?
    public var cycleReferenceFromBattery: Int?
    public var takenAt = Date()
    public var capacitySource = ""
    /// Any UPS macOS lists, apart from the Mac's own battery.
    public var ups: [UPSReading] = []
    /// True only in developer test mode, when the level or power source was overridden.
    public var simulated = false

    /// What is shown before the first reading has arrived.
    public static var notYet: BatteryReading {
        var r = BatteryReading(facts: BatteryFacts(hasBattery: false, modelIdentifier: ""))
        r.takenAt = .distantPast
        return r
    }
    public var hasArrived: Bool { takenAt != .distantPast }
    /// What the battery does now, as macOS reports it; nil before a reading and without a battery.
    public var chargingWords: String? {
        guard hasArrived, facts.hasBattery else { return nil }
        if isCharging { return "Charging" }
        return onAC ? (fullyCharged ? "Full, on the power adapter" : "Not charging, on the power adapter") : "On battery"
    }
    /// The app reads at least every 15 s; a reading this old means reading has stopped working
    /// (or the Mac has just woken), and nothing is decided from it.
    public static let staleAfter: TimeInterval = 120
    public func age(now: Date) -> TimeInterval { max(0, now.timeIntervalSince(takenAt)) }
    public func isStale(now: Date) -> Bool { !simulated && age(now: now) > Self.staleAfter }
}

/// An external battery (UPS). Shown by itself: it is not the Mac's battery and nothing is decided from it.
public struct UPSReading: Sendable, Equatable {
    public var name: String
    public var chargePercent: Double?
    /// True while the UPS is feeding from its own battery.
    public var onItsBattery: Bool
    public var isCharging: Bool
    public var minutesRemaining: Int?
}

public enum BatteryReader {
    /// macOS's own verdict and capacity figure, as System Information reports them. This starts
    /// one short Apple tool, so call it rarely (at launch, then every few hours) — never per sample.
    /// Returns nil when the tool or its fields are missing; the caller then shows "check System Settings".
    public static func officialHealth() -> (condition: BatteryCondition, maxCapacityPercent: Double?)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPPowerDataType", "-json"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPPowerDataType"] as? [[String: Any]],
              let h = items.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first,
              let word = h["sppower_battery_health"] as? String else { return nil }
        // "Good" is shown by macOS as Normal; anything else it reports is a service condition.
        let cond: BatteryCondition = word == "Good" ? .normal : .serviceRecommended
        let cap = (h["sppower_battery_health_maximum_capacity"] as? String).flatMap { Double($0.replacingOccurrences(of: "%", with: "")) }
        return (cond, cap)
    }

    public static func modelIdentifier() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    public static func read() -> BatteryReading {
        var r = BatteryReading(facts: BatteryFacts(hasBattery: false, modelIdentifier: modelIdentifier()))
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            apply(sources: list.compactMap { IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any] }, to: &r)
        }
        if let a = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] { r.adapterWatts = a[kIOPSPowerAdapterWattsKey] as? Int }
        guard r.facts.hasBattery else { return r }

        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != 0 else { return r }
        defer { IOObjectRelease(s) }
        func prop(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, nil, 0)?.takeRetainedValue() }
        r.facts.cycleCount = (prop("CycleCount") as? NSNumber)?.intValue
        r.cycleReferenceFromBattery = (prop("DesignCycleCount9C") as? NSNumber)?.intValue
        let data = prop("BatteryData") as? [String: Any]
        let design = ((data?["DesignCapacity"] ?? prop("DesignCapacity")) as? NSNumber)?.doubleValue
        let nominal = ((prop("NominalChargeCapacity") ?? data?["NominalChargeCapacity"]) as? NSNumber)?.doubleValue
        let rawMax = ((data?["AppleRawMaxCapacity"] ?? prop("AppleRawMaxCapacity")) as? NSNumber)?.doubleValue
        if let design, design > 0, let top = nominal ?? rawMax {
            r.facts.maxCapacityPercent = min(100, (top / design * 100).rounded())
            r.capacitySource = nominal != nil ? "battery controller: nominal ÷ design capacity" : "battery controller: raw ÷ design capacity (estimate)"
        }
        if let mV = (prop("Voltage") as? NSNumber)?.doubleValue, let mA = (prop("Amperage") as? NSNumber)?.int64Value {
            // Amperage is a signed 64-bit value: negative while discharging.
            r.batteryWatts = mV / 1000 * Double(mA) / 1000
        }
        let left = (data?["AppleRawCurrentCapacity"] ?? data?["RemainingCapacity"] ?? prop("AppleRawCurrentCapacity")) as? NSNumber
        r.remainingWh = energy(mAh: left?.doubleValue, mV: (prop("Voltage") as? NSNumber)?.doubleValue)
        r.batteryVolts = (prop("Voltage") as? NSNumber).map { $0.doubleValue / 1000 }.flatMap { $0 > 0 ? $0 : nil }
        return r
    }

    /// nil for readings no Mac battery can give.
    static func energy(mAh: Double?, mV: Double?) -> Double? {
        guard let mAh, let mV, mAh > 0, mAh < 20_000, mV > 5000, mV < 20_000 else { return nil }
        return mAh * mV / 1_000_000
    }

    /// The power-source descriptions macOS lists, sorted into the Mac's battery and any UPS.
    /// No serial number or other identifier is taken from them.
    public static func apply(sources: [[String: Any]], to r: inout BatteryReading) {
        for d in sources {
            let type = d[kIOPSTypeKey] as? String
            let current = (d[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue
            let most = (d[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue
            let percent = current.flatMap { c in most.flatMap { $0 > 0 ? c / $0 * 100 : nil } }
            let state = d[kIOPSPowerSourceStateKey] as? String
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let toEmpty = (d[kIOPSTimeToEmptyKey] as? NSNumber)?.intValue
            if type == kIOPSUPSType {
                let onIt = state == kIOPSBatteryPowerValue
                r.ups.append(UPSReading(name: d[kIOPSNameKey] as? String ?? "UPS", chargePercent: percent, onItsBattery: onIt,
                                        isCharging: charging, minutesRemaining: onIt ? toEmpty.flatMap { $0 > 0 ? $0 : nil } : nil))
                continue
            }
            guard type == kIOPSInternalBatteryType else { continue }
            r.facts.hasBattery = true
            if let percent { r.facts.chargePercent = percent }
            r.onAC = state == kIOPSACPowerValue
            r.isCharging = charging
            r.fullyCharged = d[kIOPSIsChargedKey] as? Bool ?? false
            switch d[kIOPSBatteryHealthKey] as? String {
            case "Good": r.facts.condition = .normal
            case "Fair", "Poor", "Check Battery": r.facts.condition = .serviceRecommended
            default: r.facts.condition = .unknown
            }
            if let c = d[kIOPSBatteryHealthConditionKey] as? String, !c.isEmpty { r.facts.condition = .serviceRecommended }
            if r.onAC { if let m = (d[kIOPSTimeToFullChargeKey] as? NSNumber)?.intValue, m > 0, charging { r.minutesRemaining = m } }
            else if let m = toEmpty, m > 0 { r.minutesRemaining = m }
        }
    }
}
