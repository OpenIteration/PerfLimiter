// RestoreHelp.swift: what a person can do by hand while a setting is still waiting to be restored.
// Pure. Where something has not been tried, the sentence says so.
import Foundation

public enum RestoreHelp {
    public static func manualStep(_ key: FieldKey) -> String {
        switch key.field {
        case "gpu.cap":
            return "By hand: press Retry. If that does not work, restart the Mac; that this clears the GPU power limit has not been tested."
        case "power.mode":
            let source = key.scope == "ac" ? "On power adapter" : key.scope == "battery" ? "On battery" : "both power sources"
            return "By hand: open System Settings → Battery (on a desktop Mac: Energy) and set the energy mode (\(source)) to the one you had."
        case "gpu.memory":
            return "By hand: restart the Mac. macOS goes back to its own GPU memory limit at every restart."
        case "fan.speed":
            return "By hand: press Retry. If that does not work, restart the Mac; whether a restart alone frees the fans has not been tested."
        case "display.brightness":
            return "By hand: set the brightness with the brightness keys or in System Settings → Displays."
        default:
            return "By hand: press Retry. If that does not work, restart the Mac and check this setting."
        }
    }
}
