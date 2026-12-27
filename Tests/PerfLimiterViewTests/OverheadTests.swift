// What docs/overhead.md found to be expensive must not come back unseen.
import Testing
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared
@testable import PerfLimiter

private let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/PerfLimiter")

@MainActor @Suite struct Overhead {
    /// Both are drawn with Metal, and one of either anywhere costs about 260 MB of graphics memory for some seconds.
    @Test func nothingIsDrawnWithACanvasOrAShadowInAFill() throws {
        let files = try FileManager.default.contentsOfDirectory(at: views, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        #expect(files.count > 50)
        for f in files {
            for line in try String(contentsOf: f, encoding: .utf8).components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                #expect(line.range(of: #"\bCanvas\s*(\{|\()"#, options: .regularExpression) == nil && !line.contains(".shadow(.drop") && !line.contains(".shadow(.inner"),
                        "\(f.lastPathComponent): \(line)")
            }
        }
    }
    /// The shadow is a picture outside the card: nothing of it under the card, and darker below than above.
    @Test(arguments: PlateShadow.Kind.allCases) func theShadowLiesOnlyOutsideTheCard(kind: PlateShadow.Kind) throws {
        let picture = try #require(PlateShadow.paint(kind)), cg = try #require(picture.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: cg), n = rep.pixelsWide, reach = Int(kind.reach * 2)
        func dark(_ x: Int, _ y: Int) -> Double { Double(rep.colorAt(x: x, y: y)?.alphaComponent ?? 1) }
        #expect(dark(n / 2, n / 2) == 0 && dark(n / 2, reach + 4) == 0 && dark(n / 2, n - reach - 4) == 0)
        #expect(dark(n / 2, n - reach + 3) > dark(n / 2, reach - 4), "it falls downward")
        for (x, y) in [(0, n / 2), (n - 1, n / 2), (n / 2, 0), (n / 2, n - 1), (0, 0), (n - 1, n - 1)] { #expect(dark(x, y) < 0.012, "cut off at \(x), \(y): \(dark(x, y))") }
    }
}

/// Needs the app's model, so it is part of `WholeApp`: without the read-only mode and a home folder of its own it is skipped.
extension WholeApp {
    /// The end of the History page asks the disk. A reading leaves it alone; what it shows still changes it.
    @Test func theStorageOfTheHistoryChangesOnlyWithWhatItShows() {
        let m = AppModel(); m.stopMonitoring()
        func part(_ minutes: Int = 5, _ days: Int = 7, _ note: String? = nil, _ asking: Bool = false) -> HistoryStorageSection { .init(minutes: minutes, days: days, note: note, asking: asking, model: m) }
        #expect(part() == part())
        for other in [part(6), part(5, 30), part(5, 7, "Saved a.csv."), part(5, 7, nil, true)] { #expect(part() != other) }
    }
}
