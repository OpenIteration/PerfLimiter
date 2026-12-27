// Consent.swift — the three controls that use interfaces Apple does not document stay off until
// each has been allowed once. Giving a control back to macOS is never held up.
import Foundation

public enum ExperimentalControl: String, CaseIterable, Sendable {
    case gpuPower, fans, gpuMemory

    public var title: String {
        switch self { case .gpuPower: return "GPU limit"; case .fans: return "Fan speed"; case .gpuMemory: return "GPU memory size" }
    }
    public static let tested = "Tried on one Mac only: a MacBook Pro Mac16,5 (M4 Max) with macOS 27.3. Other models and macOS versions are untested."
    public var risks: String {
        switch self {
        case .gpuPower: return "It sets a power target in the GPU driver that Apple does not document. It applies to every app; drawing can stutter, and a macOS update can change or remove it."
        case .fans: return "It writes to the fan controller through keys Apple does not document. A low fixed speed lets the Mac run warmer than macOS would; PerfLimiter hands the fans back when the chip gets very hot."
        case .gpuMemory: return "It changes a macOS setting that is not documented for apps. A large size can leave too little for macOS and your apps, which can make the Mac freeze or restart."
        }
    }
    public var recovery: String {
        switch self {
        case .gpuPower: return "Back to normal: move the slider to 100 %, switch limits off, or use Restore everything."
        case .fans: return "Back to normal: choose Auto, quit PerfLimiter, or use Restore everything."
        case .gpuMemory: return "Back to normal: choose Auto or use Restore everything; a restart of the Mac also resets it."
        }
    }
}

public struct ExperimentalConsent: Equatable, Sendable {
    public private(set) var allowed: Set<ExperimentalControl>
    /// `saved` = what was stored; nil on a clean install, where nothing is allowed.
    public init(saved: [String]? = nil) { allowed = Set((saved ?? []).compactMap(ExperimentalControl.init)) }
    public var saved: [String] { allowed.map(\.rawValue).sorted() }
    public func allows(_ c: ExperimentalControl) -> Bool { allowed.contains(c) }
    public mutating func allow(_ c: ExperimentalControl) { allowed.insert(c) }

    /// The GPU level that may be asked for: no limit until the GPU limit was allowed.
    public func gpuLevel(_ wanted: Int) -> Int { allows(.gpuPower) ? wanted : 100 }

    /// May this request go on? A request that hands the control back to macOS always may.
    public func permits(_ c: ExperimentalControl, handingBack: Bool) -> Bool { handingBack || allows(c) }

    /// Someone who used a control before this question existed is not asked again for it.
    /// `optimizeGPU`: the GPU limit was ticked for Optimize, which was the approval until 2.5.0.
    public mutating func keepInUse(gpuLevel: Int, optimizeGPU: Bool = false, fansFixed: Bool, gpuMemorySet: Bool) {
        if gpuLevel < 100 || optimizeGPU { allowed.insert(.gpuPower) }
        if fansFixed { allowed.insert(.fans) }
        if gpuMemorySet { allowed.insert(.gpuMemory) }
    }
}
