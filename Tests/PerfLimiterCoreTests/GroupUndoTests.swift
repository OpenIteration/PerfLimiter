// GPU power, energy mode and GPU memory written as one group, against pretend devices.
import Testing
import Foundation
@testable import PerfLimiterCore

private func devices() -> (gpu: FakeAdapter, mode: FakeAdapter, memory: FakeAdapter) {
    (FakeAdapter("gpu.power", hardware: .number(90)), FakeAdapter("lpm.ac", scope: "ac", hardware: .number(0)),
     FakeAdapter("gpu.memory", hardware: .number(100)))
}

@Suite struct OneFailedWriteUndoesTheEarlierOnes {
    @Test func newWritesAreGivenBackNewestFirst() {
        let d = devices()
        let (core, _) = rig([d.gpu, d.mode, d.memory])
        let token = core.beginSession()!
        let keys = [d.gpu, d.mode, d.memory].map(\.descriptor.key)
        let before = core.heldValues()
        _ = core.apply(keys[0], .number(40), token: token)
        _ = core.apply(keys[1], .number(1), token: token)
        d.memory.failApply = true
        _ = core.apply(keys[2], .number(50), token: token)
        let back = core.undo(keys, changedSince: before)
        #expect(back.map(\.key) == [keys[1], keys[0]])
        #expect(d.gpu.hardware == .number(90) && d.mode.hardware == .number(0) && d.memory.hardware == .number(100))
    }
    @Test func whatWasAlreadyHeldUnchangedStays() {
        let d = devices()
        let (core, _) = rig([d.gpu, d.mode, d.memory])
        let token = core.beginSession()!
        let keys = [d.gpu, d.mode, d.memory].map(\.descriptor.key)
        _ = core.apply(keys[0], .number(40), token: token)
        let before = core.heldValues()                               // the next request starts here
        _ = core.apply(keys[0], .number(40), token: token)
        _ = core.apply(keys[1], .number(1), token: token)
        d.memory.failApply = true
        _ = core.apply(keys[2], .number(50), token: token)
        let back = core.undo(keys, changedSince: before)
        #expect(back.map(\.key) == [keys[1]])
        #expect(d.gpu.hardware == .number(40) && d.mode.hardware == .number(0))
    }
}
