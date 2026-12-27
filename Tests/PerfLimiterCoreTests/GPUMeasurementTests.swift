// What a GPU measurement is used for, with the thermal states handed in. No GPU load runs.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct GPUMeasurementOnAHotMac {
    @Test func noLoadStartsOnSeriousOrCritical() {
        #expect(!OwnWork.allowed(.serious) && !OwnWork.allowed(.critical) && OwnWork.allowed(.nominal))
    }
    @Test func aCoolMeasurementIsStored() {
        let r = GPUMeasurement.result(peakWatts: 61.4, previousWatts: 40, hot: false)
        #expect(r.referenceWatts == 61 && r.message == "Full GPU load drew 61 W. That is now 100 %.")
    }
    @Test func aHotOrEmptyMeasurementKeepsTheOldFigureAndClaimsNothing() {
        for r in [GPUMeasurement.result(peakWatts: 30, previousWatts: 40, hot: true),
                  GPUMeasurement.result(peakWatts: 2, previousWatts: 40, hot: false),
                  GPUMeasurement.result(peakWatts: .nan, previousWatts: 40, hot: false)] {
            #expect(r.referenceWatts == 40 && !r.message.contains("is now"))
        }
    }
}
