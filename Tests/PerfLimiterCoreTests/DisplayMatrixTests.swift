// Two identical displays, and HDR headroom going away. Pretend devices; no display is touched.
import Testing
import Foundation
@testable import PerfLimiterCore
import PerfLimiterShared

private func screen(_ scope: String, _ brightness: Double) -> FakeAdapter {
    let a = FakeAdapter("display.brightness", scope: scope, hardware: .number(brightness), title: "Studio Display"); a.ceilingOnly = true
    return a
}

@Suite struct TwinDisplays {
    @Test func eachGetsItsOwnOriginalBackAlsoWhenOneIsUnpluggedInBetween() {
        let left = screen("ext-A", 80), right = screen("ext-B", 65)
        let store = MemoryJournalStore()
        let (core, _) = rig([left, right], store: store)
        let t = core.beginSession()!
        _ = core.apply(left.descriptor.key, .number(40), token: t)
        _ = core.apply(right.descriptor.key, .number(40), token: t)
        // The next launch finds only the left one.
        let (again, _) = rig([left], store: store)
        #expect(left.hardware == .number(80) && right.hardware == .number(40))
        #expect(again.status().count == 1 && again.mode == .recoveryPending)
        again.addAdapter(right)
        _ = again.retryPending()
        #expect(right.hardware == .number(65) && left.hardware == .number(80) && again.mode != .recoveryPending)
    }
}

@Suite struct HDRHeadroomLoss {
    @Test func theBoostShrinksWithTheHeadroomAndNeverDimsBelowNormal() {
        let factors = [2.0, 1.4, 1.0, 0.6, 0, -1, .nan, .infinity].map { BoostRule.factor(headroom: $0) }
        #expect(factors[0] > factors[1] && factors[1] > factors[2])
        #expect(Array(factors[2...]) == Array(repeating: 1.0, count: 6))
        #expect(BoostRule.factor(headroom: 100) == BoostRule.most)
    }
}
