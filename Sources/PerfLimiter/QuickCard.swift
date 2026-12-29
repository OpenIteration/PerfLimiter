// QuickCard.swift: when the small card beside a running app opens and closes, and what may be changed from it.
//
// Pointing at an app opens it after two seconds and changes nothing. A change belongs to one running copy of one app, known by
// its number and its start time, and is checked again right before it goes out. What was in force before the first change is kept
// until it is saved, put back, or changed somewhere else. The card has no list of its own to send: every budget goes the way of
// the editor, through AppsModel. The GPU limit is one for the whole Mac; the card holds it for one app at a time and lets go of it
// as soon as anybody else moves it.
import SwiftUI
import AppKit
import Combine
import PerfLimiterCore
import PerfLimiterShared

/// One app in one of the two lists.
struct CardTarget: Hashable {
    enum Place { case menu, window }
    let id: ProcessIdentity, place: Place
}

/// Time as the card sees it. The tests move it by hand.
@MainActor struct CardClock {
    var now: () -> Double
    var after: (Double, @escaping @MainActor () -> Void) -> AnyCancellable
    static let real = CardClock(now: { ProcessInfo.processInfo.systemUptime }, after: { s, work in
        let w = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
        return AnyCancellable { w.cancel() }
    })
}

/// Where the card is drawn. The tests have one without a window.
@MainActor protocol CardStage: AnyObject {
    func show(_ card: QuickCard, _ target: CardTarget, beside anchor: NSView?) -> Bool
    func close()
}

@MainActor final class QuickCard: ObservableObject {
    static let wait = 2.0, crossing = 0.3, pace = 0.1
    unowned let apps: AppsModel
    var clock = CardClock.real
    lazy var stage: CardStage = PopoverStage()
    /// Is this still the same running copy? Asked before every change.
    var runs: (ProcessIdentity) -> Bool = { ProcessTable.look($0) != .gone }

    @Published private(set) var open: CardTarget?
    /// The person asked for the GPU slider of this card.
    @Published private(set) var gpuWanted: ProcessIdentity?
    /// What the hand has chosen and nobody was asked for yet.
    @Published private(set) var queued: (id: ProcessIdentity, cores: Double)?
    @Published private(set) var savedNote: String?
    var isOpen: Bool { open != nil }

    private var over: CardTarget?, inCard = false, held = false, typing = false
    private var opening: AnyCancellable?, leaving: AnyCancellable?, sending: AnyCancellable?, tokens: [(NotificationCenter, NSObjectProtocol)] = [], keys: Any?
    private var sentAt = -Double.infinity, finished = false
    private var anchors: [CardTarget: Weak] = [:]
    private struct Weak { weak var view: NSView? }

    init(apps: AppsModel) { self.apps = apps }
    deinit { for (c, t) in tokens { c.removeObserver(t) }; if let keys { NSEvent.removeMonitor(keys) } }

    // MARK: the pointer

    /// The pointer came to the sign and the name of an app.
    func enter(_ t: CardTarget, anchor: NSView? = nil) {
        guard !finished else { return }
        if let anchor { anchors[t] = Weak(view: anchor) }
        watchTheApp()
        over = t; opening = nil
        if open == t { leaving = nil; return }
        opening = clock.after(Self.wait) { [weak self] in
            guard let self, self.over == t else { return }
            self.opening = nil; self.show(t)
        }
    }
    func exit(_ t: CardTarget) {
        guard over == t else { return }
        over = nil; opening = nil; leave()
    }
    func card(inside: Bool) {
        inCard = inside
        if inside { leaving = nil; typing = false } else { leave() }
    }
    /// A slider of the card is held: it stays open, wherever the pointer goes. Letting go sends what was chosen last.
    func hold(_ on: Bool) {
        held = on
        if on { leaving = nil } else { flush(); leave() }
    }
    func typed() { guard isOpen else { return }; typing = true; leaving = nil }

    private func leave() {
        guard isOpen, !held, !typing, !inCard, over == nil || over != open else { return }
        leaving = clock.after(Self.crossing) { [weak self] in
            guard let self, !self.held, !self.typing, !self.inCard, self.over == nil || self.over != self.open else { return }
            self.close()
        }
    }

    // MARK: open and closed

    /// For VoiceOver and the keyboard: the same card, at once.
    func openNow(_ t: CardTarget) { guard !finished else { return }; watchTheApp(); show(t); typing = isOpen }
    func anchor(_ v: NSView, for t: CardTarget) { anchors = anchors.filter { $0.value.view != nil }; anchors[t] = Weak(view: v) }

    private func show(_ t: CardTarget) {
        guard let i = apps.item(t.id), runs(i.id) else { return }
        if open != nil { close() }
        savedNote = nil; inCard = false; held = false; typing = false
        guard stage.show(self, t, beside: anchors[t]?.view) else { return }
        open = t
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] e in
            let taken = MainActor.assumeIsolated { self?.met(e) == true }
            return taken ? nil : e
        }
    }
    /// Escape closes the card and nothing else. A click somewhere else closes it and is a click as ever.
    private func met(_ e: NSEvent) -> Bool {
        guard isOpen else { return false }
        let mine = (stage as? PopoverStage).map { $0.window != nil && $0.window === e.window } ?? false
        if e.type == .keyDown {
            if e.keyCode == 53 { close(); return true }
            if mine { typed() }
        } else if !mine, !held { close() }
        return false
    }
    /// The last choice of the hand still goes out; after this nothing waits any more.
    func close() {
        opening = nil; leaving = nil
        flush()
        guard open != nil else { return }
        open = nil; held = false; typing = false; inCard = false; savedNote = nil
        if gpuHold == nil { gpuWanted = nil }
        if let keys { NSEvent.removeMonitor(keys) }; keys = nil
        stage.close()
    }
    /// The list with this row is no longer on screen.
    func gone(_ place: CardTarget.Place) { if over?.place == place { over = nil; opening = nil }; if open?.place == place { close() } }
    /// The row left the list, or was scrolled out of it.
    func gone(_ t: CardTarget) { if over == t { over = nil; opening = nil }; if open == t { close() } }

    private func watchTheApp() {
        guard tokens.isEmpty else { return }
        let w = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            tokens.append((w, w.addObserver(forName: n, object: nil, queue: .main) { [weak self] note in
                let own = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier == getpid()
                MainActor.assumeIsolated { if !own { self?.switchedAway() } }
            }))
        }
        let c = NotificationCenter.default
        tokens.append((c, c.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.opening = nil } }))
    }
    func switchedAway() { opening = nil; if !held { close() } }

    // MARK: the app itself

    private func lost(_ id: ProcessIdentity) {
        if queued?.id == id { queued = nil; sending = nil }
        baselines[id] = nil
        gone(CardTarget(id: id, place: .menu)); gone(CardTarget(id: id, place: .window))
        if gpuWanted == id { gpuWanted = nil }
        if gpuHold?.id == id { giveGPUBack() }
    }
    /// An app quit. Its number may soon belong to another one.
    func ended(pid: pid_t) { for id in known where id.pid == pid { lost(id) } }
    /// Those that still run, as last seen.
    func keep(_ alive: Set<ProcessIdentity>) { for id in known where !alive.contains(id) { lost(id) } }
    func tick() { if let id = gpuHold?.id, !runs(id) { lost(id) } }
    private var known: Set<ProcessIdentity> { Set(baselines.keys).union([open?.id, over?.id, queued?.id, gpuHold?.id, gpuWanted].compactMap { $0 }) }
    /// PerfLimiter quits: nothing goes out from here any more. The helper ends every budget and limit with the app.
    func quitting() { finished = true; opening = nil; leaving = nil; sending = nil; queued = nil; close() }

    // MARK: the CPU budget

    /// What was in force before the first change from the card.
    private struct Baseline {
        var budget: CPUBudget?, ends: Double?, chosen: Double?, original: UUID?
        var mine: Set<UUID> = [], released = false
    }
    private var baselines: [ProcessIdentity: Baseline] = [:]

    /// Why this app cannot have a budget now.
    func cpuBlock(_ i: AppListItem) -> String? { i.lock ?? apps.helperNote }

    /// The budget in cores as the card shows it; nil without one.
    func budget(_ id: ProcessIdentity) -> Double? {
        if let q = queued, q.id == id { return q.cores }
        return apps.managed[id]?.rule?.budget.cores(logicalCPUs: apps.logicalCPUs)
    }
    /// The square root of the share, as in the editor: finer at the small end.
    static func place(_ cores: Double, _ n: Int) -> Double { max(0, min(1, (cores - 0.1) / (Double(n) - 0.1))).squareRoot() }
    static func cores(_ place: Double, _ n: Int) -> Double { snapped(0.1 + place * place * (Double(n) - 0.1), n) }
    static func snapped(_ c: Double, _ n: Int) -> Double { min(Double(n), max(0.1, (c * 10).rounded() / 10)) }

    /// A new budget from a hand or a key. While it moves, one goes out every tenth of a second, and always the last one.
    func choose(_ cores: Double, for id: ProcessIdentity) {
        guard !finished, cores.isFinite, let i = apps.item(id), cpuBlock(i) == nil else { return }
        let c = Self.snapped(cores, apps.logicalCPUs)
        guard c != budget(id) else { return }
        savedNote = nil
        if let q = queued, q.id != id { flush() }
        queued = (id, c)
        let due = sentAt + Self.pace - clock.now()
        if due <= 0 { flush() } else if sending == nil { sending = clock.after(due) { [weak self] in self?.flush() } }
    }
    private func flush() {
        sending = nil
        guard let q = queued else { return }
        queued = nil
        guard !finished, runs(q.id), let i = apps.item(q.id), cpuBlock(i) == nil, case .success(let b) = CPUBudget.make(q.cores, .cores, logicalCPUs: apps.logicalCPUs) else { return }
        guard apps.managed[q.id]?.rule?.budget.cores(logicalCPUs: apps.logicalCPUs) != q.cores else { return }
        remember(q.id)
        sentAt = clock.now()
        let m = apps.managed[q.id], left = end(m)
        if let r = apps.setQuick(i, budget: b, endsAt: m?.rule == nil ? nil : left, chosen: m?.seconds) { baselines[q.id]?.mine.insert(r.id); baselines[q.id]?.released = false }
        else if baselines[q.id]?.mine.isEmpty == true { baselines[q.id] = nil }
    }
    private func end(_ m: ManagedApp?) -> Double? {
        guard let r = m?.rule, let s = r.seconds else { return nil }
        return m?.endsAt ?? (apps.ruleChangedAt[r.target.main] ?? AppsModel.clock()) + s
    }
    private func remember(_ id: ProcessIdentity) {
        if owns(id) { return }
        let m = apps.managed[id]
        baselines[id] = Baseline(budget: m?.rule?.budget, ends: end(m), chosen: m?.seconds, original: m?.rule?.id)
    }
    /// Nobody else changed or ended the budget since the card did.
    private func owns(_ id: ProcessIdentity) -> Bool {
        guard let b = baselines[id] else { return false }
        guard let r = apps.managed[id]?.rule else { return b.released }
        return b.mine.contains(r.id) || r.id == b.original
    }
    func canReset(_ id: ProcessIdentity) -> Bool { gpuHold?.id == id || (owns(id) && !(baselines[id]?.mine.isEmpty == true && baselines[id]?.released == false)) }

    /// Ends the budget the usual way.
    func noLimit(_ id: ProcessIdentity) {
        queued = nil; sending = nil; savedNote = nil
        guard !finished, runs(id), apps.managed[id]?.rule != nil else { return }
        remember(id)
        let b = baselines[id]
        apps.release(id, keepingEdits: true)
        baselines[id] = b; baselines[id]?.released = true
    }
    /// Back to what was in force before the card, in one step. A change made anywhere else since then stays.
    func reset(_ id: ProcessIdentity) {
        queued = nil; sending = nil; savedNote = nil
        if gpuHold?.id == id { giveGPUBack() }
        guard !finished, runs(id), let i = apps.item(id), owns(id), let b = baselines[id] else { baselines[id] = nil; return }
        if let budget = b.budget, b.ends.map({ $0 > AppsModel.clock() }) ?? true {
            guard cpuBlock(i) == nil else { return }
            if apps.managed[id]?.rule?.id != b.original || apps.managed[id]?.rule == nil { _ = apps.setQuick(i, budget: budget, endsAt: b.ends, chosen: b.chosen) }
        } else { apps.release(id, keepingEdits: true) }
        baselines[id] = nil
    }
    /// Released somewhere else, one app or all of them: nothing of the card comes after that.
    func released(_ id: ProcessIdentity) { if queued?.id == id { queued = nil; sending = nil }; baselines[id] = nil }

    enum State: Equatable { case none, pending, accepted, limitedByMac(Double?), failed(String) }
    func state(_ id: ProcessIdentity) -> State {
        if queued?.id == id { return .pending }
        guard let m = apps.managed[id] else { return .none }
        if m.sending { return .pending }
        if let n = m.note { return .failed(n) }
        guard m.rule != nil else { return .none }
        switch m.status?.state {
        case .limitedByMac: return .limitedByMac(m.status?.effectiveCores)
        case .failed, .refused: return .failed(m.status?.note ?? "")
        default: return .accepted
        }
    }

    // MARK: saving

    func canSave(_ i: AppListItem) -> Bool {
        guard !i.bundleID.isEmpty, queued?.id != i.id, let m = apps.managed[i.id], let r = m.rule, !m.sending, m.accepted == r else { return false }
        return apps.saved[i.bundleID]?.budget != r.budget
    }
    func save(_ i: AppListItem) {
        guard runs(i.id), canSave(i), apps.saveBudget(i) else { return }
        baselines[i.id] = nil                     // from now on this is what it goes back to
        savedNote = "Saved. It is a preference: it applies when you use it, or at launch if that is on."
    }

    /// Whether the budget in force is only for this running copy, or the one that is saved for the app.
    enum Kept: String { case temporary = "Temporary", saved = "Saved" }
    func kept(_ i: AppListItem) -> Kept? {
        guard let b = budget(i.id) else { return nil }
        guard queued?.id != i.id, !i.bundleID.isEmpty, let s = apps.saved[i.bundleID]?.budget else { return .temporary }
        return s.cores(logicalCPUs: apps.logicalCPUs) == b ? .saved : .temporary
    }

    // MARK: a profile for the app

    /// The first profile that is for this app in front.
    func profile(for i: AppListItem) -> Profile? { i.bundleID.isEmpty ? nil : apps.app.profiles.settings.profiles.first { $0.frontApp == i.bundleID } }
    func canMakeProfile(_ i: AppListItem) -> Bool { !finished && !i.bundleID.isEmpty && profile(for: i) == nil && apps.app.profiles.settings.profiles.count < 20 }
    /// Writes down the levels of now for the time this app is in front. It puts nothing on: choosing by itself, and the GPU limit in it, are switched on in Profiles.
    func makeProfile(_ i: AppListItem) {
        guard canMakeProfile(i) else { return }
        let l = apps.app.profiles.levelsNow
        apps.app.profiles.change { $0.append(Profile(id: UUID().uuidString, name: i.name, cpu: l.on ? l.cpu : 100, gpu: l.on ? (l.linked ? l.cpu : l.gpu) : 100, frontApp: i.bundleID)) }
    }

    // MARK: the GPU limit of the whole Mac

    struct GPUHold: Equatable { let id: ProcessIdentity, name: String; let before: Int; var level: Int }
    @Published private(set) var gpuHold: GPUHold?
    private var gpuWriting = false, gpuSinks: Set<AnyCancellable> = []

    struct GPUBlock: Equatable { let why: String; var button: String?, page: String? }
    /// Why the limit cannot be moved from here without changing something else, and where to go for it.
    func gpuBlock(for id: ProcessIdentity?) -> GPUBlock? {
        if !apps.app.chip.hasGPUPowerCap { return .init(why: "This Mac’s GPU takes no power limit.") }
        if let h = gpuHold, let id, h.id != id { return .init(why: "\(h.name) already has the GPU limit for as long as it runs. Reset it there first.") }
        return apps.app.limitBlock
    }
    /// The person wants to move the limit of the whole Mac. This shows the slider, or first the question; it changes nothing.
    func wantGPU(_ on: Bool, for id: ProcessIdentity) {
        guard on else { gpuWanted = nil; return }
        guard gpuBlock(for: id) == nil else { return }
        gpuWanted = id
        _ = apps.app.mayUse(.gpuPower)
    }
    func gpuShown(_ id: ProcessIdentity) -> Bool { gpuWanted == id && gpuBlock(for: id) == nil && apps.app.consent.permits(.gpuPower, handingBack: false) }
    func setGPU(_ level: Int, for id: ProcessIdentity) {
        let m = apps.app, v = LimitConfig.clampLevel(level)
        guard !finished, gpuShown(id), runs(id), let i = apps.item(id), v != m.config.gpuLevel else { return }
        if gpuHold == nil { gpuHold = GPUHold(id: id, name: i.name, before: m.config.gpuLevel, level: v); watchTheLimit() } else { gpuHold?.level = v }
        gpuWriting = true; m.setGPU(v); gpuWriting = false
        if m.config.gpuLevel != v { gpuHold = nil }
    }
    /// Any other hand on the limit, or limits switched off, and the card has nothing to give back.
    private func watchTheLimit() {
        guard gpuSinks.isEmpty else { return }
        apps.app.$config.dropFirst().sink { [weak self] c in
            guard let self, !self.gpuWriting, let h = self.gpuHold else { return }
            if c.gpuLevel != h.level || !c.enabled || c.linked || c.wantsOverclock { self.gpuHold = nil }
        }.store(in: &gpuSinks)
        apps.app.$optimizeOn.dropFirst().sink { [weak self] on in if on { self?.gpuHold = nil } }.store(in: &gpuSinks)
    }
    private func giveGPUBack() {
        guard let h = gpuHold else { return }
        let m = apps.app, free = gpuBlock(for: h.id) == nil && m.config.gpuLevel == h.level
        gpuHold = nil; gpuWanted = nil
        guard free, !finished else { return }
        gpuWriting = true; m.setGPU(h.before); gpuWriting = false
    }
}

// MARK: - the popover

@MainActor final class PopoverStage: NSObject, CardStage, NSPopoverDelegate {
    private var popover: NSPopover?
    private weak var card: QuickCard?
    var window: NSWindow? { popover?.contentViewController?.view.window }

    func show(_ card: QuickCard, _ target: CardTarget, beside anchor: NSView?) -> Bool {
        guard let anchor, let w = anchor.window, w.isVisible, !anchor.visibleRect.isEmpty else { return false }
        self.card = card
        let room = (w.screen ?? .main)?.visibleFrame.size ?? CGSize(width: 1000, height: 800), p = NSPopover()
        let host = FirstClickHost(rootView: QuickCardView(apps: card.apps, card: card, id: target.id, room: CGSize(width: room.width - 48, height: room.height - 48)).environmentObject(card.apps.app))
        let c = NSViewController(); c.view = host
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        p.contentViewController = c; p.behavior = .applicationDefined; p.delegate = self
        p.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        p.contentSize = host.fittingSize
        p.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: target.place == .menu ? .minX : .maxX)
        popover = p
        return p.isShown
    }
    func close() { let p = popover; popover = nil; p?.delegate = nil; p?.close() }
    func popoverDidClose(_ n: Notification) { popover = nil; card?.close() }
}
/// The card comes up beside a window that keeps the keyboard, and its first click is meant for what it hits.
private final class FirstClickHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
}

// MARK: - the sign and the name in a row

/// Tells the card where the pointer is, only on the sign and the name, and only of this window.
struct HoverArea: NSViewRepresentable {
    let target: CardTarget, card: QuickCard, lit: (Bool) -> Void
    func makeNSView(context: Context) -> Area { let v = Area(); updateNSView(v, context: context); return v }
    func updateNSView(_ v: Area, context: Context) { v.set(target, card, lit) }
    static func dismantleNSView(_ v: Area, coordinator: ()) { v.left() }

    final class Area: NSView {
        private var target: CardTarget?, lit: (Bool) -> Void = { _ in }, inside = false, tokens: [NSObjectProtocol] = []
        private weak var card: QuickCard?
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
        func set(_ t: CardTarget, _ c: QuickCard, _ l: @escaping (Bool) -> Void) {
            lit = l
            if let old = target, old != t { left() }                 // a row of a list is used again for another app
            target = t; card = c; c.anchor(self, for: t)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver); tokens = []
            guard let window else { left(); return }
            if trackingAreas.isEmpty {
                // The panel of the menu bar is used without PerfLimiter being the app in front; its other window is not.
                addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, target?.place == .menu ? .activeAlways : .activeInActiveApp], owner: self))
            }
            tokens.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.left() } })
            if let clip = enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                tokens.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.scrolled() } })
            }
        }
        /// The row moved away under a pointer that stands still.
        func scrolled() {
            if visibleRect.isEmpty { left(); return }
            if inside, let window, !visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) { take(false) }
        }
        override func mouseEntered(with e: NSEvent) { take(true) }
        override func mouseExited(with e: NSEvent) { take(false) }
        func take(_ on: Bool) {
            guard on != inside, let target else { return }
            inside = on; lit(on)
            if on { card?.enter(target, anchor: self) } else { card?.exit(target) }
        }
        func left() { take(false); if let target { card?.gone(target) } }
        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
}

struct RunningAppSign: View {
    static let resting = 0.3, entry = 0.16, grown = 1.05
    let apps: AppsModel, item: AppListItem, place: CardTarget.Place
    var size = 18.0, gap: CGFloat = 7
    var font: ScaledFont? = nil
    /// The keyboard is on this row.
    var chosen = false
    @StateObject private var hover = Hover()
    @MainActor final class Hover: ObservableObject { @Published var on = false }
    @Environment(\.isFocused) private var focused
    @Environment(\.strongContrast) private var strong
    @Environment(\.feelLevel) private var level
    @Environment(\.livelyLook) private var lively
    @Environment(\.colorScheme) private var scheme

    /// Faint at rest, except with more contrast and in the earlier look.
    static func strength(lit: Bool, strong: Bool, lively: Bool = true) -> Double { lit || strong || !lively ? 1 : resting }
    var body: some View {
        let lit = hover.on || focused || chosen
        HStack(spacing: gap) {
            AppIcon(apps: apps, item: item, size: size)
                .opacity(Self.strength(lit: lit, strong: strong, lively: lively))
                .scaleEffect(hover.on && level > .still ? Self.grown : 1)
                .background {
                    if hover.on || focused {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(scheme == .dark ? 0.14 : 0.55))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Rim.light(dark: scheme == .dark), lineWidth: 1))
                            .padding(-3).transition(.opacity).accessibilityHidden(true)
                    }
                }
                .animation(level > .still ? .easeOut(duration: Self.entry) : nil, value: lit)
            Group { if let font { Text(item.name).scaledFont(font) } else { Text(item.name) } }.lineLimit(1).truncationMode(.middle)
        }
        .contentShape(Rectangle())
        .background { HoverArea(target: CardTarget(id: item.id, place: place), card: apps.quick) { [hover] in hover.on = $0 } }
    }
}
