// The picture beside "Does my model fit?". Nothing here is put on screen.
import Testing
import SwiftUI
import AppKit
@testable import PerfLimiter

private let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/look")

@MainActor @Suite struct ModelLookTests {
    private func size<V: View>(_ v: V) -> CGSize { _ = NSApplication.shared; return NSHostingView(rootView: v).fittingSize }

    @Test func theClassFollowsTheChosenSize() {
        #expect([1, 10, 11, 40, 41, 512].map(ModelOrb.of(billions:)) == [.small, .small, .medium, .medium, .large, .large])
    }
    @Test func everyClassHasNineViewsAndStaysSmall() throws {
        let strips = ModelOrb.strips(in: folder)
        #expect(strips.count == ModelOrb.allCases.count)
        for o in ModelOrb.allCases { #expect(try Data(contentsOf: folder.appendingPathComponent("orb-\(o.rawValue).webp")).count < 20_000) }
        #expect(ModelOrb.strips(in: nil).isEmpty)
    }
    /// The heading takes the height it had, and says only its words without a known size or without the look.
    @Test func theHeadingTakesNoMoreRoom() {
        let strips = ModelOrb.strips(in: folder), plain = size(Text("Does my model fit?"))
        func heading(_ o: ModelOrb?, look: Bool = true) -> some View { ModelHeading(size: o).environment(\.orbStrips, strips).environment(\.feelLook, look).environment(\.feelLevel, look ? .full : .still) }
        for o in ModelOrb.allCases { #expect(size(heading(o)).height == plain.height && size(heading(o)).width > plain.width) }
        #expect(size(heading(nil)) == plain && size(heading(.large, look: false)) == plain)
    }
}
