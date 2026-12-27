import Testing
@testable import PerfLimiterCore

@Suite struct Undoing {
    @Test func theLastChangeComesBackFirst() {
        var t = UndoTrail<Int>(), now = ["a": 2, "b": 9]
        t.note("a", title: "A", from: 1, to: 2, at: 0); t.note("b", title: "B", from: 8, to: 9, at: 10)
        #expect(t.last?.title == "B")
        let b = t.takeBack(t.last!.id) { now[$0] }; #expect(b?.before == 8); now["b"] = 8
        #expect(t.takeBack(t.last!.id) { now[$0] }?.before == 1 && t.last == nil)
    }
    @Test func aDragIsOneChange() {
        var t = UndoTrail<Int>()
        for i in 0..<10 { t.note("a", title: "A", from: i, to: i + 1, at: Double(i)) }
        #expect(t.changes.count == 1 && t.last?.before == 0 && t.last?.after == 10)
        t.note("a", title: "A", from: 10, to: 11, at: 20); #expect(t.changes.count == 2, "after a rest it is a new one")
    }
    @Test func thereAndBackAgainIsNoChange() {
        var t = UndoTrail<Bool>()
        t.note("a", title: "A", from: false, to: true, at: 0); t.note("a", title: "A", from: true, to: false, at: 0.5)
        #expect(t.last == nil); #expect(t.note("a", title: "A", from: true, to: true, at: 1) == nil && t.last == nil)
    }
    /// Someone changed it again elsewhere: the old value would replace a choice this list knows nothing about.
    @Test func aNewerValueIsLeftAlone() {
        var t = UndoTrail<Int>()
        t.note("a", title: "A", from: 1, to: 2, at: 0)
        let id = t.last!.id
        #expect(t.takeBack(id) { _ in 3 } == nil && t.last == nil); #expect(t.takeBack(id) { _ in 2 } == nil, "only once"); 
    }
    @Test func theListStaysShort() {
        var t = UndoTrail<Int>()
        for i in 0..<50 { t.note("a", title: "A", from: i, to: i + 1, at: Double(i) * 10) }
        #expect(t.changes.count == UndoTrail<Int>.most && t.last?.after == 50); t.forgetAll(); #expect(t.last == nil)
    }
}
