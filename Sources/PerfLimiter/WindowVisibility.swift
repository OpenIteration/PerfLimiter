// WindowVisibility.swift — draw the menu-bar panel only while it is on screen.
//
// A closed menu-bar panel still exists, and SwiftUI kept laying out, animating and drawing it
// once a second: measured at 26 % of one CPU core with nothing visible. The content is now
// swapped for an empty box of the same size while the window is hidden or fully covered.
import SwiftUI
import AppKit

enum WindowShownRule {
    /// Becoming key means the person is looking at it, even if the occlusion state lags a moment.
    static func shown(closing: Bool, becameKey: Bool, isVisible: Bool, occlusionVisible: Bool) -> Bool {
        !closing && isVisible && (becameKey || occlusionVisible)
    }
}

/// Passes a value on only when it differs from the one before.
struct OnlyChanges {
    private var last: Bool?
    mutating func take(_ v: Bool) -> Bool? {
        guard v != last else { return nil }
        last = v
        return v
    }
}

struct WindowVisibilityReader: NSViewRepresentable {
    /// The window was closed, not only covered.
    var closed: (() -> Void)? = nil
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> Tracker { let v = Tracker(); v.onChange = onChange; v.closed = closed; return v }
    func updateNSView(_ v: Tracker, context: Context) { v.onChange = onChange; v.closed = closed }

    final class Tracker: NSView {
        var onChange: ((Bool) -> Void)?, closed: (() -> Void)?
        private var tokens: [NSObjectProtocol] = []
        private var changes = OnlyChanges()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver); tokens = []
            guard let w = window else { report(false); return }
            let names: [Notification.Name] = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification,
                                              NSWindow.didBecomeMainNotification, NSWindow.willCloseNotification]
            for n in names {
                tokens.append(NotificationCenter.default.addObserver(forName: n, object: w, queue: .main) { [weak self] note in
                    let name = note.name
                    MainActor.assumeIsolated { self?.evaluate(name) }
                })
            }
            evaluate(nil)
        }

        private func evaluate(_ name: Notification.Name?) {
            guard let w = window else { report(false); return }
            let key = name == NSWindow.didBecomeKeyNotification || name == NSWindow.didBecomeMainNotification
            report(WindowShownRule.shown(closing: name == NSWindow.willCloseNotification, becameKey: key, isVisible: w.isVisible,
                                         occlusionVisible: w.occlusionState.contains(.visible)))
            if name == NSWindow.willCloseNotification, let closed { DispatchQueue.main.async(execute: closed) }
        }

        private func report(_ v: Bool) {
            guard changes.take(v) != nil else { return }
            let f = onChange
            DispatchQueue.main.async { f?(v) }
        }

        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
}
