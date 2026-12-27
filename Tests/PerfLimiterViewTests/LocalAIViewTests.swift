// The Local AI comparison with invented and published figures, kept in a folder of the test's own.
import Testing
import SwiftUI
import AppKit
import PerfLimiterShared
@testable import PerfLimiter
@testable import PerfLimiterCore

@MainActor @Suite struct LocalAIPictures {
    @Test func figuresAreCheckedKeptAndDrawn() {
        let store = ListStore<AIRow>(url: FileManager.default.temporaryDirectory.appendingPathComponent("pl-aiview-\(UUID().uuidString)/ai.json"))
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        let book = AIBook(store: store)
        #expect(book.rows.isEmpty && book.chosen.source == .published && book.lines[3].prompt?.value == 1132)
        let size = render(LocalAIPage(book: book, referenceWatts: 70), width: 600, name: "local-ai-published")
        #expect(size.width == 600 && size.height > 300)

        book.add()
        #expect(book.rows.isEmpty)
        book.model = "My model"; book.generation = "-1"; book.add()
        #expect(book.rows.isEmpty)
        book.generation = "40,5"; book.add()
        #expect(book.rows.map(\.generation) == [40.5] && book.chosen == AISet(model: "My model", source: .entered))

        let file = Data(#"{"kind":"llm","level":"50","model":"m1","tok_per_s":10,"long_prefill_tok_per_s":100}"#.utf8)
        book.take(results: file)
        book.take(results: file)
        #expect(book.rows.count == 2 && book.note == "Those figures are already here.")
        #expect(store.load()?.count == 2)
        book.removeChosen()
        #expect(store.load()?.map(\.model) == ["My model"])
        book.take(results: Data("nothing".utf8))
        #expect(book.rows.count == 1)
    }
}
