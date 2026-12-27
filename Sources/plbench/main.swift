// plbench — CPU and GPU stress load with a live throughput readout.
//   plbench cpu [threads] [seconds]   floating-point spin on N threads (default: all cores)
//   plbench gpu [seconds]             Metal FP32 matrix-multiply burn
//   plbench both [seconds]
//   plbench compile [seconds]         compiles the same generated C files again and again
//   plbench render [seconds]          draws and encodes video frames (Core Image and H.264)
//   plbench compile-sources <folder>  only writes the C files of "compile", to check them
// Prints one line per second so you can watch the effect of a limit.
//
// --own-session: run without a controlling terminal. PerfLimiter never pauses a command that a
// shell is waiting on, so a CPU limit measured on one would show background priority only.
import Foundation
import Metal

setvbuf(stdout, nil, _IOLBF, 0)
var args = CommandLine.arguments
if args.contains("--own-session") {
    args.removeAll { $0 == "--own-session" }
    if setsid() < 0 { FileHandle.standardError.write(Data("plbench: still on the terminal (started as the head of its group)\n".utf8)) }
}
let mode = args.count > 1 ? args[1] : "both"
let ncpu = ProcessInfo.processInfo.activeProcessorCount

final class Counter: @unchecked Sendable {
    var cpuOps = [UInt64](repeating: 0, count: 256)
    var sink = [Double](repeating: 0, count: 256)
    var gpuFlops: Double = 0
    let lock = NSLock()
}
let counter = Counter()

func startCPU(threads: Int) {
    for t in 0..<min(threads, 256) {
        let th = Thread {
            var x: Double = 1.0001, ops: UInt64 = 0
            while true {
                for _ in 0..<100_000 { x = x * 1.0000001 + 0.0000001; if x > 2 { x = 1.0001 } }
                ops &+= 100_000
                counter.cpuOps[t] = ops
                counter.sink[t] = x
            }
        }
        th.qualityOfService = .userInitiated
        th.start()
    }
}

func startGPU() {
    guard let dev = MTLCreateSystemDefaultDevice() else { print("no Metal device"); return }
    let src = """
    #include <metal_stdlib>
    using namespace metal;
    kernel void mm(device const float *A [[buffer(0)]], device const float *B [[buffer(1)]],
                   device float *C [[buffer(2)]], constant uint &N [[buffer(3)]],
                   uint2 g [[thread_position_in_grid]], uint2 l [[thread_position_in_threadgroup]]) {
      uint r = g.y, c = g.x;
      threadgroup float As[16][16], Bs[16][16];
      float a = 0;
      for (uint t = 0; t < N / 16; t++) {
        As[l.y][l.x] = A[r * N + t * 16 + l.x];
        Bs[l.y][l.x] = B[(t * 16 + l.y) * N + c];
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint i = 0; i < 16; i++) a = fma(As[l.y][i], Bs[i][l.x], a);
        threadgroup_barrier(mem_flags::mem_threadgroup);
      }
      C[r * N + c] = a;
    }
    """
    let lib = try! dev.makeLibrary(source: src, options: nil)
    let pso = try! dev.makeComputePipelineState(function: lib.makeFunction(name: "mm")!)
    let q = dev.makeCommandQueue()!
    var n: UInt32 = 2048
    let bytes = Int(n) * Int(n) * 4
    let A = dev.makeBuffer(length: bytes, options: .storageModeShared)!
    let B = dev.makeBuffer(length: bytes, options: .storageModeShared)!
    let C = dev.makeBuffer(length: bytes, options: .storageModeShared)!
    let flop = 2.0 * Double(n) * Double(n) * Double(n)
    Thread {
        while true {
            let cb = q.makeCommandBuffer()!
            for _ in 0..<4 {
                let e = cb.makeComputeCommandEncoder()!
                e.setComputePipelineState(pso)
                e.setBuffer(A, offset: 0, index: 0); e.setBuffer(B, offset: 0, index: 1); e.setBuffer(C, offset: 0, index: 2)
                e.setBytes(&n, length: 4, index: 3)
                e.dispatchThreads(MTLSize(width: Int(n), height: Int(n), depth: 1),
                                  threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
                e.endEncoding()
            }
            cb.commit(); cb.waitUntilCompleted()
            counter.lock.lock(); counter.gpuFlops += 4 * flop; counter.lock.unlock()
        }
    }.start()
}

var seconds = 30.0
/// Set for the workloads that count pieces of work instead of operations.
var pieces: (label: String, unit: String, done: () -> Int, stop: () -> Void)?
switch mode {
case "compile-sources":
    guard args.count > 2 else { print("give a folder"); exit(2) }
    do { for f in try CompileWorkload.writeSources(into: URL(fileURLWithPath: args[2])) { print(f.path) } } catch { print("\(error)"); exit(1) }
    exit(0)
case "compile":
    if args.count > 2 { seconds = Double(args[2]) ?? 30 }
    do {
        let work = try CompileWorkload(jobs: ncpu)
        work.start()
        pieces = ("compile", "files/s", { work.done }, { work.stop() })
    } catch { print("\(error)"); exit(1) }
case "render":
    if args.count > 2 { seconds = Double(args[2]) ?? 30 }
    do {
        let work = try RenderWorkload()
        work.start()
        pieces = ("render", "frames/s", { work.done }, { work.stop() })
    } catch { print("\(error)"); exit(1) }
case "cpu":
    let th = args.count > 2 ? Int(args[2]) ?? ncpu : ncpu
    if args.count > 3 { seconds = Double(args[3]) ?? 30 }
    startCPU(threads: th)
case "gpu":
    if args.count > 2 { seconds = Double(args[2]) ?? 30 }
    startGPU()
default:
    if args.count > 2 { seconds = Double(args[2]) ?? 30 }
    startCPU(threads: ncpu); startGPU()
}

// Ended early: the compilers are stopped and the temporary files removed.
var ended: DispatchSourceSignal?
if let pieces {
    signal(SIGTERM, SIG_IGN)
    ended = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
    ended?.setEventHandler { pieces.stop(); exit(0) }
    ended?.resume()
}

var lastCPU: UInt64 = 0, lastGPU: Double = 0, lastPieces = 0
let start = Date()
while Date().timeIntervalSince(start) < seconds {
    Thread.sleep(forTimeInterval: 1)
    let cpu = counter.cpuOps.reduce(0, &+)
    counter.lock.lock(); let gpu = counter.gpuFlops; counter.lock.unlock()
    let t = Int(Date().timeIntervalSince(start).rounded())
    if let pieces {
        let n = pieces.done()
        print(String(format: "t=%3ds  %@=%7.1f %@", t, pieces.label, Double(n - lastPieces), pieces.unit))
        lastPieces = n
        continue
    }
    print(String(format: "t=%3ds  cpu=%7.1f Mops/s  gpu=%7.1f GFLOP/s", t,
                 Double(cpu &- lastCPU) / 1e6, (gpu - lastGPU) / 1e9))
    lastCPU = cpu; lastGPU = gpu
}
pieces?.stop()
exit(0)
