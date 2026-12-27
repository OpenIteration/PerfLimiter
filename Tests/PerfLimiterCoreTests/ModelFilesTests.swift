import Testing
import Foundation
@testable import PerfLimiterCore

@Suite struct ModelFilesTests {
    private func folder(_ files: [String: Int]) throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory() + "plmodel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, size) in files { try Data(count: size).write(to: dir.appendingPathComponent(name)) }
        return dir
    }
    @Test func onePartMeansTheWholeModel() throws {
        let dir = try folder(Dictionary(uniqueKeysWithValues: (1...3).map { ("m-0000\($0)-of-00003.gguf", 100 * $0) } + [("other.gguf", 7)]))
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(ModelFiles.measure(dir.appendingPathComponent("m-00002-of-00003.gguf")) == .init(bytes: 600, missing: 0))
        #expect(ModelFiles.measure(dir.appendingPathComponent("other.gguf")) == .init(bytes: 7, missing: 0))
        #expect(ModelFiles.measure(dir) == .init(bytes: 607, missing: 0))
    }
    @Test func aMissingPartIsSaid() throws {
        let dir = try folder(["model-00001-of-00003.safetensors": 10, "config.json": 5])
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(ModelFiles.measure(dir.appendingPathComponent("model-00001-of-00003.safetensors")).missing == 2)
        #expect(ModelFiles.measure(dir).missing == 2)
    }
    @Test func aLinkToAFolderIsThatFolderAndNothingIsNotASplitModel() throws {
        let dir = try folder(["a.gguf": 9])
        let link = URL(fileURLWithPath: dir.path + "-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir)
        defer { try? FileManager.default.removeItem(at: link); try? FileManager.default.removeItem(at: dir) }
        #expect(ModelFiles.measure(link) == .init(bytes: 9, missing: 0))
        #expect(ModelFiles.measure(dir.appendingPathComponent("gone.gguf")) == .init(bytes: 0, missing: 0))
    }
    @Test func otherNamesAreNotParts() {
        for n in ["model.gguf", "best-of-five.gguf", "m-1-of-00003.gguf", "m-00001-of-00003.json", "-of-.bin"] { #expect(ModelFiles.parts(of: n) == nil, "\(n)") }
    }
}
