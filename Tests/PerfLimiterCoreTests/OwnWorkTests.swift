import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct OwnWorkUnderHeat {
    @Test func onlyACoolOrWarmMacGetsOurOwnLoad() {
        #expect(OwnWork.allowed(.nominal) && OwnWork.allowed(.fair))
        #expect(!OwnWork.allowed(.serious) && !OwnWork.allowed(.critical))
    }
    @Test func aMeasurementTakenHotNeverLowersTheReference() {
        #expect(OwnWork.referenceWatts(requested: 20, stored: 68, thermal: .serious) == 68)
        #expect(OwnWork.referenceWatts(requested: 80, stored: 68, thermal: .critical) == 80)
        #expect(OwnWork.referenceWatts(requested: 20, stored: 68, thermal: .fair) == 20)
    }
}
