// MemoryBreakdown.swift — where the memory in use goes, worked out the way Activity Monitor
// describes it. Read only while the Monitor page draws.
import Foundation
import PerfLimiterCore

struct MemoryBreakdown: Equatable {
    /// Gigabytes of 1024³ bytes.
    var app = 0.0, wired = 0.0, compressed = 0.0, cached = 0.0, rest = 0.0
    /// The same sum as "used" in the memory graph.
    var used: Double { app + wired + compressed }
    /// What a program could still get: unused memory, and cached files that macOS gives up at once.
    var available: Double { cached + rest }
    /// The paging counters at the same moment; nil for a made-up breakdown.
    var counters: PageCounters?

    /// The apps holding the most memory, largest first.
    static func top(_ apps: [(name: String, bytes: UInt64?)], count: Int = 3) -> [(name: String, bytes: UInt64)] {
        apps.compactMap { a in a.bytes.map { (a.name, $0) } }.sorted { $0.1 > $1.1 }.prefix(count).map { (name: $0.0, bytes: $0.1) }
    }

    init(internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64, compressorPages: UInt64, externalPages: UInt64, pageSize: UInt64, totalBytes: UInt64) {
        func gb(_ pages: UInt64) -> Double { Double(pages) * Double(pageSize) / 1_073_741_824 }
        // "Purgeable" is app memory macOS may drop at any time: counted with the cached files.
        app = gb(internalPages > purgeablePages ? internalPages - purgeablePages : 0)
        wired = gb(wiredPages)
        compressed = gb(compressorPages)
        cached = gb(externalPages + purgeablePages)
        rest = max(0, Double(totalBytes) / 1_073_741_824 - used - cached)
    }

    static func read() -> MemoryBreakdown? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        var page = vm_size_t()
        guard host_page_size(mach_host_self(), &page) == KERN_SUCCESS else { return nil }
        var out = MemoryBreakdown(internalPages: UInt64(vm.internal_page_count), purgeablePages: UInt64(vm.purgeable_count), wiredPages: UInt64(vm.wire_count),
                               compressorPages: UInt64(vm.compressor_page_count), externalPages: UInt64(vm.external_page_count),
                               pageSize: UInt64(page), totalBytes: ProcessInfo.processInfo.physicalMemory)
        out.counters = PageCounters(pageIns: vm.pageins, pageOuts: vm.pageouts, swapIns: vm.swapins, swapOuts: vm.swapouts,
                                    pageSize: UInt64(page), time: ProcessInfo.processInfo.systemUptime)
        return out
    }
}
