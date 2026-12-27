// QuickBudgetViews.swift: "at most one core for a while", from one app's page or for several apps.
import SwiftUI
import PerfLimiterCore

extension AppsModel {
    func quickChoice(_ i: AppListItem) -> QuickBudget.Choice {
        .init(key: i.id.description, name: i.name, usingCores: i.cores, protected: i.lock, hasBudget: managed[i.id]?.rule != nil)
    }
}

private struct OneApp: View {
    @ObservedObject var apps: AppsModel
    let item: AppListItem
    @StateObject private var asking = Asking()
    final class Asking: ObservableObject { @Published var open = false }

    var body: some View {
        if QuickBudget.refusal(apps.quickChoice(item), helperCanBudget: apps.helperCanBudget) == nil {
            Button("At most one core for a while…") { asking.open = true }
                .controlSize(.small)
                .confirmationDialog("Give \(item.name) a temporary CPU budget?", isPresented: $asking.open) {
                    ForEach(QuickBudget.lengths, id: \.seconds) { l in Button("One core for \(l.title)") { apps.quickBudget(item.id, seconds: l.seconds) } }
                } message: { Text(QuickBudget.honest) }
        }
    }
}

/// The button on one app's page.
struct QuickBudgetRow: View {
    let apps: AppsModel, item: AppListItem
    var body: some View { OneApp(apps: apps, item: item) }
}

/// The button under the list, and its sheet: tick apps, read what would change, apply.
struct SeveralBudgetsButton: View {
    @ObservedObject var apps: AppsModel
    @StateObject private var sheet = Sheet()
    final class Sheet: ObservableObject {
        @Published var open = false
        @Published var chosen = Set<String>()
        @Published var seconds = QuickBudget.lengths[0].seconds
    }

    var body: some View {
        Button("Budget several apps…") { sheet.chosen = []; sheet.open = true }
            .controlSize(.small).disabled(!apps.helperCanBudget)
            .sheet(isPresented: $sheet.open) { picker }
    }

    private var picker: some View {
        let items = apps.windowOrder.compactMap { apps.item($0) }.filter { $0.lock == nil && apps.managed[$0.id]?.rule == nil }
        let choices = items.map { apps.quickChoice($0) }
        let rows = QuickBudget.preview(choices, chosen: sheet.chosen, helperCanBudget: apps.helperCanBudget, budgetsInUse: apps.budgetCount)
        return VStack(alignment: .leading, spacing: 8) {
            Text("At most one core each, for a while").scaledFont(.headline)
            List(choices, id: \.key) { c in
                Toggle(c.name, isOn: Binding(get: { sheet.chosen.contains(c.key) }, set: { if $0 { sheet.chosen.insert(c.key) } else { sheet.chosen.remove(c.key) } }))
            }
            .frame(minHeight: 160)
            ForEach(rows, id: \.key) { Text($0.text).scaledFont(.caption).fixedSize(horizontal: false, vertical: true) }
            Picker("For", selection: $sheet.seconds) { ForEach(QuickBudget.lengths, id: \.seconds) { Text($0.title).tag($0.seconds) } }.fixedSize()
            Text(QuickBudget.honest).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { sheet.open = false }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    let apply = Set(rows.filter(\.applies).map(\.key))
                    for i in items where apply.contains(i.id.description) { apps.quickBudget(i.id, seconds: sheet.seconds) }
                    sheet.open = false
                }
                .disabled(!rows.contains(where: \.applies))
            }
        }
        .padding().frame(width: 420, height: 520)
    }
}
