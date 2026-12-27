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

    private func results(_ levels: [String]) -> Data {
        Data(levels.map { #"{"kind":"llm","level":"\#($0)","model":"m1","tok_per_s":10}"# }.joined(separator: "\n").utf8)
    }

    @Test func runsAtLevelsThePageDoesNotShowAreNotCountedAsAdded() {
        let book = AIBook(store: nil)
        book.take(results: results(["60", "40"]))
        #expect(book.rows.isEmpty && book.chosen.source == .published)
        #expect(book.note?.contains("added") == false && book.note?.contains("other GPU levels") == true)
        book.take(results: results(["default", "50", "30", "10"]))
        #expect(book.rows.map(\.gpu) == [100, 50, 30])
        #expect(book.note?.hasPrefix("3 runs added. 1 run at") == true)
    }

    @Test func aCommaThatMayMeanThousandsIsAskedAbout() {
        let book = AIBook(store: nil)
        book.model = "m"; book.prompt = "1,576"; book.add()
        #expect(book.rows.isEmpty && book.prompt == "1,576" && book.note?.contains("comma") == true)
        book.prompt = "1576"; book.generation = "0,125"; book.add()
        #expect(book.rows.first?.prompt == 1576 && book.rows.first?.generation == 0.125)
    }

    @Test func aFailedSaveIsNotCalledDone() throws {
        // A file stands where the folder should be, so nothing can be written.
        let blocked = FileManager.default.temporaryDirectory.appendingPathComponent("pl-aiblocked-\(UUID().uuidString)")
        try Data("x".utf8).write(to: blocked)
        defer { try? FileManager.default.removeItem(at: blocked) }
        let book = AIBook(store: ListStore(url: blocked.appendingPathComponent("ai.json")))
        book.model = "m"; book.generation = "40"; book.add()
        #expect(book.rows.count == 1 && book.note?.contains("not saved") == true)
        book.take(results: results(["50"]))
        #expect(book.rows.count == 2 && book.note?.contains("not saved") == true)
        book.removeChosen()
        #expect(book.rows.count == 1 && book.note?.contains("not saved") == true)
    }

    @Test func figuresAlreadyInTheFileAreNotCalledUnsaved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pl-aiagain-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ListStore<AIRow>(url: folder.appendingPathComponent("ai.json"))
        let first = AIBook(store: store)
        first.take(results: results(["50"]))
        let later = AIBook(store: store)
        #expect(later.rows.count == 1)
        // A file takes the folder's place: from here on every write fails.
        try FileManager.default.removeItem(at: folder)
        try Data("x".utf8).write(to: folder)
        for book in [first, later] {                              // saved by this book, and loaded by it
            book.take(results: results(["50"]))
            #expect(book.note == "Those figures are already here.")
        }
        // Figures that did fail to be saved are still called so when read again.
        for _ in 0..<2 {
            later.take(results: results(["30"]))
            #expect(later.rows.count == 2 && later.note?.contains("not saved") == true)
        }
    }

    @Test func figuresBesideAnUnreadableFileAreNotCalledSaved() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pl-aibad-\(UUID().uuidString).json")
        try Data("not json".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let book = AIBook(store: ListStore(url: file))
        book.model = "m"; book.generation = "40"; book.add()
        #expect(book.note?.contains("not saved") == true)
        #expect(try String(contentsOf: file, encoding: .utf8) == "not json")
        _ = render(LocalAIPage(book: book), width: 600, name: "local-ai-not-saved", dark: false)
    }
}
