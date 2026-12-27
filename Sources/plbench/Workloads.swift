// Workloads.swift: two fixed pieces of everyday work, so that a limit can be compared on them.
// Everything is generated here: no file of the person is read and nothing leaves the Mac.
import Foundation
import AVFoundation
import CoreImage
import Metal

struct WorkloadError: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

/// Compiles the same C files with `clang -O2`, `jobs` at a time, for as long as asked.
final class CompileWorkload: @unchecked Sendable {
    static let files = 32
    static let functionsPerFile = 220

    /// The same text on every Mac and in every run.
    static func source(_ file: Int) -> String {
        var out = "#include <stdint.h>\n"
        for f in 0..<functionsPerFile {
            let a = (file * 31 + f * 17) % 97 + 3, b = (file * 7 + f * 13) % 89 + 5
            out += """

            uint64_t work_\(file)_\(f)(const uint32_t *in, uint32_t *out, int n) {
                uint64_t total = \(a)u;
                for (int i = 0; i < n; i++) {
                    uint32_t v = in[i] * \(a)u + \(b)u;
                    switch (v % 7) {
                    case 0: v ^= v >> \(a % 13 + 1); break;
                    case 1: v += v << \(b % 11 + 1); break;
                    case 2: v = (v >> 3) | (v << 29); break;
                    default: v -= (uint32_t)i * \(b)u; break;
                    }
                    out[i] = v;
                    total += v;
                }
                return total;
            }

            """
        }
        return out
    }

    static func writeSources(into folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try (0..<files).map { i in
            let url = folder.appendingPathComponent("unit\(i).c")
            try source(i).write(to: url, atomically: true, encoding: .utf8)
            return url
        }
    }

    private let jobs: Int
    private let folder: URL
    private let sources: [URL]
    private let clang: String
    private let lock = NSLock()
    private var next = 0, finished = 0, stopped = false
    private var running: [Process] = []
    private let group = DispatchGroup()

    var done: Int { lock.lock(); defer { lock.unlock() }; return finished }

    init(jobs: Int) throws {
        self.jobs = max(jobs, 1)
        // Found once: going through xcrun for every file would be part of what is timed.
        let find = Process(), pipe = Pipe()
        find.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun"); find.arguments = ["-f", "clang"]; find.standardOutput = pipe
        try find.run()
        let said = pipe.fileHandleForReading.readDataToEndOfFile()
        find.waitUntilExit()
        clang = String(decoding: said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard find.terminationStatus == 0, !clang.isEmpty else { throw WorkloadError("No clang: install the Command Line Tools.") }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("plbench-compile-\(getpid())")
        sources = try Self.writeSources(into: folder)
    }

    func start() {
        for slot in 0..<jobs {
            DispatchQueue.global(qos: .userInitiated).async(group: group) { [self] in
                while true {
                    lock.lock()
                    if stopped { lock.unlock(); return }
                    let source = sources[next % sources.count]; next += 1
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: clang)
                    p.arguments = ["-O2", "-c", source.path, "-o", folder.appendingPathComponent("job\(slot).o").path]
                    do { try p.run() } catch { lock.unlock(); print("clang did not start: \(error)"); return }
                    running.append(p)
                    lock.unlock()
                    p.waitUntilExit()
                    lock.lock()
                    running.removeAll { $0 === p }
                    if p.terminationStatus == 0 && !stopped { finished += 1 }
                    lock.unlock()
                }
            }
        }
    }

    func stop() {
        lock.lock(); stopped = true; running.forEach { $0.terminate() }; lock.unlock()
        group.wait()
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Draws 1080p frames with Core Image on the GPU and encodes them as H.264 into a temporary file,
/// which is replaced every 600 frames and removed at the end.
final class RenderWorkload: @unchecked Sendable {
    private static let width = 1920, height = 1080, framesPerFile = 600
    private let context: CIContext
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("plbench-render-\(getpid()).mov")
    private let lock = NSLock()
    private var finished = 0, stopped = false
    private let group = DispatchGroup()

    var done: Int { lock.lock(); defer { lock.unlock() }; return finished }
    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw WorkloadError("No Metal device.") }
        context = CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
    }

    /// Frame `n`: the same picture on every Mac.
    private static func frame(_ n: Int) -> CIImage {
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let checker = CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputCenter": CIVector(x: CGFloat(n % 160), y: CGFloat(n % 90)), "inputWidth": 80,
            "inputColor0": CIColor(red: 0.1, green: 0.3, blue: 0.7), "inputColor1": CIColor(red: 0.9, green: 0.6, blue: 0.2)])!.outputImage!
        return checker
            .applyingFilter("CITwirlDistortion", parameters: ["inputCenter": CIVector(x: 960, y: 540), "inputRadius": 700, "inputAngle": Double(n % 360) / 57.3])
            .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": 12])
            .applyingFilter("CIHueAdjust", parameters: ["inputAngle": Double(n) / 30])
            .cropped(to: bounds)
    }

    func start() {
        DispatchQueue.global(qos: .userInitiated).async(group: group) { [self] in
            do { while !isStopped { try writeOneFile() } } catch { print("render stopped: \(error)") }
        }
    }

    private func writeOneFile() throws {
        try? FileManager.default.removeItem(at: file)
        let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Self.width, AVVideoHeightKey: Self.height])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Self.width, kCVPixelBufferHeightKey as String: Self.height,
            kCVPixelBufferMetalCompatibilityKey as String: true])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? WorkloadError("The video writer did not start.") }
        writer.startSession(atSourceTime: .zero)
        var n = 0
        while n < Self.framesPerFile, !isStopped, writer.status == .writing {
            guard input.isReadyForMoreMediaData else { Thread.sleep(forTimeInterval: 0.001); continue }
            try autoreleasepool {
                var buffer: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                      let buffer else { throw WorkloadError("No pixel buffer.") }
                context.render(Self.frame(n), to: buffer)
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 30)) else {
                    throw writer.error ?? WorkloadError("A frame was not accepted.")
                }
            }
            n += 1
            lock.lock(); finished += 1; lock.unlock()
        }
        input.markAsFinished()
        let closed = DispatchSemaphore(value: 0)
        writer.finishWriting { closed.signal() }
        closed.wait()
    }

    func stop() {
        lock.lock(); stopped = true; lock.unlock()
        group.wait()
        try? FileManager.default.removeItem(at: file)
    }
}
