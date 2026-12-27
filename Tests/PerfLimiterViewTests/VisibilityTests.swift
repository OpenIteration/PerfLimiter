// When a window counts as on screen, and a helper call that answers twice. No window is opened.
import Testing
import Foundation
@testable import PerfLimiter

@Suite struct WindowShown {
    @Test func closingOrNoWindowIsNotShown() {
        #expect(!WindowShownRule.shown(closing: true, becameKey: true, isVisible: true, occlusionVisible: true))
        #expect(!WindowShownRule.shown(closing: false, becameKey: true, isVisible: false, occlusionVisible: true))
    }
    @Test func coveredIsNotShownUnlessItJustBecameKey() {
        #expect(!WindowShownRule.shown(closing: false, becameKey: false, isVisible: true, occlusionVisible: false))
        #expect(WindowShownRule.shown(closing: false, becameKey: true, isVisible: true, occlusionVisible: false))
        #expect(WindowShownRule.shown(closing: false, becameKey: false, isVisible: true, occlusionVisible: true))
    }
    @Test func onlyChangesAreReported() {
        var last = OnlyChanges()
        #expect(last.take(false) == false)
        #expect(last.take(false) == nil)
        #expect(last.take(true) == true)
        #expect(last.take(true) == nil)
    }
}

@Suite struct RepliesAfterADisconnect {
    @Test @MainActor func theFirstAnswerCountsAndTheSecondIsDropped() async {
        var got: [Int] = []
        let once = Once<Int> { got.append($0) }
        once(1); once(2)                 // XPC may call both the error handler and the reply
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        #expect(got == [1])
    }
}
