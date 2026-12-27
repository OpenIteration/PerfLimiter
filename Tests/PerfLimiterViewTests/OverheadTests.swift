// What measuring found to be expensive must not come back unseen.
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
        let picture = try #require(PlateShadow.paint(.init(kind, CGSize(width: 300, height: 200)))), cg = try #require(picture.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: cg), n = rep.pixelsWide, reach = Int(kind.reach * 2)
        func dark(_ x: Int, _ y: Int) -> Double { Double(rep.colorAt(x: x, y: y)?.alphaComponent ?? 1) }
        #expect(dark(n / 2, n / 2) == 0 && dark(n / 2, reach + 4) == 0 && dark(n / 2, n - reach - 4) == 0)
        #expect(dark(n / 2, n - reach + 3) > dark(n / 2, reach - 4), "it falls downward")
        for (x, y) in [(0, n / 2), (n - 1, n / 2), (n / 2, 0), (n / 2, n - 1), (0, 0), (n - 1, n - 1)] { #expect(dark(x, y) < 0.012, "cut off at \(x), \(y): \(dark(x, y))") }
        // Nothing of the card that throws it: that would be a dark line on the corners.
        let darkest = (0..<n * n).map { dark($0 % n, $0 / n) }.max() ?? 1
        #expect(darkest > 0.02 && darkest <= kind.cast.strength + 0.004, "\(darkest)")
    }
    /// Toward the card it only gets darker. A second outline beside a low card would break that.
    @Test(arguments: [18, 30, 39, 40, 60] as [CGFloat], [true, false]) func aLowCardHasOneOutline(height: CGFloat, dark: Bool) throws {
        let host = NSHostingView(rootView: PlateSurface().frame(width: 90, height: height).padding(40).background(.white).environment(\.colorScheme, dark ? .dark : .light))
        host.frame = NSRect(x: 0, y: 0, width: 170, height: height + 80); host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds)); host.cacheDisplay(in: host.bounds, to: rep)
        let fine = Double(rep.pixelsHigh) / Double(height + 80), x = rep.pixelsWide / 2, edge = Int(40 * fine)
        func light(_ y: Int) -> Double { Double(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.redComponent ?? 0) }
        for rows in [Array(0..<edge - 1), Array((rep.pixelsHigh - edge + 1..<rep.pixelsHigh).reversed())] {
            let seen = rows.map(light)
            #expect(zip(seen, seen.dropFirst()).allSatisfy { $1 <= $0 + 0.006 }, "\(seen)")
            #expect(seen[0] > 0.99)
        }
        #expect(light(rep.pixelsHigh - edge + 1) < 0.99, "there is a shadow")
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
