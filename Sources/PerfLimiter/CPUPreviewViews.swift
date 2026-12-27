// CPUPreviewViews.swift — what the CPU level will ask for, shown before and while limits are on.
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared

extension AppModel {
    var cpuPreview: CPULevelPreview {
        CPULevelPreview(rule: config.cpuRule(level: config.effectiveCPU),
                        cores: ProcessInfo.processInfo.activeProcessorCount,      // what the helper shares out
                        lowPowerAvailable: mechanism("cpu.lpm")?.available, sustained: config.wantsOverclock)
    }
    var gpuPreview: GPULevelPreview {
        GPULevelPreview(level: config.effectiveGPU, referenceWatts: config.gpuReferenceWatts, floorWatts: config.gpuFloorWatts,
                        supported: chip.hasGPUPowerCap, sustained: config.wantsOverclock)
    }
}

/// Under the CPU slider: Low Power Mode and background priority, each with its threshold, and what
/// the GPU slider will ask for.
struct CPUPreviewRows: View {
    var preview: CPULevelPreview
    var limitsOn: Bool
    var gpu: GPULevelPreview?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(limitsOn ? "At this level:" : "When limits are on:")
                .scaledFont(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.muted)
            row("leaf", preview.lowPower, CPULevelPreview.lowPowerExplanation)
            row("tortoise", preview.background, CPULevelPreview.backgroundExplanation)
            if let gpu { row("square.stack.3d.up", gpu.text, GPULevelPreview.explanation) }
        }
    }

    private func row(_ symbol: String, _ text: String, _ help: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol).scaledFont(.system(size: 9)).signColumn()
            Text(text).scaledFont(.system(size: 10)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Ink.muted)
        .help(help)
        .accessibilityElement(children: .combine)
    }
}
