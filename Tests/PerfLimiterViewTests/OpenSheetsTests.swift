// The comparison sheets outlast the pages of a hidden Settings window, and close only when somebody closes them.
import Testing
import SwiftUI
@testable import PerfLimiter

@MainActor @Suite struct SheetsThatOutlastThePage {
    @Test func aSheetTakenAwayWithAHiddenWindowComesBack() {
        var shown = true
        let sheets = OpenSheets(pagesShown: { shown })
        let desk = RunDesk()
        sheets.runs = desk; sheets.jobs = TrialBook(store: nil); sheets.ai = AIBook(store: nil)
        desk.goal.minGeneration = 71; sheets.jobs?.time = "98"; sheets.ai?.prompt = "15"
        shown = false
        sheets.isOpen(\.runs).wrappedValue = false
        sheets.isOpen(\.jobs).wrappedValue = false
        sheets.isOpen(\.ai).wrappedValue = false
        #expect(sheets.runs === desk && sheets.runs?.goal.minGeneration == 71)
        #expect(sheets.jobs?.time == "98" && sheets.ai?.prompt == "15")
        shown = true
        #expect(sheets.isOpen(\.runs).wrappedValue)
        sheets.isOpen(\.runs).wrappedValue = false                // Esc, with the page there
        #expect(sheets.runs == nil && sheets.jobs != nil && sheets.ai != nil)
    }
}
