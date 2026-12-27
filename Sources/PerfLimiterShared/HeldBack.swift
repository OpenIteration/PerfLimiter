// HeldBack.swift: the one answer to "why is this control not set after a macOS update?" (OSGate).
import PerfLimiterCore

extension HelperStatus {
    /// The sentence for GPU limit, fan speed and GPU memory while the helper waits for a new check; nil when it does not.
    public var heldBack: String? { undocumentedHeld == true ? OSGate.reason : nil }
}
