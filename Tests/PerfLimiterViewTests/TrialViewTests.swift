// The job comparison with invented results, kept in a folder of the test's own.
import Testing
import SwiftUI
import AppKit
import PerfLimiterShared
@testable import PerfLimiter
@testable import PerfLimiterCore

@MainActor private func scratch() -> TrialStore {
    TrialStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("pl-trialview-\(UUID().uuidString)/trials.json"))
}

@MainActor private func enter(_ book: TrialBook, pair: Int, gpu: Int, seconds: String, wattHours: String) {
    book.kind = .export; book.job = "Holiday film, 1080p"; book.pair = pair; book.gpu = gpu
    book.brightness = "60"; book.time = seconds; book.wattHours = wattHours
    book.add()
}

@MainActor @Suite struct JobComparison {
    @Test func entriesAreCheckedKeptAndCompared() throws {
        let store = scratch()
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        let book = TrialBook(store: store)
        book.add()
        #expect(book.trials.isEmpty && book.note == "Say what was done.")
        book.job = "x"; book.brightness = "160"; book.time = "5"; book.add()
        #expect(book.trials.isEmpty && book.note == "Brightness is a number from 0 to 100.")
        book.brightness = "60"; book.time = "nan"; book.add()
        #expect(book.trials.isEmpty)
        book.job = ""
        for (pair, off, half) in [(1, "100", "125"), (2, "102", "126"), (3, "99", "123")] {
            enter(book, pair: pair, gpu: 100, seconds: off, wattHours: "2,0")
            enter(book, pair: pair, gpu: 50, seconds: half, wattHours: "1.4")
        }
        #expect(book.trials.count == 6 && book.note == "Added.")
        #expect(book.baseline == TrialSetting() && book.candidate == TrialSetting(cpu: 100, gpu: 50))
        #expect(book.report?.pairsCounted == 3)
        #expect(store.load()?.count == 6)
        let again = TrialBook(store: store)
        #expect(again.job == "Holiday film, 1080p" && again.report?.suggestion != nil)

        let size = render(TrialPage(book: again), width: 600, name: "compare-jobs")
        #expect(size.width == 600 && size.height > 300)
        again.delete(again.trials[0].id)
        #expect(store.load()?.count == 5)
        enter(again, pair: 9, gpu: 50, seconds: "1", wattHours: "")
        again.job = "HOLIDAY FILM, 1080P"; again.brightness = "60"; again.time = "1"; again.add()
        #expect(again.jobs == ["Holiday film, 1080p"])
    }

    @Test func aFileThatCannotBeReadIsNotOverwritten() throws {
        let store = scratch()
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.url)
        let book = TrialBook(store: store)
        #expect(book.note?.contains("could not be read") == true)
        enter(book, pair: 1, gpu: 100, seconds: "10", wattHours: "")
        #expect(try String(contentsOf: store.url, encoding: .utf8) == "not json")
        #expect(book.trials.count == 1 && book.note?.contains("not saved") == true)
        book.delete(book.trials[0].id)
        #expect(book.trials.isEmpty && book.note?.contains("not saved") == true)
    }

    @Test func aFailedSaveIsNotCalledAdded() throws {
        // A file stands where the folder should be, so nothing can be written until it is gone.
        let blocked = FileManager.default.temporaryDirectory.appendingPathComponent("pl-trialblocked-\(UUID().uuidString)")
        try Data("x".utf8).write(to: blocked)
        defer { try? FileManager.default.removeItem(at: blocked) }
        let book = TrialBook(store: TrialStore(url: blocked.appendingPathComponent("trials.json")))
        enter(book, pair: 1, gpu: 100, seconds: "10", wattHours: "")
        #expect(book.trials.count == 1 && book.note?.contains("not saved") == true)
        _ = render(TrialPage(book: book), width: 600, name: "compare-jobs-not-saved", dark: false)
        try FileManager.default.removeItem(at: blocked)
        enter(book, pair: 1, gpu: 50, seconds: "12", wattHours: "")
        #expect(book.note == "Added.")
    }

    @Test func aCommaInATimeAndInAnEnergy() {
        let book = TrialBook(store: nil)
        for (text, seconds) in [("1,200", 1200.0), ("980", 980), ("1,5", 1.5), ("0,125", 0.125), ("1,234.5", 1234.5)] {
            enter(book, pair: 1, gpu: 100, seconds: text, wattHours: "")
            #expect(book.trials.last?.seconds == seconds, "\(text)")
        }
        let count = book.trials.count
        enter(book, pair: 1, gpu: 100, seconds: "100", wattHours: "1,234")          // 1.234 or 1234: not guessed
        #expect(book.trials.count == count && book.note?.contains("comma") == true)
        enter(book, pair: 1, gpu: 100, seconds: "100", wattHours: "0,125")
        #expect(book.trials.last?.wattHours == 0.125)
    }

    @Test func lightUseNeedsTheCharge() {
        let book = TrialBook(store: nil)
        book.kind = .lightUse; book.job = "notes"; book.brightness = "50"; book.time = "60"
        book.add()
        #expect(book.trials.isEmpty)
        book.chargeStart = "80"; book.chargeEnd = "85"; book.add()
        #expect(book.trials.isEmpty)
        book.chargeEnd = "65"; book.add()
        #expect(book.trials.first?.seconds == 3600 && book.trials.first?.onBattery == true)
    }
}
