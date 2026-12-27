// ChargingViews.swift: what affects charging, each thing under its own name.
import SwiftUI
import PerfLimiterCore

struct ChargingFeaturesSection: View {
    var features: [ChargingFeature]
    var openBatterySettings: () -> Void
    var body: some View {
        Section {
            ForEach(features, id: \.name) { f in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(f.name)
                        Spacer()
                        Text(f.label).help("From \(f.by)").scaledFont(.caption2).padding(.horizontal, 5).padding(.vertical, 1).background(.quaternary, in: Capsule())
                    }
                    Text(f.detail).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            HStack {
                Button("Open Battery Settings", action: openBatterySettings)
                if let u = URL(string: AppleChargeLimit.helpURL) { Link("Apple’s explanation", destination: u) }
            }
            .controlSize(.small)
            Text(ChargingFeature.unreadable).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        } header: { Text("What affects charging") }
    }
}
