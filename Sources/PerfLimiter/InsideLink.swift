// InsideLink.swift: from a reading to the part of the Mac it belongs to and back, and from Replay's instant into the
// picture. It holds where somebody came from and nothing else; it changes no setting and asks nobody for a reading.
import SwiftUI
import AppKit
import Combine
import PerfLimiterCore

@MainActor final class InsideLink: ObservableObject {
    enum Origin: Equatable { case panel, now }
    struct Ask: Equatable { var reading: MachineReading, origin: Origin, id: Int }
    /// A reading on its way between a page and the picture. In the coordinates of the window.
    struct Flight: Equatable { var title: String, value: String, from: CGRect, to: CGRect?, page: String, id: Int }

    /// The part the Hardware page is to open. It takes it once.
    @Published private(set) var asked: Ask?
    /// The Hardware page shows Replay's instant. Ends when Replay goes back to Live, and when somebody goes to any page but
    /// Replay: whoever comes to Hardware later comes for the Mac as it is.
    @Published private(set) var past = false
    /// The reading on the Now page that gets the keyboard back.
    @Published private(set) var back: MachineReading?
    @Published private(set) var flight: Flight?
    private var count = 0, watch: [AnyCancellable] = []

    /// `pages`: each page of the Settings window as it is opened.
    init(_ replay: ReplayDesk, pages: AnyPublisher<String, Never> = Empty().eraseToAnyPublisher()) {
        watch = [replay.$cursor.sink { [weak self] c in if c == nil { MainActor.assumeIsolated { self?.live() } } },
                 pages.sink { [weak self] p in MainActor.assumeIsolated { self?.opened(p) } }]
    }
    /// The Mac as it is now. Replay keeps its own place.
    func live() { if past { past = false } }
    private func opened(_ page: String) {
        if let f = flight, f.page != page { stop() }
        if page != "hardware", page != "replay" { live() }
    }

    /// A reading of now, so the picture is Live again.
    func ask(_ r: MachineReading, from origin: Origin) {
        live(); count += 1; back = nil
        asked = Ask(reading: r, origin: origin, id: count)
    }
    func take() -> Ask? { defer { if asked != nil { asked = nil } }; return asked }
    func showPast() { asked = nil; back = nil; flight = nil; past = true }
    func goBack(to r: MachineReading) { back = r }
    func isBack() { if back != nil { back = nil } }

    /// The reading leaves its place for a page. If nobody there says where to, it is gone again; it never waits on the page.
    func leave(_ title: String, _ value: String, from: CGRect, to page: String) {
        count += 1
        let id = count
        flight = Flight(title: title, value: value, from: from, to: nil, page: page, id: id)
        Task { [weak self] in try? await Task.sleep(nanoseconds: 900_000_000); if self?.flight?.to == nil { self?.end(id) } }
    }
    static let seconds = 0.40
    func land(at to: CGRect) {
        guard let f = flight, f.to == nil else { return }
        withAnimation(.timingCurve(0.32, 0, 0.16, 1, duration: Self.seconds)) { flight?.to = to } completion: { [weak self] in self?.end(f.id) }
        Task { [weak self] in try? await Task.sleep(nanoseconds: UInt64((Self.seconds + 0.2) * 1e9)); self?.end(f.id) }       // also where nothing is drawn
    }
    /// Another page, another part or closing this one ends it at once.
    func stop() { if flight != nil { flight = nil } }
    private func end(_ id: Int) { if flight?.id == id { flight = nil } }
}

extension AppModel {
    /// From a reading of the panel or of the Now page to its part. The panel is a window of its own, which closes when this one comes to the front.
    func showInside(_ r: MachineReading, from origin: InsideLink.Origin) {
        inside.ask(r, from: origin)
        if origin == .panel { go(to: "hardware", nil) } else { settingsTab = "hardware" }
        say("\(r.title), inside this Mac")
    }
    func showMomentInside() {
        guard !replay.isLive else { return }
        inside.showPast(); settingsTab = "hardware"
        say("Inside this Mac. Replay, the past, \(ReplayTime.full(replay.instant))")
    }
    /// From a part to its lane. Live stays Live, and a moment of the past stays that moment.
    func showLane(_ lane: String) {
        replay.look(at: lane); settingsTab = "replay"
        say("Replay, \(lane)")
    }
}

// MARK: - places

/// Where something is in its window. Asked for when it is needed; nothing follows it.
@MainActor final class Place {
    fileprivate(set) weak var view: NSView?
    private var waiting: (() -> Void)?
    /// At once, or after the layout pass that puts it into its window. A new page is not there yet when it appears.
    func whenThere(_ act: @escaping () -> Void) { if rect == nil { waiting = act } else { waiting = nil; act() } }
    fileprivate func entered() { DispatchQueue.main.async { MainActor.assumeIsolated { if self.rect != nil, let act = self.waiting { self.waiting = nil; act() } } } }
    /// In the window's own coordinates.
    var rect: CGRect? { window(nil) }
    /// A part of this place, given from its upper left corner.
    func window(_ part: CGRect?) -> CGRect? { view.flatMap { v in v.window == nil ? nil : v.convert(part ?? v.bounds, to: nil) } }
    func here(_ inWindow: CGRect) -> CGRect? { view.flatMap { $0.window == nil ? nil : $0.convert(inWindow, from: nil) } }
}
struct PlaceProbe: NSViewRepresentable {
    let place: Place
    final class Spot: NSView {
        weak var place: Place?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { place?.entered() } }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }
    func makeNSView(context: Context) -> Spot { let v = Spot(); v.place = place; place.view = v; return v }
    func updateNSView(_ v: Spot, context: Context) { v.place = place; place.view = v }
}
/// Keeps a `Place` for as long as its view.
@MainActor final class PlaceKeeper: ObservableObject { let place = Place() }

/// The plate a reading stands on beside its part, also while it is on its way there.
struct ReadingPlate: View {
    let name: String, value: String
    var line = Color(cgColor: Paint.copper).opacity(0.75)
    @Environment(\.strongContrast) private var strong
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).scaledFont(.system(size: 10)).foregroundStyle(Ink.muted).lineLimit(1)
            Text(value).scaledFont(.system(size: 13.5, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 9).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor).opacity(strong ? 1 : 0.94), in: RoundedRectangle(cornerRadius: LookSize.control))
        .overlay(RoundedRectangle(cornerRadius: LookSize.control).strokeBorder(line, lineWidth: strong ? 2 : 1))
    }
}

/// Over the whole Settings window and not inside its pages: with another page everything around it is built anew, and
/// the reading is on its way right then. Empty otherwise.
struct ReadingFlight: View {
    @ObservedObject var link: InsideLink
    @StateObject private var over = PlaceKeeper()
    var body: some View {
        ZStack(alignment: .topLeading) {
            PlaceProbe(place: over.place)
            if let f = link.flight, let r = over.place.here(f.to ?? f.from) {
                ReadingPlate(name: f.title, value: f.value).shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                    .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: - on the Now page

/// The step from a graph into the picture, and the place the keyboard comes back to.
struct InsideButton: View {
    @EnvironmentObject var model: AppModel
    let reading: MachineReading, value: String
    var body: some View { InsideSign(link: model.inside, reading: reading, value: value) { model.showInside(reading, from: .now) } }

    static let title = "Show inside this Mac"
    fileprivate static var sign: some View { Image(systemName: "cube.transparent").scaledFont(.system(size: 11, weight: .medium)) }
    /// A graph is one element for VoiceOver, so the button stands over the card and the line under it keeps its room.
    static var room: some View { sign.hidden() }
    var inCorner: some View {
        HStack(spacing: 0) { Text(" ").scaledFont(.system(size: 12, weight: .semibold)).accessibilityHidden(true); self }.padding(10)
    }
}
private struct InsideSign: View {
    @ObservedObject var link: InsideLink
    let reading: MachineReading, value: String, go: () -> Void
    @StateObject private var here = PlaceKeeper()
    @FocusState private var focused: Bool
    @Environment(\.feelLevel) private var level
    @Environment(\.textScale) private var textScale

    /// As large as the plate beside the part, so that it does not change its shape on the way.
    private var plate: CGRect? {
        here.place.rect.map { r in let s = PartTag.size(name: reading.title, value: value, scale: textScale); return CGRect(x: r.maxX - s.width, y: r.midY - s.height / 2, width: s.width, height: s.height) }
    }
    private func act() {
        // The table has no place where a reading stands beside its part.
        if level > .still, !ExplorerDesk.prefersTable, let from = plate { link.leave(reading.title, value, from: from, to: "hardware") } else { link.stop() }
        go()
    }
    var body: some View {
        Button(action: act) { InsideButton.sign.foregroundStyle(Ink.muted).padding(3).contentShape(Rectangle()) }
            .buttonStyle(.plain).padding(-3)
            .focusable().focused($focused)
            .onKeyPress(keys: [.space, .return], phases: .down) { _ in act(); return .handled }
            .help(InsideButton.title).accessibilityLabel("\(reading.title): show inside this Mac")
            .background(PlaceProbe(place: here.place))
            .background { if link.back == reading { BringsIntoView(smoothly: false) } }
            .task(id: link.back) {
                guard link.back == reading else { return }
                try? await Task.sleep(nanoseconds: 60_000_000)          // the page has its rows and has scrolled
                if Task.isCancelled { return }
                focused = true
                if let to = plate { link.land(at: to) } else { link.stop() }
                link.isBack()
            }
    }
}

extension View {
    /// "Copy", and "Show inside this Mac" where the reading has a part there: in the menu and among VoiceOver's actions.
    @ViewBuilder func copyable(_ text: String, inside reading: MachineReading?, _ show: @escaping (MachineReading) -> Void) -> some View {
        if let reading {
            contextMenu { Button("Copy") { Clipboard.write(text) }; Button(InsideButton.title) { show(reading) } }
                .accessibilityAction(named: "Copy") { Clipboard.write(text) }.accessibilityAction(named: InsideButton.title) { show(reading) }
        } else { copyable(text) }
    }
}

// MARK: - the Hardware page

/// The page Live, or following Replay's instant. In the past it has the picture and nothing below it: those rows are
/// about now, and their buttons lead to settings.
struct HardwarePageBody<Rows: View>: View {
    @ObservedObject var link: InsideLink
    @ObservedObject var replay: ReplayDesk
    @EnvironmentObject var model: AppModel
    @ViewBuilder let rows: () -> Rows
    var body: some View {
        VStack(spacing: 0) {
            if link.past { ReplayBanner(desk: replay, now: max(model.sample.date, replay.now), help: "Shows the Mac as it is now.") }
            Form {
                Section { HardwareExplorer(link: link, replay: replay, expert: model.expert) } header: { Text("Inside this Mac") }
                if link.past {
                    Text("The list of fans and devices, with their controls, is about now. It is back with Live.").scaledFont(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                } else { rows() }
            }
            .formStyle(.grouped)
        }
    }
}
