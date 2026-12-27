// ModelLook.swift — the picture beside "Does my model fit?": a glass orb with one, three or seven blocks.
//
// It shows the class of the size chosen on the slider, never a reading: whether the model fits is said in words below. A
// chosen file has no orb: its size on disk is known, but not how many parameters that is (16 bits for each, or 4). The pictures are drawn by art/orbs.py and turn to the pointer like the fan (FanLook.swift).
import SwiftUI
import AppKit

enum ModelOrb: String, CaseIterable {
    case small, medium, large
    /// Up to 10 and up to 40 billion parameters, and everything above.
    static func of(billions: Double) -> ModelOrb { billions <= 10 ? .small : billions <= 40 ? .medium : .large }
    static func shown(billions: Double, fromFile: Bool) -> ModelOrb? { fromFile ? nil : of(billions: billions) }
    @MainActor static let strips: [ModelOrb: NSImage] = strips(in: Bundle.main.resourceURL?.appendingPathComponent("look"))
    @MainActor static func strips(in folder: URL?) -> [ModelOrb: NSImage] {
        guard let folder else { return [:] }
        return Dictionary(uniqueKeysWithValues: allCases.compactMap { o in FanArt.load(folder.appendingPathComponent("orb-\(o.rawValue).webp")).map { (o, $0) } })
    }
}

private struct OrbStripsKey: EnvironmentKey { static let defaultValue: [ModelOrb: NSImage]? = nil }
extension EnvironmentValues {
    /// For tests, which run outside of the app and its resources.
    var orbStrips: [ModelOrb: NSImage]? {
        get { self[OrbStripsKey.self] }
        set { self[OrbStripsKey.self] = newValue }
    }
}

/// Without a size that is known there is no picture.
struct ModelHeading: View {
    let size: ModelOrb?
    @Environment(\.orbStrips) private var given
    var body: some View { PictureHeading(title: "Does my model fit?", strip: size.flatMap { (given ?? ModelOrb.strips)[$0] }) }
}
