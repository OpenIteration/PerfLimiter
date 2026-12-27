// PowerNote.swift: how long a battery note on the Battery page is still about now.
import Foundation

public extension PowerAlert {
    /// False once what the note told of is over; then it would pass for the present state.
    func stillHolds(percent: Double?, onAC: Bool, isCharging: Bool, fullyCharged: Bool, config: PowerAlertConfig) -> Bool {
        switch self {
        case .low: return !onAC && (percent.map { $0 < config.lowAt + PowerAlerts.lowRearm } ?? true)
        case .unplugged: return !onAC
        // macOS may still say "charged" when the charge has already fallen, so only a charge back at the top ends it.
        case .fallingOnAdapter: return onAC && !isCharging && (percent.map { $0 < 100 } ?? true)
        case .chargingPaused: return onAC && !isCharging && !fullyCharged
        }
    }
}
