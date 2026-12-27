// The one-step budget: when it is offered, what the preview says, and that it ends by itself.
import Testing
import Foundation
@testable import PerfLimiterCore

private func choice(_ name: String, cores: Double? = 2.34, protected: String? = nil, has: Bool = false) -> QuickBudget.Choice {
    .init(key: name, name: name, usingCores: cores, protected: protected, hasBudget: has)
}

@Suite struct OneStepBudget {
    @Test func offeredOnlyWhereABudgetIsPossible() {
        #expect(QuickBudget.refusal(choice("a"), helperCanBudget: true) == nil)
        #expect(QuickBudget.refusal(choice("a", protected: "Part of macOS."), helperCanBudget: true) == "Part of macOS.")
        #expect(QuickBudget.refusal(choice("a"), helperCanBudget: false) != nil)
        #expect(QuickBudget.refusal(choice("a", has: true), helperCanBudget: true) != nil)
        #expect(QuickBudget.honest.contains("cannot guarantee that memory use goes down"))
        #expect(QuickBudget.lengths.map(\.seconds) == [900, 3600])
    }
    @Test func thePreviewListsOnlyTheChosenAndNamesWhatIsLeftOut() {
        let apps = [choice("One"), choice("Two", cores: nil), choice("Three", protected: "Part of macOS."), choice("Four")]
        let rows = QuickBudget.preview(apps, chosen: ["One", "Two", "Three"], helperCanBudget: true, budgetsInUse: AppRuleBook.maxRules - 1)
        #expect(rows.map(\.applies) == [true, false, false])
        #expect(rows[0].text == "One: uses 2.3 cores now, then at most 1 core")
        #expect(rows[1].text.contains("At most 16 apps") && rows[2].text.hasSuffix("Part of macOS."))
    }
    @Test func itEndsByItselfWhenItsTimeIsOver() throws {
        var book = AppRuleBook(firstSession: 1)
        let me = RuleOwner(connection: 1, uid: 501)
        let session = try book.begin(me, consoleUID: 501, now: 0).get()
        let budget = try CPUBudget.make(QuickBudget.cores, .cores, logicalCPUs: 8).get()
        let rule = AppRule(target: AppTarget(main: ProcessIdentity(pid: 100, startSec: 1, startUsec: 0), bundleID: "test.app"), budget: budget, seconds: QuickBudget.lengths[0].seconds)
        try book.submit(AppRulesRequest(session: session, revision: 1, rules: [rule]), from: me, consoleUID: 501, logicalCPUs: 8, now: 0).get()
        for t in stride(from: 10.0, to: 900, by: 10) { book.heartbeat(me, now: t); _ = book.tick(consoleUID: 501, now: t) }
        #expect(book.live.count == 1)
        book.heartbeat(me, now: 900)
        _ = book.tick(consoleUID: 501, now: 900)
        #expect(book.live.isEmpty && book.ended.map(\.state) == [.expired])
    }
}
