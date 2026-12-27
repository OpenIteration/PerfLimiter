// The figures behind the small graph in each app row, and what keeping them costs.
import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct AppRowGraph {
    @Test func onlyTheUnbrokenTailIsDrawn() {
        var h = AppHistory()
        for (t, c) in [(0.0, 1.0), (1, 2), (10, 3), (11, 4)] { h.add(.init(t: t, cores: c, bytes: nil)) }   // a hole between 1 and 10
        #expect(h.recentCores == [3, 4])
        h.add(.init(t: 12, cores: nil, bytes: 1))
        #expect(h.recentCores == [])                                              // nothing current
    }
    @Test func itStaysBoundedAndCheap() {
        var apps = [AppHistory](repeating: AppHistory(), count: 200)
        let started = Date()
        var drawn = 0
        for t in 0..<120 {
            for i in apps.indices { apps[i].add(.init(t: Double(t), cores: 0.5, bytes: 1e9)); drawn += apps[i].recentCores.count }
        }
        #expect(apps.allSatisfy { $0.points.count <= 61 } && drawn > 0)
        // Two hundred apps for two minutes of seconds: a generous bound that only catches a real mistake.
        #expect(Date().timeIntervalSince(started) < 10)
    }
}
