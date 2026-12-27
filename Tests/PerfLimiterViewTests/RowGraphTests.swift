// The row graph drawn into an image in memory. No window is opened.
import Testing
import SwiftUI
@testable import PerfLimiter

@MainActor @Suite struct RowGraphPicture {
    private func painted(_ values: [Double]) throws -> (all: Int, left: Int) {
        // Laid on white, so a view that draws nothing cannot hand back what an earlier picture left behind.
        let r = ImageRenderer(content: CPUSpark(values: values).background(Color.white).environment(\.colorScheme, .light))
        let image = try #require(r.cgImage)
        #expect(image.width == 36 && image.height == 12)
        var bytes = [UInt8](repeating: 0, count: 36 * 12 * 4)
        try bytes.withUnsafeMutableBytes { raw in
            let ctx = try #require(CGContext(data: raw.baseAddress, width: 36, height: 12, bitsPerComponent: 8, bytesPerRow: 36 * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: 36, height: 12))
        }
        let coloured = (0..<36 * 12).filter { bytes[$0 * 4] < 245 || bytes[$0 * 4 + 1] < 245 || bytes[$0 * 4 + 2] < 245 }
        return (coloured.count, coloured.filter { $0 % 36 < 18 }.count)
    }
    @Test func itDrawsTheReadingsAndNothingWithoutThem() throws {
        let none = try painted([]), one = try painted([2])
        #expect(none.all == 0 && one.all == 0)
        let few = try painted([0.2, 0.9, 0.4, 1.5, 0.3]), minute = try painted((0..<60).map { 0.5 + 0.4 * sin(Double($0)) })
        #expect(few.all > 20 && few.left == 0)                   // a few seconds fill only the right-hand end
        #expect(minute.all > few.all && minute.left > 20)
    }
}
