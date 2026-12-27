// FanRequest.swift: a fan speed outside what the fans can do is stored as what is really held.
import Foundation

public extension LimitConfig {
    /// `speeds` is what the fans took, in fan order. The form of the request (one for all, or one each)
    /// stays unless one number can no longer say it.
    mutating func recordFans(held speeds: [Int]) {
        guard !speeds.isEmpty, fanSpeeds(count: speeds.count) != speeds else { return }
        if (fanRPMs ?? []).isEmpty, Set(speeds).count == 1 { fanRPM = speeds[0] }
        else { fanRPM = nil; fanRPMs = speeds }
    }
}
