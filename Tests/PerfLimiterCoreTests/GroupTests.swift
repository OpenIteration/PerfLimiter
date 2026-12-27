// Controls that belong together: Low Power Mode on the power adapter and on battery.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct PowerModePair {
    let ac = mode("ac", 0), batt = mode("battery", 0)

    @Test func bothTake() {
        let (c, _) = rig([ac, batt])
        let g = c.applyGroup([acKey, battKey], .number(1), token: c.beginSession()!)
        #expect(g.failed == nil && g.rolledBack.isEmpty)
        #expect(ac.hardware == .number(1) && batt.hardware == .number(1) && c.ownedCount == 2)
    }

    @Test(arguments: [true, false])
    func theSecondFailingGivesBackTheFirst(_ silently: Bool) {
        if silently { batt.swallowWrites = true } else { batt.failApply = true }
        let (c, _) = rig([ac, batt])
        let g = c.applyGroup([acKey, battKey], .number(1), token: c.beginSession()!)
        #expect(g.failed == battKey)
        #expect(g.rolledBack == [RestoreItem(key: acKey, outcome: .restored(.number(0)))])
        #expect(ac.hardware == .number(0) && batt.hardware == .number(0) && c.ownedCount == 0)
    }

    @Test func theFirstFailingLeavesTheSecondUntried() {
        ac.failApply = true
        let (c, _) = rig([ac, batt])
        let g = c.applyGroup([acKey, battKey], .number(1), token: c.beginSession()!)
        #expect(g.failed == acKey && g.outcomes[battKey] == nil)
        #expect(batt.writes.isEmpty && c.ownedCount == 0)
    }

    /// A desktop Mac reports no battery setting: nothing to write there, and nothing to undo here.
    @Test func aSourceThisMacDoesNotHaveIsNotAFailure() {
        batt.failRead = true
        let (c, _) = rig([ac, batt])
        let g = c.applyGroup([acKey, battKey], .number(1), token: c.beginSession()!)
        #expect(g.failed == nil && ac.hardware == .number(1) && batt.writes.isEmpty)
    }

    @Test func aSourceThePersonTookBackStaysTheirs() {
        let (c, _) = rig([ac, batt])
        let t = c.beginSession()!
        _ = c.applyGroup([acKey, battKey], .number(1), token: t)
        batt.hardware = .number(2)
        c.observe()
        ac.failApply = true; ac.hardware = .number(0); c.observe()
        _ = c.applyGroup([acKey, battKey], .number(1), token: t)
        #expect(batt.hardware == .number(2))
        #expect(c.status().first { $0.key == battKey }?.state == .userOverride)
    }

    @Test func aRollbackThatFailsIsPendingNotForgotten() {
        ac.failRelease = true; batt.failApply = true
        let (c, _) = rig([ac, batt])
        let g = c.applyGroup([acKey, battKey], .number(1), token: c.beginSession()!)
        #expect(g.rolledBack.first?.outcome.isPending == true)
        #expect(c.status().first?.state == .restorePending)
        ac.failRelease = false
        #expect(c.turnOff(reason: "test").clean && ac.hardware == .number(0))
    }

    @Test func rollbackRunsNewestFirst() {
        let x = mode("x", 0), failing = mode("y", 0)
        failing.failApply = true
        let (c, _) = rig([ac, x, failing])
        let g = c.applyGroup([acKey, x.descriptor.key, failing.descriptor.key], .number(1), token: c.beginSession()!)
        #expect(g.rolledBack.map(\.key) == [x.descriptor.key, acKey])
    }
}
