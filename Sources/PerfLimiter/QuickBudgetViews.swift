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
            .sheet(isPresented: $sheet.open) { BudgetPicker(apps: apps, sheet: sheet) }
    }
}

struct BudgetPicker: View {
    @ObservedObject var apps: AppsModel
    @ObservedObject var sheet: SeveralBudgetsButton.Sheet

    /// Every app that could have one, whatever the list behind shows. By name, so that no row moves under the pointer.
    static func offered(_ items: [AppListItem], hasBudget: (AppListItem) -> Bool) -> [AppListItem] {
        items.filter { !$0.background && $0.lock == nil && !hasBudget($0) }.sorted { a, b in
            let n = a.name.localizedStandardCompare(b.name)
            return n == .orderedSame ? a.id.pid < b.id.pid : n == .orderedAscending
        }
    }

    var body: some View {
        let items = Self.offered(apps.items) { apps.managed[$0.id]?.rule != nil }
        let choices = items.map { apps.quickChoice($0) }
        let rows = QuickBudget.preview(choices, chosen: sheet.chosen, helperCanBudget: apps.helperCanBudget, budgetsInUse: apps.budgetCount)
        BudgetForm(choices: choices, rows: rows, chosen: $sheet.chosen, seconds: $sheet.seconds, cancel: { sheet.open = false }) {
            let apply = Set(rows.filter(\.applies).map(\.key))
            for i in items where apply.contains(i.id.description) { apps.quickBudget(i.id, seconds: sheet.seconds) }
            sheet.open = false
        }
    }
}

/// What the sheet looks like. It knows no app model, so a test can draw it.
struct BudgetForm: View {
    let choices: [QuickBudget.Choice], rows: [QuickBudget.Row]
    @Binding var chosen: Set<String>
    @Binding var seconds: Double
    let cancel: () -> Void, apply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("At most one core each, for a while").scaledFont(.headline).fixedSize(horizontal: false, vertical: true)
            if choices.isEmpty { nothing } else {
                list
                // Many ticked apps or large text scroll here; the buttons below stay in the sheet.
                ViewThatFits(in: .vertical) { words; ScrollView { words }.scrollIndicators(.visible).frame(height: 160) }
            }
            Picker("For", selection: $seconds) { ForEach(QuickBudget.lengths, id: \.seconds) { Text($0.title).tag($0.seconds) } }.fixedSize()
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Apply", action: apply).disabled(!rows.contains(where: \.applies))
            }
        }
        .padding().frame(width: 420, height: 520)
    }

    @ViewBuilder private var nothing: some View {
        Text("No running app can be given a budget now. Those that have one are under Managed.")
            .scaledFont(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
    }
    private var list: some View {
        List(choices, id: \.key) { c in
            Toggle(c.name, isOn: Binding(get: { chosen.contains(c.key) }, set: { if $0 { chosen.insert(c.key) } else { chosen.remove(c.key) } }))
        }
        .frame(minHeight: 160)
    }
    /// The warning and the apps left out come first: they are what must be seen when this scrolls.
    private var words: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(QuickBudget.honest).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            lines(rows.filter { !$0.applies })
            lines(rows.filter(\.applies))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func lines(_ some: [QuickBudget.Row]) -> some View {
        ForEach(some, id: \.key) { Text($0.text).scaledFont(.caption).fixedSize(horizontal: false, vertical: true) }
    }
}
