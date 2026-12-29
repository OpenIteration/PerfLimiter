// ExpertViews.swift: Expert Mode on screen. The row at the end of the panel, the readings above the picture, and the inspector under it.
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared

/// The last row of the panel. Unfolding it shows words and one button; nothing is unlocked by scrolling or by looking.
struct ExpertRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var expert: ExpertDesk
    var body: some View {
        DisclosureGroup(isExpanded: $expert.unfolded) {
            VStack(alignment: .leading, spacing: 7) {
                Text(expert.on ? "On. The readings above now lead into the map of this Mac, not to their usual pages."
                               : "Shows what is behind each reading, and what can be changed. Looking changes nothing. Before the first change a warning comes: power and cooling are serious.")
                    .scaledFont(.system(size: 10.5)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Explore hardware") { model.exploreHardware() }.help("Opens Settings → Hardware → Inside this Mac.")
                    Button("Back") { expert.leave(); expert.unfolded = false }.help(expert.on ? "Leaves Expert Mode." : "Closes this row.")
                }
                .controlSize(.small)
            }
            .padding(.top, 6)
        } label: { Text(expert.on ? "Expert Mode · on" : "Expert Mode").scaledFont(.system(size: 11.5, weight: .medium)) }
        .animation(.easeInOut(duration: 0.2), value: expert.unfolded)
    }
}

/// Above the picture: the person's own readings in their own order, and the way out.
struct ExpertTop: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var expert: ExpertDesk
    @Environment(\.livelyLook) private var lively
    @Environment(\.textScale) private var textScale
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Expert Mode").scaledFont(.headline).accessibilityAddTraits(.isHeader)
                Text("Point at a reading to see where it comes from. Click it to open it.").scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Leave Expert Mode") { expert.leave() }.controlSize(.small)
            }
            if lively { Honeycomb(cells: HoneyCell.all(model), wide: true) }
            else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104 * textScale), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(HoneyCell.all(model)) { c in
                        PlainReading(cell: c, expert: expert)
                    }
                }
            }
        }
    }
}

/// A reading where the honeycomb is switched off.
private struct PlainReading: View {
    @EnvironmentObject var model: AppModel
    let cell: HoneyCell, expert: ExpertDesk
    @FocusState private var focused: Bool
    var body: some View {
        let r = MachineReading(cell.reading)
        Button { model.open(cell.reading) } label: { Label("\(cell.title) \(cell.value)", systemImage: cell.symbol).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
            .focused($focused).onChange(of: focused) { _, on in expert.hover(r, on) }
            .onHover { [expert] in expert.hover(r, $0) }
            .accessibilityLabel(cell.name ?? cell.title).accessibilityValue(cell.spoken).accessibilityHint("Opens it in the map of this Mac.")
    }
}

struct ExpertInspector: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var expert: ExpertDesk
    @Environment(\.textScale) private var textScale

    var body: some View {
        let seen = model.expertSeen(for: expert.node)
        VStack(alignment: .leading, spacing: 12) {
            crumbs
            if let n = expert.node { opened(n, seen) }
            else { Text("Choose a reading, a part in the picture, or one from the list. A functional map: it does not show where a chip sits on the board, and it is no guide for repairs.").scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
            DisclosureGroup("Everything on the map") { inventory(seen).padding(.top, 6) }.scaledFont(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain).accessibilityLabel("Expert inspector")
    }

    private var crumbs: some View {
        HStack(spacing: 5) {
            Button { expert.goBack() } label: { Label("Back", systemImage: "chevron.left") }.controlSize(.small).disabled(!expert.canGoBack)
            Button("This Mac") { expert.whole() }.buttonStyle(.link).disabled(expert.node == nil)
            if let n = expert.node {
                if n.inChip { Text("› Chip").foregroundStyle(Ink.muted) }
                ForEach(n.trail, id: \.self) { t in
                    Text("›").foregroundStyle(Ink.muted).accessibilityHidden(true)
                    if t == n { Text(t.title).fontWeight(.semibold) } else { Button(t.title) { expert.open(t) }.buttonStyle(.link) }
                }
            }
            Spacer(minLength: 0)
        }
        .scaledFont(.callout).lineLimit(1)
    }

    @ViewBuilder private func opened(_ n: ExpertNode, _ s: ExpertSeen) -> some View {
        let tabs = ExpertMap.tabs(expert.reading, for: n, s)
        if tabs.count > 1 { chips(tabs, now: n) }
        VStack(alignment: .leading, spacing: 3) {
            Label(n.title, systemImage: n.symbol).scaledFont(.headline).accessibilityAddTraits(.isHeader)
            small(n.role)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 165 * textScale), spacing: 16, alignment: .topLeading)], alignment: .leading, spacing: 9) {
            ForEach(Array(ExpertMap.facts(n, s).enumerated()), id: \.offset) { _, f in fact(f) }
        }
        if let h = history(n) {
            VStack(alignment: .leading, spacing: 2) {
                small("The last minutes" + (h.estimated ? ", estimated" : "") + ". Only a record: nothing can be set from it.")
                Sparkline(values: h.values, color: h.color, maxValue: 1, dashed: h.estimated).frame(height: 34 * textScale).accessibilityHidden(true)
            }
        }
        small("Source: \(ExpertMap.source(n)). Last read at \(s.base.sample.date.formatted(date: .omitted, time: .standard)). Limits are set by: \(s.owner).")
        if ExpertMap.onPowerPath.contains(n) {
            VStack(alignment: .leading, spacing: 4) {
                small("The way of the power now, as a function and not as a wiring plan. Used by the CPU, by the chip and by the whole Mac are three figures; what leaves the wall is a fourth, and it is not measured.")
                path(ExpertMap.powerPath(s, to: n == .gpuPower ? .gpuPower : .cpuPower), now: n)
            }
        }
        control(n)
        let linked = n.links.filter { ExpertMap.has($0, s) && !tabs.contains($0) }
        if !linked.isEmpty { VStack(alignment: .leading, spacing: 4) { small("Connected with"); chips(linked, now: nil) } }
        let locks = ExpertMap.locks(for: n)
        if !locks.isEmpty { VStack(alignment: .leading, spacing: 7) { ForEach(locks) { lock($0, s) } } }
    }

    private func chips(_ all: [ExpertNode], now: ExpertNode?) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118 * textScale), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(all, id: \.self) { n in
                Button { expert.open(n) } label: { Label(n.title, systemImage: n.symbol).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading) }
                    .controlSize(.small).tint(n == now ? FanInk.fan : nil).fontWeight(n == now ? .semibold : .regular)
                    .accessibilityAddTraits(n == now ? .isSelected : [])
            }
        }
    }
    private func path(_ all: [ExpertNode], now: ExpertNode) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(Array(all.enumerated()), id: \.element) { i, n in
                    if i > 0 { Image(systemName: "arrow.right").foregroundStyle(Color(cgColor: Paint.copper)).accessibilityLabel("then") }
                    Button(n.title) { expert.open(n) }.controlSize(.small).fontWeight(n == now ? .semibold : .regular)
                }
            }
            .padding(.vertical, 2)
        }
    }
    private func fact(_ f: HardwareFact) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            small(f.name + (f.quality.map { $0 == .unavailable ? "" : " · " + $0.word.lowercased() } ?? "") + (f.note.isEmpty ? "" : " · " + f.note))
            Text(f.value).scaledFont(.body.weight(.medium).monospacedDigit()).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
    private func history(_ n: ExpertNode) -> (values: [Double], color: Color, estimated: Bool)? {
        let h: ([Double], Color, Bool)
        switch n {
        case .cpu, .cpuClusters: h = (model.cpuHistory.values, Palette.cpu, false)
        case .gpu, .gpuPower: h = (model.gpuHistory.values, Palette.gpu, false)
        case .neural: h = (model.aneHistory.values, Palette.ane, true)
        case .memory: h = (model.memHistory.values, .teal, false)
        default: return nil
        }
        return h.0.count > 1 ? h : nil
    }
    private func lock(_ l: ExpertLock, _ s: ExpertSeen) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "lock.fill").scaledFont(.system(size: 10)).foregroundStyle(Ink.muted).accessibilityLabel("Locked")
            VStack(alignment: .leading, spacing: 1) {
                Text(l.id).scaledFont(.callout).foregroundStyle(Ink.muted)
                small(l.why)
                if let g = l.go, ExpertMap.has(g, s), g != expert.node { Button("Closest: \(l.closest)") { expert.open(g) }.buttonStyle(.link).scaledFont(.caption) } else if l.go == nil { small("Closest: \(l.closest).") }
            }
        }
    }
    private func inventory(_ s: ExpertSeen) -> some View {
        VStack(alignment: .leading, spacing: 9) { ForEach(ExpertMap.all(s), id: \.0) { g, all in VStack(alignment: .leading, spacing: 4) { small(g.rawValue); chips(all, now: expert.node) } } }
    }
    private func small(_ t: String) -> some View { Text(t).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }

    // MARK: the way to a control

    @ViewBuilder private func control(_ n: ExpertNode) -> some View {
        if let c = ExpertControl.allCases.first(where: { $0.node == n }) { ExpertChanger(expert: expert, control: c).id(c) }
        if n == .cpuBudgets {
            HStack {
                Button("App budgets…") { model.apps.openWindow() }
                if model.apps.budgetCount > 0 { Button("Release CPU budgets") { model.apps.releaseAllBudgets() }.help("Ends every app’s budget. The CPU stays on.") }
                page("Energy mode…", "limits")
            }
            .controlSize(.small)
        }
        switch n {
        case .maximumCharge, .batteryHealth: page("Battery…", "battery")
        case .displayLight: HStack { page("Brightness ceiling…", "general"); Button("Displays in macOS…") { SystemPage.displays.open() }.controlSize(.small) }
        case .keyboardLight: Button("Keyboard in macOS…") { SystemPage.keyboard.open() }.controlSize(.small)
        case .wireless: Button("Network in macOS…") { SystemPage.network.open() }.controlSize(.small)
        case .kernel: page("What PerfLimiter has changed…", "limits")
        default: EmptyView()
        }
        if expert.owed, [.gpuTarget, .gpuMemory, .fanControl, .cpuBudgets, .kernel].contains(n) {
            HStack { Text("Something is not given back to macOS yet.").scaledFont(.caption).foregroundStyle(Ink.warning); Button("Retry restore") { model.retryRestore() }.controlSize(.small) }
        }
    }
    private func page(_ title: String, _ to: String) -> some View { Button(title) { model.settingsTab = to }.controlSize(.small) }
}

/// One control: what it is, a slider that only chooses, and the steps to Apply.
private struct ExpertChanger: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var expert: ExpertDesk
    let control: ExpertControl

    var body: some View {
        let now = expert.value(control)
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) { Text(control.title).scaledFont(.callout.weight(.semibold)); Spacer(); Text("Now: " + control.words(now)).scaledFont(.callout.monospacedDigit()) }
            small("Through: \(control.interface). Needs the helper, which has administrator rights. Scope: \(control.scope).")
            if let b = expert.block(control) {
                small(b.why)
                HStack {
                    if let t = b.button, let p = b.page { Button(t) { model.settingsTab = p } }
                    if now != nil, expert.block(control, handingBack: true) == nil { Button(control.words(nil) + "…") { expert.propose(control, nil) } }
                }
                .controlSize(.small)
                if case .look = expert.step {} else { steps }
            } else { steps }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: LookSize.control))
        // Return and Esc both cancel; only a click on Apply applies. The visible button can carry one of the two keys.
        .background { if asking { Button("") { expert.cancel() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) } }
    }
    private var asking: Bool { switch expert.step { case .warn, .review: return true; default: return false } }
    @ViewBuilder private var steps: some View {
        switch expert.step {
        case .look: chooser
        case .warn:
            Label(ExpertDesk.warning, systemImage: "exclamationmark.triangle.fill").scaledFont(.callout).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true)
            HStack { cancel; Button("My work is saved") { expert.savedMyWork() } }.controlSize(.small)
        case .review(let x):
            VStack(alignment: .leading, spacing: 3) {
                line("Part", x.control.title); line("Scope", x.control.scope); line("Before", x.control.words(x.before)); line("After", x.control.words(x.after))
                line("Side effects", x.after == nil ? "The way it was before PerfLimiter." : x.control.effects); line("Ends", x.after == nil ? "Stays with macOS." : x.control.expiry); line("Way back", x.control.recovery)
            }
            if expert.mustAsk(x) {
                if let a = x.control.asks, model.consentAsked.contains(a) { ConsentRows(only: a) } else { small("This control asks for your permission first."); Button("Read and decide…") { expert.ask(x) }.controlSize(.small) }
                cancel.controlSize(.small)
            } else { HStack { cancel; Button("Apply") { expert.apply() } }.controlSize(.small) }
        case .applying(let x): HStack(spacing: 7) { ProgressView().controlSize(.small); small("Asking for \(x.control.words(x.after)), then reading it back…") }
        case .done(let x): small("Read back: \(x.control.words(x.after))."); chooser
        case .failed(let why): Text(why).scaledFont(.caption).foregroundStyle(Ink.warning).fixedSize(horizontal: false, vertical: true); chooser
        }
    }
    private var cancel: some View { Button("Cancel") { expert.cancel() }.keyboardShortcut(.defaultAction) }
    @ViewBuilder private var chooser: some View {
        if let r = expert.range(control) {
            let now = expert.value(control), at = Double(expert.draft ?? now ?? Int(r.0.upperBound)), level = control == .cpuLevel || control == .gpuLevel
            HStack(spacing: 10) {
                Slider(value: Binding(get: { min(r.0.upperBound, max(r.0.lowerBound, at)) }, set: { expert.draft = Int(($0 / r.step).rounded() * r.step) }), in: r.0)
                    .labelsHidden().accessibilityLabel(control.title).accessibilityValue(control.words(expert.draft ?? now))
                Text(level && at >= 100 ? "No limit" : control.words(Int(at))).scaledFont(.callout.monospacedDigit()).frame(minWidth: 74, alignment: .trailing)
            }
            HStack {
                Button("Review…") { expert.propose(control, expert.draft) }.disabled(expert.draft == nil)
                if now != nil { Button((level ? "No limit" : "Auto") + "…") { expert.propose(control, nil) } }
                small("The slider only chooses. Nothing is set before Apply.")
            }
            .controlSize(.small)
        }
    }
    private func line(_ a: String, _ b: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) { Text(a).foregroundStyle(Ink.muted).frame(width: 80, alignment: .leading); Text(b).fixedSize(horizontal: false, vertical: true) }.scaledFont(.caption).accessibilityElement(children: .combine)
    }
    private func small(_ t: String) -> some View { Text(t).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
}
