// QuickCardView.swift: what stands on the small card beside a running app.
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared

struct QuickCardView: View {
    @ObservedObject var apps: AppsModel
    @ObservedObject var card: QuickCard
    let id: ProcessIdentity
    /// The room there is on the screen.
    var room = CGSize(width: 900, height: 800)
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let i = apps.item(id) {
            ViewThatFits(in: .vertical) {
                inside(i)
                ScrollView { inside(i) }
            }
            .frame(width: min(320 * model.textSize.scale, room.width))
            .frame(maxHeight: room.height)
            .fixedSize(horizontal: false, vertical: true)
            .appAccessibility(model.textSize)
            .onHover { [card] in card.card(inside: $0) }
            .accessibilityElement(children: .contain).accessibilityLabel("Quick controls for \(i.name)")
            .accessibilityAction(.escape) { card.close() }
        }
    }
    private func inside(_ i: AppListItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                AppIcon(apps: apps, item: i, size: 28)
                Text(i.name).scaledFont(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            QuickCPU(apps: apps, card: card, item: i)
            Divider()
            QuickGPU(apps: apps, card: card, item: i)
            Divider()
            QuickActions(apps: apps, card: card, item: i)
        }
        .padding(14)
    }
}

private struct Pair: View {
    let name: String, value: String
    var strong = false, tag: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).scaledFont(.system(size: 11.5)).foregroundStyle(Ink.muted)
            if let tag {
                Text(tag).scaledFont(.system(size: 9.5, weight: .medium)).foregroundStyle(Ink.muted).padding(.horizontal, 6).padding(.vertical, 1)
                    .overlay(Capsule().strokeBorder(Ink.muted.opacity(0.35), lineWidth: 0.75))
            }
            Spacer(minLength: 8)
            Text(value).scaledFont(.system(size: strong ? 14 : 12, weight: strong ? .bold : .medium, design: .rounded).monospacedDigit()).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
private struct Note: View {
    let text: String
    var color = Ink.muted
    init(_ text: String, _ color: Color = Ink.muted) { self.text = text; self.color = color }
    var body: some View { Text(text).scaledFont(.system(size: 10.5)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }
}

private struct QuickCPU: View {
    @ObservedObject var apps: AppsModel
    @ObservedObject var card: QuickCard
    let item: AppListItem
    @Environment(\.livelyLook) private var lively
    private var n: Int { apps.logicalCPUs }

    var body: some View {
        let budget = card.budget(item.id), block = card.cpuBlock(item), shown = budget ?? Double(n)
        VStack(alignment: .leading, spacing: 6) {
            Pair(name: "CPU now", value: item.cores.map { "\(AppText.cores($0)) · \(AppText.percent($0))" } ?? "—")
            Pair(name: "CPU budget", value: budget.map { AppText.budget($0, .cores, n) } ?? "No limit", strong: true, tag: card.kept(item)?.rawValue)
            if let block { Label(block, systemImage: "lock.fill").scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
            else {
                HStack(spacing: 8) {
                    slider(shown, budget)
                    Stepper("CPU budget of \(item.name), in tenths of a core", value: Binding(get: { shown }, set: { card.choose($0, for: item.id) }), in: 0.1...Double(n), step: 0.1)
                        .labelsHidden().controlSize(.small).accessibilityValue(spoken(budget))
                }
                HStack(alignment: .firstTextBaseline) {
                    state
                    Spacer(minLength: 6)
                    Button("No limit") { card.noLimit(item.id) }.disabled(budget == nil).controlSize(.small).help("Ends the CPU budget of \(item.name) now.")
                }
                Note("100 % is one busy core. An approximate upper limit for this running copy of \(item.name) alone.")
                if let budget, budget < 0.5 || !UserDefaults.standard.bool(forKey: "apps.warned") {
                    Note("Tight budgets may cause stutter, long loads, dropped frames or audio interruptions.", Ink.warning)
                }
            }
        }
    }
    private func spoken(_ b: Double?) -> String { b.map { AppText.allUnits($0, n) } ?? "No limit" }
    @ViewBuilder private func slider(_ shown: Double, _ budget: Double?) -> some View {
        let id = item.id, card = card, n = n
        if lively {
            StarSlider(label: "CPU budget", spoken: spoken(budget), value: QuickCard.place(shown, n), range: 0...1, step: nil, keyStep: 0.05, tint: .budget,
                       keyed: { at, steps in QuickCard.place(min(Double(n), max(0.1, QuickCard.cores(at, n) + steps * 0.1)), n) },
                       onHold: { card.hold($0) }) { card.choose(QuickCard.cores($0, n), for: id) }
        } else {
            Slider(value: Binding(get: { QuickCard.place(shown, n) }, set: { card.choose(QuickCard.cores($0, n), for: id) }), in: 0...1, onEditingChanged: { card.hold($0) })
                .controlSize(.small).tint(Palette.limited).accessibilityLabel("CPU budget").accessibilityValue(spoken(budget))
        }
    }
    @ViewBuilder private var state: some View {
        switch card.state(item.id) {
        case .none: Note("Nothing is limited.")
        case .pending: Note("Applying…")
        case .accepted: Note(apps.managed[item.id]?.status?.secondsLeft.map { "In force. Ends in \(AppText.time($0))." } ?? "In force until \(item.name) quits. It stays when this card closes.")
        case .limitedByMac(let c): Note("In force. The Mac’s own limit is tighter" + (c.map { ": \(AppText.cores($0)) now." } ?? "."), Ink.limited)
        case .failed(let why): Note("Not applied. " + why, Ink.warning)
        }
    }
}

private struct QuickGPU: View {
    @ObservedObject var apps: AppsModel
    @ObservedObject var card: QuickCard
    let item: AppListItem
    @EnvironmentObject var model: AppModel

    var body: some View {
        let block = card.gpuBlock(for: item.id)
        VStack(alignment: .leading, spacing: 6) {
            Pair(name: "GPU activity", value: item.gpu.map { "≈ " + String.localizedStringWithFormat("%.0f", $0) + " ms/s" } ?? "—")
                .help("Estimated GPU time of this app, in milliseconds per second. It is a reading, not a limit.")
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text("GPU power · Entire Mac").scaledFont(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 6)
                    ProfileLink(profiles: model.profiles, card: card, item: item)
                }
                Note("Affects all apps while \(item.name) runs.")
            }
            if let block {
                Note(block.why)
                if let b = block.button, let p = block.page { Button(b) { card.close(); model.openSettings(tab: p) }.controlSize(.small) }
            } else if card.gpuShown(item.id) {
                LevelSlider(title: "GPU", symbol: "square.stack.3d.up.fill", color: Palette.gpu, ink: Ink.gpu, value: model.config.gpuLevel, subtitle: words, enabled: true) { card.setGPU($0, for: item.id) }
                Note("macOS has no GPU limit for a single app. The level before comes back when \(item.name) quits or you press Reset.")
            } else {
                Toggle("Change it for the entire Mac", isOn: Binding(get: { card.gpuWanted == item.id && model.consentAsked.contains(.gpuPower) }, set: { card.wantGPU($0, for: item.id) })).toggleStyle(.checkbox).scaledFont(.system(size: 11.5))
                if card.gpuWanted == item.id { ConsentRows(only: .gpuPower) }
            }
        }
    }
    private var words: String {
        guard let h = card.gpuHold, h.id == item.id else { return "Power limit of the whole Mac" }
        return h.before >= 100 ? "Before: no limit" : "Before: \(h.before) %"
    }
}

/// A profile can set levels each time the app is in front. This only writes it down, or opens the one there is.
private struct ProfileLink: View {
    @ObservedObject var profiles: ProfilesModel
    let card: QuickCard, item: AppListItem
    @EnvironmentObject var model: AppModel
    var body: some View {
        let there = card.profile(for: item) != nil
        if there || card.canMakeProfile(item) {
            Button(there ? "Its profile…" : "Make a profile…") { card.makeProfile(item); card.close(); model.openSettings(tab: "profiles") }
                .buttonStyle(.borderless).foregroundStyle(Ink.button).scaledFont(.system(size: 11))
                .help(there ? "Opens Profiles, where the one for \(item.name) is." : "Adds a profile with the CPU and GPU levels of now, for while \(item.name) is in front. It changes nothing until you switch profiles on.")
        }
    }
}

private struct QuickActions: View {
    @ObservedObject var apps: AppsModel
    @ObservedObject var card: QuickCard
    let item: AppListItem
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let s = apps.isSaved(item), s.budget != nil {
                Toggle("Use at launch", isOn: Binding(get: { s.automatic }, set: { apps.setAutomatic(item.bundleID, $0) })).toggleStyle(.checkbox).scaledFont(.system(size: 11.5)).disabled(s.requirement == nil)
                Note(s.requirement == nil ? "Not for this app: it is not signed by an identified developer, so it could not be recognised for sure. The saved value stays available in its settings."
                                          : "Sets the saved \(s.budget.map { AppText.budget($0.cores(logicalCPUs: apps.logicalCPUs), $0.unit, apps.logicalCPUs) } ?? "") each time \(item.name) starts while PerfLimiter runs.")
            }
            if let n = card.savedNote { Note(n) }
            HStack(spacing: 8) {
                Button("Reset") { card.reset(item.id) }.disabled(!card.canReset(item.id)).help("Back to what was in force before you used this card.")
                Spacer(minLength: 4)
                Button("All settings…") { apps.openWindow(item.id) }.buttonStyle(.borderless).foregroundStyle(Ink.button)
                Spacer(minLength: 4)
                Button("Save CPU") { card.save(item) }.disabled(!card.canSave(item)).help("Keeps this CPU budget as a preference for \(item.name). The GPU level is not saved.")
            }
            .controlSize(.small)
        }
    }
}
