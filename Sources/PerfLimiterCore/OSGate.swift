// OSGate.swift: after macOS changes, the controls Apple does not document wait until "Check this
// Mac" has passed on the new build. Giving a control back is never held up.
import Foundation

public enum OSGate {
    /// GPU power, GPU memory and fan speed. Energy modes are pmset's own and are not held.
    public static let undocumented: Set<String> = ["gpu.cap", "gpu.memory", "fan.speed"]
    public static let reason = "Held back: macOS has changed since Settings → Check last passed. Run the check again."

    /// Nil `checked` = the check never passed here, so there is nothing to compare with.
    public static func holds(checked: String?, current: String) -> Bool { checked.map { $0 != current } ?? false }

    public static func refusal(_ key: FieldKey, held: Bool) -> String? {
        held && undocumented.contains(key.field) ? reason : nil
    }
}
