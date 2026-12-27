// A seeded mix of requests from two clients (the app and the command line) against pretend
// hardware: sessions begin, writes arrive late with old tokens, Off and automatic requests come
// in between. Whatever the order, an ended session writes nothing and Off leaves nothing applied.
import Testing
import Foundation
@testable import PerfLimiterCore

/// The same sequence every run for a seed.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct CommandLineAndAppReplay {
    @Test(arguments: Array(UInt64(1)...40)) func offIsFinalForBothClients(seed: UInt64) {
        var random = Seeded(state: seed)
        let gpu = FakeAdapter("gpu.cap", hardware: .systemManaged)
        let (c, _) = rig([gpu])
        var tokens: [SessionToken] = []
        for _ in 0..<60 {
            switch Int.random(in: 0..<5, using: &random) {
            case 0:                                                  // either client starts managing
                if let t = c.beginSession(automatic: Bool.random(using: &random)) { tokens.append(t) }
            case 1, 2:                                               // a request arrives, possibly late
                guard let t = tokens.randomElement(using: &random) else { continue }
                let current = c.isCurrent(t), writes = gpu.writes.count
                let outcome = c.apply(gpuKey, .number(Double(Int.random(in: 5...60, using: &random))), token: t)
                if !current { #expect(outcome == .stale && gpu.writes.count == writes, "seed \(seed)") }
            case 3:                                                  // Off, from either client
                _ = c.turnOff(reason: "replay")
                #expect(gpu.hardware == .systemManaged && c.ownedCount == 0, "seed \(seed)")
                #expect(tokens.allSatisfy { !c.isCurrent($0) }, "seed \(seed)")
            default:
                _ = c.releaseField(gpuKey)
                #expect(gpu.hardware == .systemManaged, "seed \(seed)")
            }
            #expect(tokens.filter { c.isCurrent($0) }.count <= 1, "seed \(seed)")
        }
        _ = c.turnOff(reason: "end")
        #expect(gpu.hardware == .systemManaged && c.ownedCount == 0, "seed \(seed)")
    }
}
