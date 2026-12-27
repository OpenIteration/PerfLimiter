// OpenSheets.swift — the comparison sheets that are open, and what is entered in them. The Settings window
// drops its pages while nothing of it can be seen, so this may not belong to a page: a loaded file or a
// half-typed entry would be gone after a look at another window. Kept in memory only.
import SwiftUI

@MainActor final class OpenSheets: ObservableObject {
    @Published var runs: RunDesk?
    @Published var jobs: TrialBook?
    @Published var ai: AIBook?
    /// Whether the window with the pages is on screen.
    private let pagesShown: () -> Bool

    init(pagesShown: @escaping () -> Bool) { self.pagesShown = pagesShown }

    /// Whether the sheet over `book` is open. SwiftUI may also report a sheet closed because its page was
    /// taken away with the hidden window: nobody closed that one, and it comes back with the page.
    func isOpen<Book>(_ book: ReferenceWritableKeyPath<OpenSheets, Book?>) -> Binding<Bool> {
        Binding(get: { self[keyPath: book] != nil },
                set: { open in if !open, self.pagesShown() { self[keyPath: book] = nil } })
    }
}
