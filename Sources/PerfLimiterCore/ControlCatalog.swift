// ControlCatalog.swift: every control PerfLimiter has or shows, with what it reaches, how it is
// switched on, how it is taken back and what it costs. "How it works" lists and searches this.
import Foundation

public struct CatalogEntry: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// REAL, APPROX, EXPERIMENTAL, READ-ONLY or N/A.
    public var badge: String
    public var how: String
    public var scope: String
    public var activation: String
    public var reset: String
    public var tradeoff: String
    /// The journal's field names, for the value now and the value before.
    public var fields: [String]
    /// The page of System Settings ("battery", "displays") where macOS's own switch is.
    public var settings: String?
}

public enum ControlCatalog {
    public static let badges = ["REAL", "APPROX", "EXPERIMENTAL", "READ-ONLY", "N/A"]

    public static let entries: [CatalogEntry] = [
        CatalogEntry(id: "gpu", name: "GPU", badge: "EXPERIMENTAL",
                     how: "A firmware power target on the GPU (AGX “SetMaxGPUAbsolutePower”). The GPU changes its clock to stay at the target. Apple does not document this control, so a macOS update can change or remove it. Measured on a MacBook Pro with M4 Max: 20 W cap → 20.0 W, 5 W → 5.0 W.",
                     scope: "The whole Mac’s GPU", activation: "The GPU slider with Limit performance on, a profile or Optimize",
                     reset: "100 %, Limit performance off, Restore everything or Quit", tradeoff: "Graphics and GPU work take longer", fields: ["gpu.cap"], settings: nil),
        CatalogEntry(id: "lowPower", name: "CPU – Low Power Mode", badge: "REAL",
                     how: "macOS's own Low Power Mode (pmset powermode 1) lowers CPU and GPU clocks system-wide. It is a single step, so it's used for lower levels.",
                     scope: "The whole Mac", activation: "A CPU level at or below the threshold in Settings → Limits",
                     reset: "Raise the level or turn limits off; your own energy mode comes back", tradeoff: "Everything runs slower, not only the busy app", fields: ["power.mode"], settings: "battery"),
        CatalogEntry(id: "background", name: "CPU – background priority", badge: "APPROX",
                     how: "Used at low levels for busy apps. " + CPULevelPreview.backgroundExplanation,
                     scope: "Busy apps", activation: "Low CPU levels",
                     reset: "Raise the level or turn limits off", tradeoff: "Those apps wait longer for the CPU", fields: [], settings: nil),
        CatalogEntry(id: "budget", name: "CPU – budget", badge: "APPROX",
                     how: "Apple Silicon has no settable CPU clock or power cap. The level is enforced as a CPU-time budget by pausing and resuming heavy apps in 100 ms slices. Total CPU usage follows the slider; the effect on apps is stutter rather than a slower clock. Commands running in a terminal window are not paused, so with them it can be higher.",
                     scope: "Heavy apps, or the one app you choose", activation: "The CPU slider, or a budget on the Apps page",
                     reset: "Release now, 100 % or Quit", tradeoff: "Apps stutter while paused; an export takes longer", fields: [], settings: nil),
        CatalogEntry(id: "fans", name: "Fan speed", badge: "REAL",
                     how: "Auto (macOS) or Custom: one fixed speed for all fans, or one per fan, inside the range this Mac reports, read back from the fan controller. It works with or without the CPU and GPU limits. Auto until you choose Custom. macOS takes the fans back on Quit, sleep, a hot chip, or when the temperature cannot be read. Tested on a MacBook Pro with M4 Max.",
                     scope: "Every fan, or one each", activation: "Fans → Custom",
                     reset: "Fans → Auto; also on Quit, sleep or a hot chip", tradeoff: "Quieter fans mean a hotter Mac; faster fans are louder", fields: ["fan.speed"], settings: nil),
        CatalogEntry(id: "sustained", name: "Sustained performance", badge: "REAL",
                     how: "Called Overclock in earlier versions. Asks macOS for High Power Mode where this Mac has it, switches Low Power Mode and PerfLimiter's limits off, and can hold the fans at full speed if you choose that. It helps a Mac keep its speed under long, heavy load. It does not raise the chip's top clocks: Apple's signed firmware sets those and no app can change them. macOS can still slow the chip down to protect it.",
                     scope: "The whole Mac", activation: "The Sustained performance switch",
                     reset: "Switch it off", tradeoff: "More heat, noise and power use", fields: [], settings: nil),
        CatalogEntry(id: "gpuMemory", name: "GPU memory", badge: "REAL",
                     how: "If you choose it, the GPU may use more of the shared memory than macOS allows by default, which helps very large AI models. It is a limit, not a speed: Apple fixes how fast the memory runs. It uses an undocumented kernel setting. It is its own control: a size you choose stays with the limits and Sustained performance off, until you choose macOS default, press Restore everything or quit. Sustained performance can raise it as an extra, and gives back your earlier choice when it ends.",
                     scope: "Memory the GPU may use", activation: "Choosing a size under AI models",
                     reset: "macOS default, or Quit", tradeoff: "macOS and other apps have less memory", fields: ["gpu.memory"], settings: nil),
        CatalogEntry(id: "extraBrightness", name: "Extra brightness", badge: "REAL",
                     how: "On XDR screens, ordinary windows can use part of the brightness macOS keeps for HDR video. macOS still controls the panel and can take it back. It ends by itself when the Mac is too hot, sleeps, changes displays or has 20 % battery or less.",
                     scope: "XDR screens", activation: "The Extra brightness switch",
                     reset: "Switch it off; it also ends by itself", tradeoff: "Uses more power and warms the screen", fields: [], settings: nil),
        CatalogEntry(id: "brightness", name: "Display brightness ceiling", badge: "EXPERIMENTAL",
                     how: "Built-in display only. It only lowers brightness; change brightness yourself and PerfLimiter lets go.",
                     scope: "The built-in display", activation: "Settings → General → Dim the built-in display while limits are on, or Optimize with brightness approved",
                     reset: "Change the brightness yourself, switch the dimming off, or turn limits or Optimize off", tradeoff: "A dimmer screen", fields: ["display.brightness"], settings: "displays"),
        CatalogEntry(id: "battery", name: "Battery", badge: "READ-ONLY",
                     how: "Health facts are read and the charge reminder is a notification. PerfLimiter asks for a charge limit only when you press Set Limit, through batt or your own shortcut, never through its helper.",
                     scope: "The battery", activation: "Settings → Battery → Maximum charge → Set Limit; the rest is read",
                     reset: "Set the limit to 100 %; macOS keeps it after PerfLimiter quits", tradeoff: "A reminder can be missed while the Mac sleeps", fields: [], settings: "battery"),
        CatalogEntry(id: "ane", name: "Neural Engine", badge: "N/A",
                     how: "macOS exposes no control for the Neural Engine. PerfLimiter shows its power and an activity estimate only.",
                     scope: "The Neural Engine", activation: "No control exists",
                     reset: "Nothing to take back", tradeoff: "Only its power and an estimate of its activity are shown", fields: [], settings: nil),
    ]

    public static func search(_ text: String) -> [CatalogEntry] {
        let wanted = text.trimmingCharacters(in: .whitespaces)
        if wanted.isEmpty { return entries }
        return entries.filter { e in [e.name, e.badge, e.how, e.scope, e.activation, e.reset, e.tradeoff].contains { $0.localizedCaseInsensitiveContains(wanted) } }
    }

    public static func words(_ v: ControlValue?, field: String) -> String {
        guard let v else { return "not reported" }
        return Recovery.value(v, field: field)
    }

    /// One line for each thing PerfLimiter holds of this control; nil when it has no journal field.
    /// `known` is false while an installed helper has not said what it holds, or cannot read its own record.
    public static func values(_ e: CatalogEntry, fields: [FieldStatus], known: Bool = true) -> [String]? {
        guard !e.fields.isEmpty else { return nil }
        let held = fields.filter { e.fields.contains($0.key.field) && ($0.state == .applied || $0.state == .restorePending) }
        // The app holds the display itself, so that is known without the helper.
        if held.isEmpty, !known, e.fields != ["display.brightness"] { return ["Not known: the helper has not answered, or its record cannot be read."] }
        if held.isEmpty { return ["As macOS or you set it: PerfLimiter has not changed it."] }
        return held.map { f in
            let scope = f.key.scope == "system" ? "" : " (\(f.key.scope))"
            return "Now\(scope): \(words(f.applied ?? f.requested, field: f.key.field)) · before PerfLimiter: \(words(f.original, field: f.key.field))"
                + (f.state == .restorePending ? " · restore pending" : "")
        }
    }
}
