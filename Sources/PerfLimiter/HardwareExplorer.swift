// HardwareExplorer.swift — Settings → Hardware: the parts of this Mac as a list and as a picture that can be taken apart.
// Choosing a part lifts it, moves the camera there and puts its live reading beside it; closing goes back to where the
// list was. The table has the same facts without the picture. The page only shows: every control stays on its own page.
import SwiftUI
import AppKit
import PerfLimiterCore
import PerfLimiterShared

/// What is open on the page. Nothing of it is a setting, except whether the table is preferred.
@MainActor final class ExplorerDesk: ObservableObject {
    @Published private(set) var chosen: String?
    @Published var asTable: Bool { didSet { if asTable != oldValue { keep(asTable) } } }
    @Published private(set) var turn = (yaw: 0.0, pitch: 0.0)
    /// The last change came from a hand on the picture, so the picture follows at once.
    @Published private(set) var held = false
    /// The live picture is there, or being made. Without it the page shows a finished picture and uses no graphics memory.
    @Published private(set) var awake = false
    /// The live picture that is there has drawn, so no finished one is needed over it.
    @Published private(set) var drawn = false
    private var resting: Task<Void, Never>?
    /// How long the live picture stays after everything was put back.
    var patience = Duration.seconds(20)
    /// Where the plate with the reading stands in the picture.
    var plate: CGRect?
    /// The row the keyboard goes back to.
    private(set) var last: String?
    /// The reading somebody followed here and where it was. Another part, or closing this one, ends it.
    @Published private(set) var came: InsideLink.Ask?
    private let keep: (Bool) -> Void
    nonisolated static let key = "hardware.asTable"
    nonisolated static var prefersTable: Bool { UserDefaults.standard.bool(forKey: key) }

    init(asTable: Bool = prefersTable, keep: @escaping (Bool) -> Void = { if !HelperClient.readOnly { UserDefaults.standard.set($0, forKey: key) } }) {
        self.asTable = asTable; self.keep = keep
    }
    func choose(_ id: String?) {
        guard id != chosen else { return }
        if let id { last = id }
        held = false; turn = (0, 0); chosen = id; came = nil
        settle()
    }
    /// Awake for a chosen part or a turned picture, and for a while after.
    private func settle() {
        resting?.cancel(); resting = nil
        if chosen != nil || isTurned { if !awake { awake = true }; return }
        guard awake else { return }
        resting = Task { [weak self, patience] in
            try? await Task.sleep(for: patience)
            if !Task.isCancelled, let self { self.awake = false }
        }
    }
    /// Also while not awake: in a narrow window the live picture is there from the start, and it says this only once.
    func hasDrawn() { if !drawn { drawn = true } }
    /// The live picture itself is gone; the next one has to draw again.
    func liveLeft() { if drawn { drawn = false } }
    /// The picture left the page: it begins again with the finished one.
    func leftPicture() {
        resting?.cancel(); resting = nil
        drawn = false; awake = chosen != nil || isTurned
    }
    func arrive(_ id: String, _ a: InsideLink.Ask) { choose(id); came = a }
    /// Only what the camera can take is kept, so that the way back starts at once and not after a hidden surplus.
    func turned(_ dx: Double, _ dy: Double, by hand: Bool, from base: MachineCamera) {
        held = hand
        let c = base.turned(yaw: turn.yaw - dx, pitch: turn.pitch + dy)
        turn = (c.yaw - base.yaw, c.pitch - base.pitch)
        settle()
    }
    func straighten() { held = false; turn = (0, 0); settle() }
    var isTurned: Bool { turn.yaw != 0 || turn.pitch != 0 }

    /// One row up or down from the open one, or from the one that was open last.
    func step(_ by: Int, in ids: [String]) {
        guard !ids.isEmpty else { return }
        let at = (chosen ?? last).flatMap { ids.firstIndex(of: $0) }
        choose(ids[at.map { min(ids.count - 1, max(0, $0 + (chosen == nil ? 0 : by))) } ?? (by > 0 ? 0 : ids.count - 1)])
    }
    func base(_ l: MachineLayout, part: MachinePart?, aspect: Double) -> MachineCamera {
        part.flatMap { l.place($0) }.map { MachineCamera.on($0, in: l) } ?? .overview(l, aspect: aspect)
    }
    func pose(_ l: MachineLayout, part: MachinePart?, aspect: Double) -> MachinePose {
        MachinePose(camera: base(l, part: part, aspect: aspect).turned(yaw: turn.yaw, pitch: turn.pitch), chosen: part.flatMap { l.place($0) } == nil ? nil : part)
    }
}

struct HardwareExplorer: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var link: InsideLink
    @ObservedObject var replay: ReplayDesk
    @ObservedObject var expert: ExpertDesk
    @StateObject private var desk = ExplorerDesk()
    @Environment(\.feelLevel) private var level
    var body: some View {
        var seen = model.hardwareSeen
        seen.now = Date()
        let items = HardwareFacts.items(seen), open = items.first { $0.id == desk.chosen }
        return VStack(alignment: .leading, spacing: 12) {
            if link.past { ReplayStrip(desk: replay, lane: lane(open)) }
            if expert.on, !link.past { ExpertTop(expert: expert) }
            ExplorerView(desk: desk, seen: seen, still: HelperClient.pictures, past: link.past ? replay.moment : nil, flying: link.flight != nil,
                         graph: { model.historyMetric = $0; model.settingsTab = "history" }, lane: { model.showLane($0) }, look: expert.on && !link.past ? look(items, seen) : nil,
                         aim: { link.land(at: $0) }, leave: { goBack($0, $1, from: $2) }, touched: { link.stop() }) { page in model.settingsTab = page }
            if expert.on, !link.past { ExpertInspector(expert: expert) }
        }
            // The map and the picture follow each other, also when somebody comes back to the page.
            .onAppear { if expert.on, link.asked == nil, expert.node != nil { follow(expert.node, items, seen) } }
            .onChange(of: expert.node) { _, n in follow(n, items, seen) }
            .onChange(of: desk.chosen) { _, id in if !link.past { expert.picked(items.first { $0.id == id }?.part) } }
            .onChange(of: link.past) { _, past in if past { expert.leave() } }
            .onDisappear { expert.gone() }
            .onAppear { take(items, seen) }
            .onChange(of: link.asked) { take(items, seen) }
            .onChange(of: items.map(\.id)) { take(items, seen) }          // the devices are listed a moment after the first start
            .onChange(of: link.past, initial: true) { _, past in if past { replay.show(.picture) } else { replay.rest(.picture) } }
            .onDisappear { replay.rest(.picture); _ = link.take() }        // a part this Mac does not have is not asked for again later
            // A screen that was plugged in, taken away or set to another size or rate.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in model.refreshHardware() }
            .onAppear { if !HelperClient.pictures { model.refreshHardware() } }      // the list is otherwise as old as the app's start
    }
    private func lane(_ i: ExplorerItem?) -> ReplayLane {
        let name = i.flatMap(HardwareFacts.kept).flatMap(MachinePast.lane) ?? "Power"
        return ReplayLane.all.first { $0.title == name } ?? ReplayLane.all[0]
    }
    private func follow(_ n: ExpertNode?, _ items: [ExplorerItem], _ s: HardwareFacts.Seen) {
        guard expert.on else { return }
        guard let p = n?.part else { desk.choose(nil); return }
        if case .fan = p { if items.first(where: { $0.id == desk.chosen })?.id.hasPrefix("fan-") != true { desk.choose(HardwareFacts.item(for: .fans, in: items, s)?.id) }; return }
        desk.choose(p == .power ? "power" : ExplorerView.picked(p, in: items)?.id)
    }
    /// What the pointer or the keyboard is on, and the way of the power where that is what was opened.
    private func look(_ items: [ExplorerItem], _ s: HardwareFacts.Seen) -> ExplorerLook {
        var l = ExplorerLook()
        if let r = expert.preview, let i = HardwareFacts.item(for: r, in: items, s) { l.part = i.part; l.name = r.title; l.value = i.figure(HardwareFacts.lead(r)); l.role = ExpertMap.route(r)[0].role }
        if expert.node == .inputPower { l.path = [s.battery.hasArrived && s.battery.facts.hasBattery && !s.battery.onAC ? .battery : .power, .cpu] }
        return l
    }
    /// The whole computer is there first; from it the camera goes to the part, and can be sent elsewhere on its way.
    private func take(_ items: [ExplorerItem], _ s: HardwareFacts.Seen) {
        guard let a = link.asked, let i = HardwareFacts.item(for: a.reading, in: items, s) else { return }
        _ = link.take()
        if expert.on { link.stop(); expert.open(a.reading); desk.choose(i.id); return }
        if i.part.flatMap({ MachineLayout(HardwareFacts.shape(s)).place($0) }) == nil { link.stop() }       // nothing in the picture to land beside
        if level == .still || HelperClient.pictures { desk.arrive(i.id, a) } else { DispatchQueue.main.async { desk.arrive(i.id, a) } }
    }
    /// Back to the graph on the Now page, the same way.
    private func goBack(_ r: MachineReading, _ value: String, from: CGRect?) {
        if let from, level > .still { link.leave(r.title, value, from: from, to: "monitor") } else { link.stop() }
        link.goBack(to: r); model.settingsTab = "monitor"
    }
}

/// What Expert Mode adds to the picture: a reading that is only looked at, and a way through the parts.
struct ExplorerLook: Equatable { var part: MachinePart?, name = "", value = "", role = "", path: [MachinePart] = [] }

struct ExplorerView: View {
    @ObservedObject var desk: ExplorerDesk
    let seen: HardwareFacts.Seen
    /// Draw one finished picture instead of a live view, for pictures of the window.
    var still = false
    var metal = MachineView.hasMetal
    var finished: @MainActor (MachineShape, Bool) -> NSImage? = { MachineStill.load($0, dark: $1) }
    /// Replay's instant: what was read then stands in place of what is read now, and no part has a way to a control.
    var past: ReplayMoment?
    /// The reading is still on its way; until it lands its plate is not drawn twice.
    var flying = false
    var graph: (HistoryMetric) -> Void = { _ in }
    var lane: ((String) -> Void)?
    var look: ExplorerLook?
    /// Where the plate of the chosen part is, in the window.
    var aim: (CGRect) -> Void = { _ in }
    var leave: (MachineReading, String, CGRect?) -> Void = { _, _, _ in }
    var touched: () -> Void = {}
    let open: (String) -> Void
    @StateObject private var frame = PlaceKeeper()
    @FocusState private var listFocused: Bool
    @AccessibilityFocusState private var spoken: String?
    @Environment(\.textScale) private var textScale
    @Environment(\.feelLevel) private var level
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let live = HardwareFacts.items(seen), items = past.map { HardwareFacts.past(live, at: $0, fans: seen.fans.count) } ?? live, item = items.first { $0.id == desk.chosen }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(advice(item))
                    .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Picker("Show as", selection: $desk.asTable) { Text("Picture").tag(false); Text("Table").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("Show the parts as")
            }
            if desk.asTable {
                keyed(VStack(alignment: .leading, spacing: 12) { ExplorerTable(items: items, chosen: desk.chosen, past: past != nil, resting: listFocused ? desk.last : nil, spoken: $spoken, card: card) { toggle($0) } }, items)
            } else if textScale > 1.3 {
                picture(items, item)
                if let item { card(item).background(Reveal(whole: false).accessibilityHidden(true)).id(item.id) }     // before the list, or it would open below the window
                list(items, columns: 2)
            } else {
                HStack(alignment: .top, spacing: 12) { list(items).frame(width: 196 * textScale); picture(items, item) }
                if let item { card(item) }
            }
        }
        // Followed here from elsewhere while the page was already open farther down.
        .background { if let c = desk.came { BringsIntoView(smoothly: level > .still, top: true).id(c.id) } }
        .onExitCommand { close() }
    }
    private func advice(_ item: ExplorerItem?) -> String {
        if item == nil { return past == nil ? "Choose a part to see what it reports, and whether anything about it can be changed." : "Choose a part to see what was read from it at this moment. Its controls are shown Live only." }
        switch desk.came?.origin {
        case .now: return "The way back to the graph: Esc, or Back to Now."
        case .panel: return "The panel closed when this window opened. Esc or Close shows the whole Mac."
        case nil: return "The way back: Esc, or Close."
        }
    }

    private func card(_ i: ExplorerItem) -> PartCard {
        PartCard(item: i, now: seen.now, past: past != nil, back: desk.came?.origin == .now ? "Back to Now" : "Close", graph: graph,
                 lane: HardwareFacts.kept(i).flatMap(MachinePast.lane).flatMap { name in lane.map { go in { go(name) } } }, open: open, close: close)
    }
    private func toggle(_ id: String) { if desk.chosen == id { close() } else { choose(id) } }
    /// The keyboard comes along, also after a click: the next arrow or Esc belongs to the parts.
    private func choose(_ id: String) { touched(); desk.choose(id); listFocused = true }
    /// Back to the whole computer, with the keyboard and VoiceOver on the row that was open.
    private func close() {
        guard let id = desk.chosen else { return }
        touched()
        if let c = desk.came, c.origin == .now, let i = HardwareFacts.items(seen).first(where: { $0.id == id }) {
            // The page this part was opened from has the keyboard again, on the same graph.
            leave(c.reading, i.figure(HardwareFacts.lead(c.reading)), desk.asTable ? nil : frame.place.window(desk.plate))
            return
        }
        desk.choose(nil)
        listFocused = true; spoken = desk.last
    }

    // MARK: the list

    private func list(_ items: [ExplorerItem], columns: Int = 1) -> some View {
        keyed(LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 1) {
            ForEach(items) { i in
                PartRow(item: i, chosen: desk.chosen == i.id, resting: listFocused && desk.last == i.id) { toggle(i.id) }
                    .accessibilityFocused($spoken, equals: i.id)
            }
        }, items)
    }
    /// Arrow keys and the way back work the same in the list and in the table.
    private func keyed(_ rows: some View, _ items: [ExplorerItem]) -> some View {
        rows
        .focusable().focused($listFocused)
        .focusEffectDisabled(desk.last != nil)          // the ring is on the row then
        .onMoveCommand { d in
            touched()
            if d == .down { desk.step(1, in: items.map(\.id)) } else if d == .up { desk.step(-1, in: items.map(\.id)) }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Parts of this Mac")
    }

    // MARK: the picture

    /// The Mac's own part first: a UPS is listed as a power source as well.
    static func picked(_ p: MachinePart, in items: [ExplorerItem]) -> ExplorerItem? {
        items.first { HardwareFacts.kept($0) == p } ?? items.first { $0.part == p }
    }

    private func picture(_ items: [ExplorerItem], _ item: ExplorerItem?) -> some View {
        let layout = MachineLayout(HardwareFacts.shape(seen)), height = 344.0
        return GeometryReader { g in
            let aspect = g.size.width / max(1, g.size.height), base = desk.base(layout, part: item?.part, aspect: aspect), pose = desk.pose(layout, part: item?.part, aspect: aspect)
            ZStack(alignment: .bottomLeading) {
                stage(layout, pose, base, items, size: g.size)
                if let item, let part = pose.chosen, let spot = layout.anchor(of: part), let at = pose.camera.place(of: spot, aspect: aspect) {
                    let lead = past == nil ? desk.came?.reading : nil
                    let figure = item.figure(lead.flatMap(HardwareFacts.lead)), read = figure.contains { $0.isNumber }
                    let tag = PartTag(name: (lead?.title ?? item.name) + (past != nil && read ? ", then" : ""), value: figure, anchor: metal ? CGPoint(x: at.x * g.size.width, y: at.y * g.size.height) : FlatMachine.middle(part, layout, in: CGSize(width: g.size.width, height: g.size.height - FlatMachine.foot)), bounds: g.size, past: past != nil)
                    tag.opacity(flying ? 0 : 1)
                        .id(item.id)
                        .onAppear { let r = tag.plate(textScale); desk.plate = r; if flying { frame.place.whenThere { [place = frame.place] in if let w = place.window(desk.plate) { aim(w) } } } }
                        .onChange(of: tag.plate(textScale)) { _, r in desk.plate = r }          // turned, moved or resized: the way back starts where it is
                        .transition(level == .still || flying ? .identity : .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.34)), removal: .opacity.animation(Feel.leave)))
                }
                if let look { looked(look, layout, pose, size: g.size, aspect: aspect) }
                HStack(alignment: .bottom) {
                    Text(MachineShape.label).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 7).padding(.vertical, 3).background(plate, in: RoundedRectangle(cornerRadius: LookSize.small))
                    Spacer()
                    if metal { turnButtons(base, at: pose.camera.yaw) }
                }
                .padding(10)
            }
        }
        .frame(height: height)
        .overlay(alignment: .topLeading) { if let past { pastSign(past) } }
        .background(PlaceProbe(place: frame.place))
        .background(Color(cgColor: scheme == .dark ? Paint.rgb(0.05, 0.08, 0.085) : Paint.rgb(0.80, 0.81, 0.80)))
        .clipShape(RoundedRectangle(cornerRadius: LookSize.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: LookSize.card, style: .continuous).strokeBorder(past == nil ? AnyShapeStyle(.primary.opacity(0.14)) : AnyShapeStyle(Ink.limited), lineWidth: past == nil ? 0.5 : 2))
        .animation(level == .still ? nil : Feel.calm.animation, value: desk.chosen)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Picture of a \(layout.shape.form == .laptop ? "notebook" : "desktop computer") taken apart. \(MachineShape.label) The list has the same parts.")
    }

    /// Over the picture and without a movement of the camera; what is open stays open.
    @ViewBuilder private func looked(_ l: ExplorerLook, _ layout: MachineLayout, _ pose: MachinePose, size: CGSize, aspect: Double) -> some View {
        let spot: (MachinePart) -> CGPoint? = { p in
            if !metal { return layout.place(p) == nil ? nil : FlatMachine.middle(p, layout, in: CGSize(width: size.width, height: size.height - FlatMachine.foot)) }
            return layout.anchor(of: p).flatMap { pose.camera.place(of: $0, aspect: aspect) }.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        }
        let way = l.path.compactMap(spot), inside = CGRect(origin: .zero, size: size)
        if way.count > 1 {
            Path { $0.addLines(way) }.stroke(Color(cgColor: Paint.copper), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [7, 4])).allowsHitTesting(false).accessibilityHidden(true)
        }
        if let p = l.part, p != pose.chosen, let at = spot(p), inside.contains(at) { PartTag(name: l.name, value: l.value, anchor: at, bounds: size) }
        if !l.role.isEmpty {
            Text("\(l.name): \(l.value). \(l.role)").scaledFont(.caption).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8).padding(.vertical, 4).background(plate, in: RoundedRectangle(cornerRadius: LookSize.small))
                .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).allowsHitTesting(false)
        }
    }

    @ViewBuilder private func stage(_ layout: MachineLayout, _ pose: MachinePose, _ base: MachineCamera, _ items: [ExplorerItem], size: CGSize) -> some View {
        let pick: (MachinePart?) -> Void = { p in
            if let p, let i = Self.picked(p, in: items) { choose(i.id) } else { close() }
        }
        if seen.devices.isEmpty {
            Text("Looking for the parts of this Mac…").scaledFont(.caption).foregroundStyle(Ink.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !metal {
            FlatMachine(layout: layout, chosen: pose.chosen, onPick: pick).padding(.bottom, FlatMachine.foot)
        } else if still {
            if let image = MachineView.still(layout.shape, pose, dark: scheme == .dark, size: size) { Image(nsImage: image).resizable() }
        } else {
            let whole = MachinePose(camera: .overview(layout), chosen: nil), image = MachineStill.fits(size) ? finished(layout.shape, scheme == .dark) : nil
            let turn: (Double, Double) -> Void = { x, y in desk.turned(x * 0.35, y * 0.25, by: true, from: base) }
            ZStack {
                if desk.awake || image == nil {
                    MachineView(shape: layout.shape, pose: pose, dark: scheme == .dark, moves: level > .still, held: desk.held, entry: image == nil || desk.drawn ? nil : whole, later: true, onFirst: desk.hasDrawn, onPick: pick, onTurn: turn)
                        .onDisappear { desk.liveLeft() }
                }
                if let image, !(desk.awake && desk.drawn) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).frame(width: size.width, height: size.height).clipped()
                        .overlay { MachineCover(onPick: { x, y in pick(layout.part(x: x, y: y, camera: base, aspect: size.width / size.height)) }, onTurn: turn) }
                        .transition(level == .still ? .identity : .asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.2))))      // the light behind it is a little wider
                }
            }
            .onDisappear { desk.leftPicture() }
            .accessibilityHidden(true)
        }
    }

    /// On the picture itself too: cut out or scrolled away from the banner it is still not taken for now.
    private func pastSign(_ m: ReplayMoment) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "clock.arrow.circlepath")
            Text("REPLAY, the past").fontWeight(.semibold)
            Text(ReplayTime.short(m.instant, day: !Calendar.current.isDate(m.instant, inSameDayAs: seen.now), seconds: true)).monospacedDigit().foregroundStyle(.primary)
        }
        .scaledFont(.caption).foregroundStyle(Ink.limited).lineLimit(1).fixedSize()
        .padding(.horizontal, 8).padding(.vertical, 4).background(Color(nsColor: .windowBackgroundColor).opacity(0.94), in: RoundedRectangle(cornerRadius: LookSize.small))
        .padding(10).accessibilityElement(children: .combine)
    }

    /// Nearly solid, so that words on it can be read over any part of the picture.
    private var plate: Color { Color(nsColor: .windowBackgroundColor).opacity(0.88) }
    private func turnButtons(_ base: MachineCamera, at yaw: Double) -> some View {
        HStack(spacing: 4) {
            turnButton("arrow.counterclockwise", "Turn to the left") { desk.turned(15, 0, by: false, from: base) }.disabled(yaw <= MachineCamera.turnRange.lowerBound)
            turnButton("arrow.clockwise", "Turn to the right") { desk.turned(-15, 0, by: false, from: base) }.disabled(yaw >= MachineCamera.turnRange.upperBound)
            if desk.isTurned { turnButton("scope", "Straighten the picture") { desk.straighten() } }
        }
    }
    private func turnButton(_ sign: String, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: sign).scaledFont(.system(size: 11, weight: .semibold)).frame(width: 24 * textScale, height: 22 * textScale) }
            .buttonStyle(.plain).background(plate, in: RoundedRectangle(cornerRadius: LookSize.small)).contentShape(Rectangle())
            .help(name + ". Or drag the picture.").accessibilityLabel(name)
    }
}

extension MachineLayout {
    /// The point of a part, lifted, that its reading points at.
    func anchor(of p: MachinePart) -> Point3? {
        guard let q = place(p) else { return nil }
        if p == .memory, let half = memoryHalves.last { return Point3(half.x, q.middle.y + q.size.y / 2 + q.lift, half.z) }
        if p == .display { return Point3(q.middle.x, q.middle.y + q.size.y * 0.1, q.middle.z) }
        return Point3(q.middle.x, q.middle.y + q.size.y / 2 + q.lift, q.middle.z)
    }
}

// MARK: - pieces

private struct PartRow: View {
    let item: ExplorerItem, chosen: Bool, resting: Bool
    let act: () -> Void
    @Environment(\.strongContrast) private var strong
    var body: some View {
        Button(action: act) {
            HStack(spacing: 7) {
                Image(systemName: item.symbol).scaledFont(.system(size: 11)).foregroundStyle(chosen ? FanInk.fan : Ink.muted).signColumn()
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name).scaledFont(.system(size: 11.5, weight: chosen ? .semibold : .regular)).lineLimit(1)
                    Text(item.now).scaledFont(.system(size: 10).monospacedDigit()).foregroundStyle(Ink.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7).padding(.vertical, 1.5).contentShape(Rectangle())
            .background { if chosen { RoundedRectangle(cornerRadius: LookSize.small).fill(FanInk.fan.opacity(0.16)) } }
            .overlay { if resting || chosen && strong { RoundedRectangle(cornerRadius: LookSize.small).strokeBorder(FanInk.fan, lineWidth: 1.5) } }
        }
        .buttonStyle(.plain)
        .help(item.name + ": " + item.now)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel(item.name).accessibilityValue(item.now).accessibilityHint(chosen ? "Closes it" : "Opens it")
        .accessibilityAction { act() }
    }
}

/// Takes the click and the drag for the finished picture, the same way the live one does.
private struct MachineCover: NSViewRepresentable {
    let onPick: (Double, Double) -> Void, onTurn: (Double, Double) -> Void
    final class Glass: NSView {
        var onPick: ((Double, Double) -> Void)?, onTurn: ((Double, Double) -> Void)?
        private var down: NSPoint?, dragged = false
        override func mouseDown(with e: NSEvent) { down = e.locationInWindow; dragged = false }
        override func mouseDragged(with e: NSEvent) {
            guard let d = down else { return }
            if !dragged, hypot(e.locationInWindow.x - d.x, e.locationInWindow.y - d.y) < 3 { return }
            dragged = true
            onTurn?(e.deltaX, e.deltaY)
        }
        override func mouseUp(with e: NSEvent) {
            defer { down = nil }
            guard down != nil, !dragged, bounds.width > 0, bounds.height > 0 else { return }
            let p = convert(e.locationInWindow, from: nil)
            onPick?(p.x / bounds.width, 1 - p.y / bounds.height)
        }
    }
    func makeNSView(context: Context) -> Glass { Glass() }
    func updateNSView(_ v: Glass, context: Context) { v.onPick = onPick; v.onTurn = onTurn }
}

/// The reading beside its source: a plate, a line and a ring at the part.
struct PartTag: View {
    let name: String, value: String, anchor: CGPoint, bounds: CGSize
    var past = false
    @Environment(\.textScale) private var textScale

    static func size(name: String, value: String, scale: CGFloat) -> CGSize {
        let letters = max(Double(name.count) * 5.6, Double(value.count) * 8.0)
        return CGSize(width: max(84, 20 + letters) * scale, height: 42 * scale)
    }
    /// The plate, in the picture.
    func plate(_ scale: CGFloat) -> CGRect {
        var s = Self.size(name: name, value: value, scale: scale); s.width = min(s.width, bounds.width - 20)
        return CGRect(origin: Self.corner(anchor: anchor, size: s, bounds: bounds), size: s)
    }

    /// Up and to the side with more room, always inside the picture.
    static func corner(anchor: CGPoint, size: CGSize, bounds: CGSize) -> CGPoint {
        let right = anchor.x < bounds.width * 0.55, gap = 34.0
        let x = right ? anchor.x + gap : anchor.x - gap - size.width, y = anchor.y - gap - size.height
        return CGPoint(x: min(max(10, x), max(10, bounds.width - size.width - 10)), y: min(max(10, y), max(10, bounds.height - size.height - 40)))
    }
    var body: some View {
        let r = plate(textScale), size = r.size, at = r.origin
        let copper = Color(cgColor: Paint.copper), near = CGPoint(x: min(max(anchor.x, at.x + 6), at.x + size.width - 6), y: min(max(anchor.y, at.y + 6), at.y + size.height - 6))
        ZStack(alignment: .topLeading) {
            Path { p in p.move(to: anchor); p.addLine(to: near) }.stroke(copper, lineWidth: 1.5)
            Circle().strokeBorder(copper, lineWidth: 1.5).background(Circle().fill(.black.opacity(0.35))).frame(width: 9, height: 9).offset(x: anchor.x - 4.5, y: anchor.y - 4.5)
            ReadingPlate(name: name, value: value, line: past ? Ink.limited : copper.opacity(0.75))
                .frame(width: size.width, height: size.height).offset(x: at.x, y: at.y)
        }
        .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Everything about one part: readings, their source, the five answers and the way to its control.
struct PartCard: View {
    let item: ExplorerItem, now: Date
    var past = false
    var back = "Close"
    var graph: (HistoryMetric) -> Void = { _ in }
    var lane: (() -> Void)?
    let open: (String) -> Void
    let close: () -> Void
    @Environment(\.textScale) private var textScale

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.name).scaledFont(.headline).accessibilityAddTraits(.isHeader)
                Text(item.detail).scaledFont(.caption).foregroundStyle(Ink.muted)
                Spacer()
                if let lane { Button("In Replay", action: lane).controlSize(.small).help("Its lane on the time axis of Replay" + (past ? ", at this same moment." : ".")) }
                if let g = item.graph { Button("Graph…") { graph(g) }.controlSize(.small).help("\(g.title) on the History page") }
                if let w = item.way { Button(w.title) { open(w.page) }.controlSize(.small) }
                Button(back, action: close).controlSize(.small).keyboardShortcut(.cancelAction)      // Esc, wherever the keyboard is on this page
            }
            let columns = textScale > 1.3
            if past {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150 * textScale), spacing: 18, alignment: .topLeading)], alignment: .leading, spacing: 10) { ForEach(item.facts) { fact($0) } }
                small("Source: \(item.source). \(item.note ?? "") What could be changed then is not known; the controls are back with Live.")
            }
            else if columns { VStack(alignment: .leading, spacing: 12) { readings; answers } }
            else { HStack(alignment: .top, spacing: 22) { readings.frame(width: 232, alignment: .leading); answers } }
            if !past, let n = item.note { small(n) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var readings: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(item.facts) { fact($0) }
            small("Source: " + item.source + (item.updated.map { ". Read at " + $0.formatted(date: .omitted, time: .standard) } ?? "") + ".")
        }
    }
    private func fact(_ f: HardwareFact) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            small(f.name + (f.quality.map { $0 == .unavailable ? "" : " · " + $0.word.lowercased() } ?? "") + (f.note.isEmpty ? "" : " · " + f.note))
            Text(f.value).scaledFont(.body.weight(.medium).monospacedDigit()).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
    private var answers: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(DeviceCapability.Question.allCases, id: \.self) { q in
                let f = item.capability[q]
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    AnswerSign(answer: f.answer).signColumn()
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) { Text(q.title + ": ").scaledFont(.callout); Text(f.answer.word).scaledFont(.callout.weight(.semibold)) }
                        if f.answer != .none { small(f.why) }
                    }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("\(q.title): \(f.answer.word). \(f.answer == .none ? "" : f.why)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func small(_ t: String) -> some View { Text(t).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
}

/// Told apart by its shape as well as by its colour.
struct AnswerSign: View {
    let answer: DeviceCapability.Answer
    var body: some View {
        switch answer {
        case .yes: Image(systemName: "checkmark.circle.fill").scaledFont(.system(size: 11)).foregroundStyle(Ink.free)
        case .no: Image(systemName: "xmark.circle").scaledFont(.system(size: 11)).foregroundStyle(Ink.muted)
        case .open: Image(systemName: "circle.dotted").scaledFont(.system(size: 11)).foregroundStyle(Ink.limited)
        case .none: Image(systemName: "minus").scaledFont(.system(size: 9)).foregroundStyle(Ink.muted)
        }
    }
}

/// The same facts in rows. At the largest text sizes each part becomes a small list of its own.
struct ExplorerTable: View {
    let items: [ExplorerItem], chosen: String?
    /// The five answers are about now, so beside readings of the past there are none.
    var past = false
    /// The row the keyboard came back to.
    var resting: String?
    var spoken: AccessibilityFocusState<String?>.Binding
    /// What opens under the chosen row, so that the answer stands where the question was asked.
    let card: (ExplorerItem) -> PartCard
    let act: (String) -> Void
    @Environment(\.textScale) private var textScale

    var body: some View {
        if textScale > 1.3 {
            VStack(alignment: .leading, spacing: 12) { ForEach(items) { i in button(i) { stacked(i) }; if chosen == i.id { opened(i) } } }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                columns { head("Part") } now: { head(past ? "At this moment" : "Now") } answer: { head($0.short) }.padding(.vertical, 4).accessibilityHidden(true)
                ForEach(items) { i in
                    Divider()
                    button(i) { row(i).padding(.vertical, 5) }
                    if chosen == i.id { opened(i) }
                }
            }
            Text(past ? "What was read at this moment, from PerfLimiter’s own history. The parts are those this Mac has now." : "Found: this Mac has it. Read: it gives a reading. Change: this version may set it. Effect and Back: measured on this Mac by Settings → Check. A dotted circle means not yet; a dash means the question does not apply. Choose a part for the reasons.")
                .scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
    /// The same widths in every row: the readings take what they need, the names the rest.
    private func columns(@ViewBuilder _ part: () -> some View, @ViewBuilder now: () -> some View, answer: @escaping (DeviceCapability.Question) -> some View) -> some View {
        HStack(alignment: .center, spacing: 10) {
            part().frame(maxWidth: .infinity, alignment: .leading)
            now().frame(minWidth: 150 * textScale, maxWidth: (past ? 330 : 200) * textScale, alignment: .leading)
            if !past { HStack(spacing: 2) { ForEach(DeviceCapability.Question.allCases, id: \.self) { answer($0).frame(width: 45 * textScale) } } }
        }
    }
    private func row(_ i: ExplorerItem) -> some View {
        columns {
            VStack(alignment: .leading, spacing: 0) {
                Text(i.name).scaledFont(.callout.weight(chosen == i.id ? .semibold : .medium)).fixedSize(horizontal: false, vertical: true)
                if !past { Text(i.source).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
            }
        } now: {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(i.facts) { f in
                    // A narrow page puts the name under its value; neither is ever cut.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) { figure(f); called(f) }.fixedSize()
                        VStack(alignment: .leading, spacing: 0) { figure(f); called(f) }
                    }
                    if !f.note.isEmpty { Text(f.note).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
                }
            }
        } answer: { q in AnswerSign(answer: i.capability[q].answer).help(i.capability[q].why) }
    }
    private func figure(_ f: HardwareFact) -> some View { Text(f.shown).scaledFont(.callout.monospacedDigit()).fixedSize(horizontal: false, vertical: true) }
    private func called(_ f: HardwareFact) -> some View { Text(past && f.value == MachinePast.nothing ? "" : f.name.lowercasedFirst).scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
    private func opened(_ i: ExplorerItem) -> some View {
        card(i).padding(12).background(FanInk.fan.opacity(0.08), in: RoundedRectangle(cornerRadius: LookSize.control))
            .background(Reveal().accessibilityHidden(true)).padding(.vertical, 6).id(i.id)
    }
    private func head(_ t: String) -> some View { Text(t).scaledFont(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.muted).fixedSize() }
    static func words(_ i: ExplorerItem, past: Bool = false) -> String {
        i.facts.map { "\($0.name): \($0.shown)" + ($0.note.isEmpty ? "" : " (\($0.note))") }.joined(separator: ", ") + ". Source: \(i.source). "
            + (past ? "" : DeviceCapability.Question.allCases.map { "\($0.title): \(i.capability[$0].answer.word)" }.joined(separator: ". "))
    }
    private func button<V: View>(_ i: ExplorerItem, @ViewBuilder _ label: () -> V) -> some View {
        Button { act(i.id) } label: { label().frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .background { if chosen == i.id { RoundedRectangle(cornerRadius: LookSize.small).fill(FanInk.fan.opacity(0.16)).padding(.horizontal, -5) } }
            .overlay { if resting == i.id { RoundedRectangle(cornerRadius: LookSize.small).strokeBorder(FanInk.fan, lineWidth: 1.5).padding(.horizontal, -5) } }
            .accessibilityElement(children: .ignore).accessibilityAddTraits(chosen == i.id ? [.isButton, .isSelected] : .isButton)
            .accessibilityLabel(i.name).accessibilityValue(Self.words(i, past: past)).accessibilityAction { act(i.id) }.accessibilityFocused(spoken, equals: i.id)
    }
    private func stacked(_ i: ExplorerItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(i.name).scaledFont(.callout.weight(.semibold))
            ForEach(i.facts) { f in Text("\(f.name): \(f.shown)" + (f.note.isEmpty ? "" : " (\(f.note))")).scaledFont(.callout).fixedSize(horizontal: false, vertical: true) }
            if !past { ForEach(DeviceCapability.Question.allCases, id: \.self) { q in
                HStack(alignment: .firstTextBaseline, spacing: 6) { AnswerSign(answer: i.capability[q].answer).signColumn(); Text("\(q.title): \(i.capability[q].answer.word)").scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
            } }
            Divider()
        }
    }
}

/// Brings what just opened, and the row above it, into the visible part of the page: no farther than needed, and only once.
struct Reveal: NSViewRepresentable {
    /// False: its head is enough, so that the picture above it stays in sight.
    var whole = true
    final class Spot: NSView {
        var whole = true
        static let above = 64.0
        private var done = false
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            guard !done, window != nil, bounds.height > 1 else { return }
            done = true
            RunLoop.main.perform { [weak self] in              // when the rows below have made room
                MainActor.assumeIsolated {
                    guard let self, let page = self.enclosingScrollView else { return }
                    self.scrollToVisible(NSRect(x: 0, y: -Self.above, width: 1, height: min((self.whole ? self.bounds.height : 90) + Self.above + 8, page.contentView.bounds.height)))
                }
            }
        }
    }
    func makeNSView(context: Context) -> Spot { let v = Spot(); v.whole = whole; return v }
    func updateNSView(_ v: Spot, context: Context) {}
}

private extension String {
    /// "Busy" → "busy", but "CPU" stays.
    var lowercasedFirst: String { count > 1 && self[index(after: startIndex)].isUppercase ? self : prefix(1).lowercased() + dropFirst() }
}
