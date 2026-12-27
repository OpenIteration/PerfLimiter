// HistoryStorage.swift: how much history is kept and for how long, the exports and Delete.
import SwiftUI
import PerfLimiterCore

/// The end of the History page. It is worked out again when one of the figures below changes, and not with every reading:
/// this part alone, with the size of the files asked from the disk, was a quarter of what the open page cost.
struct HistoryStorageSection: View, Equatable {
    let minutes: Int, days: Int
    let note: String?
    let asking: Bool
    /// Not observed: only asked and told.
    let model: AppModel
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.minutes == b.minutes && a.days == b.days && a.note == b.note && a.asking == b.asking && a.model === b.model
    }

    var body: some View {
        Section {
            Picker("Keep history for", selection: Binding(get: { days }, set: { model.setHistoryRetention($0) })) {
                Text("1 day").tag(1); Text("7 days").tag(7); Text("30 days").tag(30)
            }
            .spot(.historyLength)
            Text(model.historyStorageLine + ". Kept on this Mac only. It holds measurements and PerfLimiter's own notes — no app names, window titles, addresses or identifiers.")
                .scaledFont(.caption).foregroundStyle(Ink.muted)
            HStack {
                HStack { Button("Export CSV…") { model.exportHistory() }; Button("Export JSON…") { model.exportHistoryJSON() } }.spot(.historyExport)
                Button("Delete history…", role: .destructive) { model.confirmPurgeHistory = true }.spot(.historyDelete)
                if let note { Text(note).scaledFont(.caption).foregroundStyle(Ink.muted) }
            }
            .controlSize(.small)
            .confirmationDialog("Delete all recorded history?", isPresented: Binding(get: { asking }, set: { model.confirmPurgeHistory = $0 })) {
                Button("Delete history", role: .destructive) { model.purgeHistory() }
            } message: { Text("This removes the recorded measurements, notes and the battery-health trend from this Mac. It cannot be undone. Your settings stay.") }
        } header: { Text("Storage") }
    }
}
