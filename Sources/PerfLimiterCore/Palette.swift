// Palette.swift: finding a page, a control, a setting or an action by a few letters, and saying what
// holds a control back on this Mac. Nothing here knows a view: a result only names a place.
import Foundation

/// One control or group of controls on a page of the Settings window. The page marks it with `.spot(…)`.
public enum PaletteSpot: String, CaseIterable, Sendable {
    case limitSwitch, link, cpuLevel, gpuLevel, sustained, extraBrightness, gpuReference, cpuRules, pausing, background, neverPause, fans
    case login, menuBar, menuBarOrder, menuBarExtras, adapterSound, slowReadings, supportButton, panelReadings, restore, keepAwake, looks, restart, shortcuts, brightnessCeiling, macScreen, macEnergy, changes, removal
    case neuralEngine, memoryWarning, gpuMemory, modelFit, compareRuns, optimize, resumeOptimize, optimizeControls, chargeReminder, batteryNotes, historyLength, historyExport, historyDelete, helperInstall, diagnostics
}

/// What a result does that is not a page. Only what gives something back, or opens a window, is here;
/// everything that changes the Mac is a place to go to instead.
public enum PaletteAction: String, CaseIterable, Sendable { case restore, limitsOff, undo, openApps }

public enum PaletteTarget: Equatable, Sendable {
    case page(String, PaletteSpot?)
    case action(PaletteAction)
    case app(ProcessIdentity)
}

public enum PaletteKind: String, Sendable { case page = "Page", control = "Control", setting = "Setting", action = "Action", app = "App" }

/// What a control needs before it can be used.
public enum PaletteNeed: Equatable, Sendable {
    case helper, gpuCap, fan, battery, xdr, gpuMemory, sustained, idle
    /// The switch above it, “Pause and resume heavy apps”.
    case pausing
    case allowed(ExperimentalControl)
    /// Never possible, with the reason.
    case never(String)
}

public struct PaletteItem: Equatable, Sendable, Identifiable {
    public var id: String, title: String, symbol: String, kind: PaletteKind, target: PaletteTarget
    /// Where it is, in words: the name of the page.
    public var place = ""
    /// Other words people use for it.
    public var words: [String], needs: [PaletteNeed]
    public init(id: String, title: String, symbol: String, kind: PaletteKind, target: PaletteTarget, place: String = "", words: [String] = [], needs: [PaletteNeed] = []) {
        self.id = id; self.title = title; self.symbol = symbol; self.kind = kind; self.target = target; self.place = place; self.words = words; self.needs = needs
    }
    public var page: String? { if case .page(let p, _) = target { return p }; return nil }
    public var spot: PaletteSpot? { if case .page(_, let s) = target { return s }; return nil }
}

// MARK: what holds a control back

/// What is known about this Mac and its helper while the palette is open.
public struct PaletteFacts: Equatable, Sendable {
    public var helper: HelperAccess, gpuCap: Bool, fan: Bool, battery: Bool, xdr: Bool, gpuMemory: Bool, sustained: Bool
    public var allowed: Set<ExperimentalControl>, checking: Bool, pausing: Bool
    /// macOS was updated since the last check, so the helper sets no control that Apple does not document (OSGate).
    public var heldBack: Bool
    public init(helper: HelperAccess = .ready, gpuCap: Bool = true, fan: Bool = true, battery: Bool = true, xdr: Bool = true, gpuMemory: Bool = true, sustained: Bool = true,
                allowed: Set<ExperimentalControl> = Set(ExperimentalControl.allCases), checking: Bool = false, pausing: Bool = true, heldBack: Bool = false) {
        self.helper = helper; self.gpuCap = gpuCap; self.fan = fan; self.battery = battery; self.xdr = xdr; self.gpuMemory = gpuMemory; self.sustained = sustained
        self.allowed = allowed; self.checking = checking; self.pausing = pausing; self.heldBack = heldBack
    }
}

public struct PaletteLimit: Equatable, Sendable {
    /// `notHere`: this Mac cannot do it. `helper`, `busy`: not now. `off`: another switch comes first. `asks`: works, after one question.
    public enum Kind: Sendable { case notHere, helper, busy, off, asks }
    public var kind: Kind, text: String
}

extension PaletteItem {
    /// The one thing to know first: what this Mac cannot do comes before what is only missing now.
    public func limit(_ f: PaletteFacts) -> PaletteLimit? {
        for n in needs {
            switch n {
            case .never(let why): return PaletteLimit(kind: .notHere, text: why)
            case .gpuCap where !f.gpuCap: return PaletteLimit(kind: .notHere, text: "Not on this Mac: its GPU driver takes no power limit.")
            case .fan where !f.fan: return PaletteLimit(kind: .notHere, text: "Not on this Mac: it reports no fan.")
            case .battery where !f.battery: return PaletteLimit(kind: .notHere, text: "Not on this Mac: it reports no battery.")
            case .xdr where !f.xdr: return PaletteLimit(kind: .notHere, text: "Needs an XDR screen; none is connected.")
            default: break
            }
        }
        if needs.contains(.helper), !f.helper.controls {
            let why: String
            switch f.helper {
            case .notInstalled: why = "Needs the helper, which is not installed."
            case .unreadable: why = "Needs a helper that fits this app: update it."
            default: why = "Needs the helper, which does not answer."
            }
            return PaletteLimit(kind: .helper, text: why)
        }
        if needs.contains(.gpuMemory), !f.gpuMemory { return PaletteLimit(kind: .notHere, text: "This helper or this macOS does not offer it.") }
        if needs.contains(.sustained), !f.sustained { return PaletteLimit(kind: .notHere, text: "The installed helper does not offer it.") }
        if f.checking, needs.contains(.idle) || page.map(PaletteItems.waitForCheck.contains) == true { return PaletteLimit(kind: .busy, text: "Waits until the check of this Mac has ended.") }
        // The controls that ask once are the ones Apple does not document.
        let asksOnce = needs.contains { if case .allowed = $0 { return true } else { return false } }
        if f.heldBack, asksOnce { return PaletteLimit(kind: .busy, text: OSGate.reason) }
        if needs.contains(.pausing), !f.pausing { return PaletteLimit(kind: .off, text: "Needs “Pause and resume heavy apps”, the switch above it.") }
        for case .allowed(let c) in needs where !f.allowed.contains(c) { return PaletteLimit(kind: .asks, text: "Experimental: PerfLimiter asks once before it is used.") }
        return nil
    }
}

// MARK: the search

/// The items with their words made comparable once, so that a keystroke only compares.
public struct PaletteIndex: Sendable {
    public let items: [PaletteItem]
    private let titles: [[String]], words: [[[String]]], places: [[String]], names: [String], phrases: [[String]]

    public init(_ items: [PaletteItem]) {
        self.items = items
        titles = items.map { Self.split($0.title) }
        words = items.map { $0.words.map(Self.split) }
        places = items.map { Self.split($0.place) + Self.split($0.kind.rawValue) }
        names = titles.map { Self.telling($0).joined(separator: " ") }
        phrases = words.map { $0.map { Self.telling($0).joined(separator: " ") } }
    }

    /// Small letters without accents; every other sign separates words. "Wi‑Fi" and "wi fi" are the same, and so are "Mac’s" and "macs".
    static func split(_ s: String) -> [String] {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0 != "’" && $0 != "'" }.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Words that tell nothing apart. "On" and "off" are not among them: without its "on", "switch on" would find "Switch limits off".
    private static let small: Set = ["the", "a", "an", "and", "of", "for", "in", "at", "to", "is", "when", "while", "my", "this", "mac", "macs", "perflimiter"]
    static func telling(_ words: [String]) -> [String] {
        let left = words.filter { !small.contains($0) }
        return left.isEmpty ? words : left
    }

    /// Best first. Every word typed must be found, small ones aside; among equals the order of the list stays.
    public func find(_ query: String, most: Int = 12) -> [PaletteItem] {
        let typed = Self.telling(Self.split(query))
        guard !typed.isEmpty, most > 0 else { return [] }
        var found: [(score: Int, at: Int)] = []
        for i in items.indices { if let s = score(typed, i) { found.append((s, i)) } }
        // A guess at a misspelled word is only shown when nothing was really found.
        if found.isEmpty { for i in items.indices { if let s = score(typed, i, guess: true) { found.append((s, i)) } } }
        return found.sorted { $0.score != $1.score ? $0.score > $1.score : $0.at < $1.at }.prefix(most).map { items[$0.at] }
    }

    private func score(_ typed: [String], _ i: Int, guess: Bool = false) -> Int? {
        let title = titles[i], others = words[i]
        var sum = 0
        for t in typed {
            var best = Self.score(t, title, whole: 60, start: 50, inside: 20, guess: guess)
            for o in others { best = max(best, Self.score(t, o, whole: 40, start: 32, inside: 12, guess: guess)) }
            best = max(best, Self.score(t, places[i], whole: 10, start: 8, inside: 0, guess: false))
            if best == 0 { return nil }
            sum += best
        }
        sum /= typed.count
        // The words in the order of the title, from its start, count most; then a phrase people use for it.
        let phrase = typed.joined(separator: " "), name = names[i]
        if name == phrase { sum += 100 } else if name.hasPrefix(phrase) { sum += 40 }
        else if phrases[i].contains(phrase) { sum += 30 }
        else if typed.count == 1, phrase.count > 1, phrase == title.compactMap(\.first).map(String.init).joined() { sum += 20 }
        return sum
    }

    private static func score(_ t: String, _ words: [String], whole: Int, start: Int, inside: Int, guess: Bool) -> Int {
        var best = 0
        for w in words {
            if w == t { return whole }
            if w.hasPrefix(t) { best = max(best, start) }
            else if t.count >= 3, inside > 0, w.contains(t) { best = max(best, inside) }
            else if guess, t.count >= 4, abs(w.count - t.count) <= 1, oneSlip(t, w) { best = max(best, inside / 2) }
        }
        if best == 0, t.count >= 2, inside > 0, words.count == t.count, t == words.compactMap(\.first).map(String.init).joined() { best = inside }
        return best
    }

    /// One letter wrong, missing, too many, or two neighbours swapped.
    static func oneSlip(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        var i = 0
        while i < min(x.count, y.count), x[i] == y[i] { i += 1 }
        let p = x[i...], q = y[i...]
        if p.dropFirst() == q.dropFirst() || p.dropFirst().elementsEqual(q) || p.elementsEqual(q.dropFirst()) { return true }
        return p.count >= 2 && q.count >= 2 && p.first == q.dropFirst().first && p.dropFirst().first == q.first && p.dropFirst(2).elementsEqual(q.dropFirst(2))
    }
}

/// Which row is chosen, moved by the arrow keys. It stays on the list and goes round at its ends.
public struct PalettePick: Equatable, Sendable {
    public private(set) var at = 0
    public init() {}
    public mutating func reset() { at = 0 }
    public mutating func move(_ by: Int, of count: Int) {
        guard count > 0 else { at = 0; return }
        at = ((at + by) % count + count) % count
    }
    public mutating func set(_ i: Int, of count: Int) { at = count > 0 ? min(max(i, 0), count - 1) : 0 }
}
