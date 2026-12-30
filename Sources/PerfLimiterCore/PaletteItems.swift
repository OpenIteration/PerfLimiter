// PaletteItems.swift: what the palette can find besides the pages, which the app adds itself.
// Every entry names a place that exists; the tests hold the list against the pages.
import Foundation

public enum PaletteItems {
    /// The pages that are switched off as a whole while the check of this Mac runs (SettingsView).
    static let waitForCheck: Set<String> = ["general", "limits", "profiles", "goals", "ai", "optimize"]

    /// Each control of ControlCatalog, by its id there, and where it is.
    public static let controls: [(catalog: String, item: PaletteItem)] = [
        ("budget", control("cpu", "CPU limit", "cpu", "limits", .cpuLevel, ["processor", "cpu slider", "cpu level", "slow down", "throttle", "cpu budget", "quiet", "cooler"], [.helper, .idle])),
        ("gpu", control("gpu", "GPU limit", "square.stack.3d.up.fill", "limits", .gpuLevel, ["graphics", "gpu slider", "gpu level", "power cap", "watts", "throttle"], [.gpuCap, .helper, .idle, .allowed(.gpuPower)])),
        ("fans", control("fans", "Fan speed", "fanblades.fill", "limits", .fans, ["fans", "rpm", "noise", "cooling", "custom fans", "left fan", "right fan", "quiet", "fan auto", "custom", "set each fan separately", "swap left and right"], [.fan, .helper, .idle, .allowed(.fans)])),
        ("sustained", control("sustained", "Sustained performance", "flame.fill", "limits", .sustained, ["overclock", "high power mode", "faster", "full speed", "boost"], [.helper, .sustained, .idle])),
        ("gpuMemory", control("gpuMemory", "GPU memory", "memorychip.fill", "ai", .gpuMemory, ["vram", "wired limit", "memory for models", "iogpu", "memory the gpu may use", "set my size again whenever perflimiter opens", "comfortable", "macos default"], [.helper, .gpuMemory, .idle, .allowed(.gpuMemory)])),
        ("extraBrightness", control("extraBrightness", "Extra brightness", "sun.max.fill", "limits", .extraBrightness, ["xdr", "hdr", "brighter", "sunlight", "nits"], [.xdr, .idle])),
        ("brightness", control("brightness", "Display brightness ceiling", "sun.min.fill", "general", .brightnessCeiling, ["dim the built-in display while limits are on", "dim", "dimmer", "screen brightness", "darker", "dim the built-in display while perflimiter is on", "ceiling on battery"], [])),
        ("lowPower", control("lowPower", "Low Power Mode at a CPU level", "leaf.fill", "limits", .cpuRules, ["energy mode", "lpm", "threshold", "low power mode", "low power mode at cpu"], [.helper, .idle])),
        ("background", control("background", "Background priority", "arrow.down.right.circle", "limits", .background, ["efficiency cores", "e cores", "slow cores", "background priority (efficiency cores) at cpu"], [.helper, .idle, .pausing])),
        ("battery", control("battery", "Battery health", "battery.75percent", "battery", nil, ["cycles", "capacity", "condition", "charge limit", "time remaining"], [.battery])),
        ("ane", control("ane", "Neural Engine", "brain", "monitor", .neuralEngine, ["ane", "npu", "machine learning"], [.never("Shown only: macOS offers no limit for the Neural Engine.")])),
    ]

    public static let settings: [PaletteItem] = [
        control("limitSwitch", "Limit performance", "switch.2", "limits", .limitSwitch, ["limits on", "switch on", "enable limits", "turn on", "limits off", "stop limits", "disable limits", "limits now"], [.helper, .idle]),
        setting("link", "Link CPU and GPU", "link", "limits", .link, ["all compute", "one slider", "together"], [.helper, .idle]),
        setting("gpuReference", "GPU 100 % and Calibrate", "gauge.with.dots.needle.bottom.50percent", "limits", .gpuReference, ["measure", "calibration", "reference watts", "gpu 100 % equals", "gpu 0 % floor"], [.helper, .idle]),
        setting("pausing", "Pause and resume heavy apps", "playpause", "limits", .pausing, ["pause and resume heavy apps to hold the cpu budget", "duty cycle"], [.helper, .idle]),
        setting("neverPause", "Apps that are never paused", "hand.raised", "limits", .neverPause, ["exclude", "exclusions", "whitelist", "allow list", "never slow", "excluded apps", "never pause"], [.helper, .idle]),
        setting("login", "Open at login", "power", "general", .login, ["login item", "start", "launch", "autostart", "open perflimiter at login", "open login items"]),
        setting("menuBar", "What the menu bar shows", "menubar.rectangle", "general", .menuBar, ["icon only", "cpu %", "two lines", "stacked"]),
        setting("menuBarOrder", "CPU or GPU first", "arrow.left.arrow.right", "general", .menuBarOrder, ["which comes first", "order in the menu bar"]),
        setting("menuBarExtras", "Also in the menu bar", "menubar.arrow.up.rectangle", "general", .menuBarExtras, ["more in the menu bar"]),
        setting("adapterSound", "Sound when the power adapter is connected", "speaker.wave.2", "general", .adapterSound, ["play a sound when the power adapter is connected", "charging sound", "chime"]),
        setting("slowReadings", "Read less often on battery", "gauge.with.dots.needle.0percent", "general", .slowReadings, ["slower readings", "refresh interval", "update less"]),
        setting("supportButton", "“Buy me a beer” in the panel", "mug", "general", .supportButton, ["show buy me a beer in the menu-bar window", "hide the beer button"]),
        setting("panelReadings", "Readings in the panel", "pin", "general", .panelReadings, ["pin", "unpin", "reorder", "order of the readings", "meters", "sensors", "hide a reading", "graphs", "menu-bar window meters", "small readings", "menu bar window", "chip power", "whole mac power", "battery level"]),
        setting("restoreSection", "How to undo what is active", "arrow.uturn.backward.circle", "general", .restore, ["recovery", "pending", "give the mac back", "what is active", "stuck", "revert", "how to undo"]),
        setting("keepAwake", "Keep awake", "cup.and.saucer.fill", "general", .keepAwake, ["caffeine", "sleep", "no sleep", "stay awake", "keep the mac awake", "awake until"]),
        setting("looks", "Text size and appearance", "textformat.size", "general", .looks, ["larger text", "font", "dark mode", "light", "depth", "motion", "accessibility", "zoom", "reduce motion", "how perflimiter looks", "depth that follows the pointer"]),
        setting("restart", "Resume limits after a restart", "arrow.clockwise", "general", .restart, ["reboot", "safety", "startup", "resume limits after a normal restart"], [.helper]),
        setting("shortcuts", "Keyboard shortcuts", "keyboard", "general", .shortcuts, ["hot keys", "hotkey", "keys", "keys for", "letter for", "remove all shortcuts"]),
        setting("macScreen", "Night Shift, True Tone, refresh rate", "display", "general", .macScreen, ["promotion", "hz", "screen settings", "refresh rate of the main screen", "light or dark for all of macos", "screen settings in macos"]),
        setting("macEnergy", "Sleep and energy settings in macOS", "moon.zzz", "general", .macEnergy, ["wake", "lock screen", "power nap", "keyboard backlight", "display sleep", "battery and energy", "keyboard", "network"]),
        setting("changes", "What PerfLimiter has changed", "list.bullet.rectangle", "general", .changes, ["applied", "verified", "requested", "original values", "journal"]),
        setting("removal", "Disable or uninstall PerfLimiter", "trash", "general", .removal, ["remove", "delete", "quit for good", "turn off"]),
        setting("memoryWarning", "Memory warning", "exclamationmark.triangle", "monitor", .memoryWarning, ["memory pressure", "swap", "ram alert", "nearly full", "warn when the mac’s memory in use stays high", "keep the largest apps at each warning", "erase the list"]),
        setting("modelFit", "Which AI model fits", "shippingbox", "ai", .modelFit, ["llm", "gguf", "mlx", "parameters", "context", "tokens", "quantization", "model size", "precision", "conversation length", "conversations at once", "conversation memory kept in", "read the model’s own numbers when i choose a file", "i know the numbers of my model", "layers", "key-value heads", "width of one head", "made of"]),
        setting("compareRuns", "Compare runs", "chart.bar.xaxis", "ai", .compareRuns, ["benchmark", "tokens per second", "tps", "results", "goal mode", "speed with a gpu cap"]),
        // It works on the adapter too, with the desk profile, so also on a Mac without a battery.
        setting("optimize", "Let Optimize set the limits", "wand.and.stars", "optimize", .optimize, ["automatic", "battery saver", "last longer", "optimize on battery", "start optimize", "desk profile"], [.helper, .idle]),
        setting("resumeOptimize", "Resume Optimize after a restart", "arrow.clockwise", "optimize", .resumeOptimize, ["resume optimize after a normal restart", "reboot"]),
        setting("optimizeControls", "What Optimize may change", "checklist", "optimize", .optimizeControls, ["allow", "permissions", "approved controls"], [.idle]),
        setting("chargeReminder", "Charge reminder", "bell", "battery", .chargeReminder, ["notify", "80 %", "unplug", "full", "notifications", "remind me when the battery reaches", "reminder level"], [.battery]),
        setting("batteryNotes", "Battery notes", "bell.badge", "battery", .batteryNotes, ["low battery", "adapter disconnected", "charging paused", "alerts", "notifications", "when the power adapter is disconnected", "when the charge falls while plugged in", "when charging pauses", "low level", "when charging pauses for ten minutes"], [.battery]),
        setting("historyLength", "How long history is kept", "calendar", "history", .historyLength, ["keep history for", "retention", "storage", "1 day", "7 days", "30 days"]),
        setting("historyExport", "Export the history", "square.and.arrow.up", "history", .historyExport, ["export csv", "export json", "save readings", "spreadsheet"]),
        setting("historyDelete", "Delete the history", "trash", "history", .historyDelete, ["erase history", "clear history", "purge"]),
        setting("helperInstall", "Install, update or remove the helper", "lock.shield", "helper", .helperInstall, ["reinstall", "administrator", "password", "daemon", "root", "privileged helper", "uninstall helper"]),
        setting("diagnostics", "Take a powermetrics sample", "stethoscope", "helper", .diagnostics, ["diagnostics", "debug", "raw figures"], [.helper]),
    ]

    public static let openApps = PaletteItem(id: "action.openApps", title: "Apps", symbol: "macwindow", kind: .page, target: .action(.openApps), place: "Its own window",
                                             words: ["app budgets", "running apps", "processes", "limit one app", "memory alert", "activity"])
    public static let restore = PaletteItem(id: "action.restore", title: "Restore everything", symbol: "arrow.uturn.backward", kind: .action, target: .action(.restore),
                                            place: "Gives the Mac back to macOS; alerts and settings stay", words: ["release everything", "reset", "undo all", "give back"])
    /// Works without the helper's answer too: the Off is kept and sent again when it answers.
    public static let limitsOff = PaletteItem(id: "action.limitsOff", title: "Switch limits off", symbol: "power", kind: .action, target: .action(.limitsOff),
                                              place: "Fans, GPU memory and app budgets stay as they are", words: ["off", "stop", "limits off", "stop limits", "turn off", "switch off", "disable limits", "unlimit", "full speed"], needs: [.idle])
    /// While the helper does not answer, all of a session is given back, as StopPreview says too.
    public static let limitsOffUnanswered: PaletteItem = {
        var i = limitsOff
        i.place = "The helper does not answer; fans and GPU memory go back too"
        return i
    }()
    /// `title` says which setting goes back to what.
    public static func undo(_ title: String, _ detail: String) -> PaletteItem {
        PaletteItem(id: "action.undo", title: title, symbol: "arrow.uturn.left", kind: .action, target: .action(.undo), place: detail, words: ["undo", "take back", "revert"])
    }

    /// What stands on a page besides the entries above, in its own words, for the result that is the page itself.
    public static let onPage: [String: [String]] = [
        "profiles": ["switch profiles automatically", "choose profiles by themselves", "they may also set the gpu limit (experimental)", "keep the display smooth", "power source", "only in a time window", "while this app is in front", "add a profile", "delete this profile", "my own setting again", "pause for 1 hour", "gpu not below"],
        "goals": ["it may change the cpu limit", "it may change the gpu limit (experimental)", "keep the mac awake until it ends", "never pause apps", "add a goal", "battery deadline", "stop this goal"],
        "replay": ["time shown", "back to live", "previous note", "next note", "pin a", "pin b", "compare two moments", "what changed", "the same as a table"],
        "ai": ["ai apps"],
        "assistant": ["ask perflimiter ai", "ai chat", "add llm", "manage models", "model recommendations", "hugging face", "ai permissions", "ai resource usage", "ai preferences", "undo ai changes"],
        "optimize": ["mode", "on battery", "why now", "current decision", "preview", "undo this decision", "back to the starting values", "turn off & restore", "preview, what would happen now", "desk profile (on the power adapter)"],
        "battery": ["the battery itself", "what affects charging", "battery, four separate facts", "right now", "what this means", "health trend", "sum up by", "charging: four different things", "ready for travel", "open battery settings", "ups"],
        "history": ["show", "time range", "kind", "readings as a table", "freeze to compare", "did a setting help", "compare your own numbers", "notes", "what changed", "why there can be gaps", "compare jobs"],
        "hardware": ["inside this mac", "3d picture", "cutaway", "battery voltage", "everything this mac reports", "look again", "fan settings"],
        "monitor": ["memory breakdown", "per core", "activity monitor"],
        "helper": ["status", "location"],
    ]

    /// Shown before anything is typed, as far as they exist. A place stands first: Return pressed at once must change nothing.
    public static let first = ["page.monitor", "action.openApps", "page.goals", "page.replay", "page.hardware", "action.undo", "action.limitsOff", "action.restore", "control.cpu", "control.gpu", "control.fans", "page.general"]

    private static func control(_ id: String, _ title: String, _ symbol: String, _ page: String, _ spot: PaletteSpot?, _ words: [String], _ needs: [PaletteNeed]) -> PaletteItem {
        PaletteItem(id: "control." + id, title: title, symbol: symbol, kind: .control, target: .page(page, spot), words: words, needs: needs)
    }
    private static func setting(_ id: String, _ title: String, _ symbol: String, _ page: String, _ spot: PaletteSpot, _ words: [String], _ needs: [PaletteNeed] = []) -> PaletteItem {
        PaletteItem(id: "setting." + id, title: title, symbol: symbol, kind: .setting, target: .page(page, spot), words: words, needs: needs)
    }
}
