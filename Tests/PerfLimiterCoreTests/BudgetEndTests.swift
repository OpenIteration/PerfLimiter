import Testing
@testable import PerfLimiterCore

@Suite struct TimedBudgetEnd {
    @Test func thePreviewNamesTheEnd() {
        #expect(BudgetEnd.preview(app: "Exporter", endsAt: "14:35") == "It ends by itself at about 14:35, later if the Mac sleeps.")
        #expect(BudgetEnd.preview(app: "Exporter", endsAt: nil) == "It stays until Exporter quits or you release it.")
    }
    @Test func theNoteListsWhatWasReleasedAndWhatWasNot() {
        let note = BudgetEnd.note(reason: "The time you chose is over.", app: "Exporter", budget: "1.5 cores", protected: 2, alertStays: true,
                                  coresBefore: 5.25, coresDuring: (1.42, 60))
        #expect(note == "The time you chose is over. Released: the CPU budget of 1.5 cores for Exporter. Exceptions: 2 protected processes were never paused. The memory alert is still on. Average CPU: 5.2 cores before the limit, 1.4 in its last 60 seconds.")
    }
    @Test func missingReadingsAreSaidNotInvented() {
        let none = BudgetEnd.note(reason: "", app: "A", budget: nil, protected: 0, alertStays: false, coresBefore: 2, coresDuring: nil)
        #expect(none.hasPrefix("The time you chose is over.") && none.hasSuffix("CPU use was not measured: the list was closed."))
        #expect(!none.contains("Exceptions") && !none.contains("memory alert"))
        let late = BudgetEnd.note(reason: "x", app: "A", budget: nil, protected: 1, alertStays: false, coresBefore: nil, coresDuring: (0.5, 10))
        #expect(late.contains("1 protected process was never paused") && late.contains("no reading from before"))
    }
}
