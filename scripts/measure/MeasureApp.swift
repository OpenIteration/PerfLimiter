// MeasureApp.swift: drives the real app model and the real views, and measures them.
//
// This file is not part of the app. scripts/measure/prepare.py puts it into a private copy of the
// sources, for each version that is compared, and makes the same few changes in every copy: the
// helper's name is replaced and every call to it ends here, nothing is registered to open at login,
// and main.swift starts this instead of the menu-bar app. So there is no menu-bar item, and the two
// windows below are borderless, outside every screen, and checked for that before anything is timed.
import SwiftUI
import AppKit
import Darwin
import PerfLimiterCore
import PerfLimiterShared

@MainActor
enum MeasureApp {
    // MARK: the stand-in for the helper

    nonisolated private static let lock = NSLock()
    nonisolated(unsafe) private static var statusAsks = 0
    nonisolated(unsafe) private static var telemetryAsks = 0
    nonisolated private static let helperAnswer = HelperStatus().json()

    /// Answers like a helper that holds nothing: the same decoding, no connection.
    nonisolated static func status(_ done: @escaping (HelperStatus?) -> Void) {
        lock.lock(); statusAsks += 1; lock.unlock()
        let once = Once(done)
        DispatchQueue.global().async { once(HelperStatus.from(helperAnswer)) }
    }
    /// No answer, so the app takes the reading itself: the work is counted, whoever does it in real use.
    nonisolated static func telemetry(_ done: @escaping (TelemetrySample?) -> Void) {
        lock.lock(); telemetryAsks += 1; lock.unlock()
        DispatchQueue.main.async { done(nil) }
    }
    private static func asks() -> (status: Int, telemetry: Int) { lock.lock(); defer { lock.unlock() }; return (statusAsks, telemetryAsks) }

    // MARK: windows nobody sees

    /// Says it is visible while `shown`, as a window on a screen would, but stays outside every screen.
    final class OffScreen: NSWindow {
        var shown = false
        override var occlusionState: NSWindow.OcclusionState { shown ? .visible : [] }
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }

        convenience init<V: View>(_ view: V) {
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            let size = host.fittingSize
            self.init(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                      styleMask: [.borderless], backing: .buffered, defer: false)
            isReleasedWhenClosed = false; ignoresMouseEvents = true; isExcludedFromWindowsMenu = true
            collectionBehavior = [.transient, .ignoresCycle]
            appearance = NSAppearance(named: .darkAqua)
            contentView = host
        }
        func show(_ on: Bool) {
            shown = on
            if on {
                orderFrontRegardless()
                if NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) { orderOut(nil); MeasureApp.stop("a window touched a screen") }
            } else { orderOut(nil) }
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self)
        }
        /// Lays out and draws everything into a bitmap, as the pictures for the README are made.
        func draw() {
            guard let v = contentView else { return }
            if v.fittingSize != frame.size { setContentSize(v.fittingSize) }
            v.layoutSubtreeIfNeeded()
            if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: rep); lastPicture = rep }
        }
        var lastPicture: NSBitmapImageRep?
    }

    // MARK: numbers

    private static let env = ProcessInfo.processInfo.environment
    private static func say(_ key: String, _ value: Double) { print("\(key)\t\(value)"); fflush(stdout) }
    nonisolated static func stop(_ why: String) -> Never { FileHandle.standardError.write(Data("MEASURE STOPPED: \(why)\n".utf8)); exit(3) }

    private static func wall() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e6 }
    /// CPU time of the main thread (this code runs on it).
    private static func mainCPU() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }

    private struct Use { var cpuMs = 0.0, instructions = 0.0, wakeups = 0.0, footprintMB = 0.0, peakMB = 0.0, childMs = 0.0, main = 0.0, at = 0.0 }
    private static let tick: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e6 }()
    private static func use() -> Use {
        var u = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &u) { p in p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        guard ok == 0 else { stop("proc_pid_rusage failed") }
        return Use(cpuMs: Double(u.ri_user_time + u.ri_system_time) * tick, instructions: Double(u.ri_instructions) / 1e6,
                   wakeups: Double(u.ri_pkg_idle_wkups + u.ri_interrupt_wkups), footprintMB: Double(u.ri_phys_footprint) / 1_048_576, peakMB: Double(u.ri_lifetime_max_phys_footprint) / 1_048_576,
                   childMs: Double(u.ri_child_user_time + u.ri_child_system_time) * tick, main: mainCPU(), at: wall())
    }
    private static func threads() -> Double {
        var list: thread_act_array_t?, n: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &n) == KERN_SUCCESS, let list else { return -1 }
        for i in 0..<Int(n) { mach_port_deallocate(mach_task_self_, list[i]) }
        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: list), vm_size_t(Int(n) * MemoryLayout<thread_t>.stride))
        return Double(n)
    }
    private static func files() -> Double {
        let room = Int(proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, nil, 0))
        var buffer = [UInt8](repeating: 0, count: room + 4096)
        return Double(Int(proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, &buffer, Int32(buffer.count))) / MemoryLayout<proc_fdinfo>.stride)
    }
    private static func ports() -> Double {
        var names: mach_port_name_array_t?, n: mach_msg_type_number_t = 0, types: mach_port_type_array_t?, tn: mach_msg_type_number_t = 0
        guard mach_port_names(mach_task_self_, &names, &n, &types, &tn) == KERN_SUCCESS, let names, let types else { return -1 }
        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: names), vm_size_t(Int(n) * 4))
        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: types), vm_size_t(Int(tn) * 4))
        return Double(n)
    }
    private static func holdings(_ name: String) {
        var heap = malloc_statistics_t(); malloc_zone_statistics(nil, &heap)
        let u = use()
        say("\(name).memoryMB", u.footprintMB); say("\(name).peakMB", u.peakMB); say("\(name).inUseMB", Double(heap.size_in_use) / 1_048_576)
        say("\(name).threads", threads()); say("\(name).files", files()); say("\(name).ports", ports())
    }
    /// Milliseconds since macOS started this process.
    private static func sinceStart() -> Double {
        var k = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &k, &size, nil, 0) == 0 else { stop("sysctl failed") }
        let s = k.kp_proc.p_starttime
        return (Date().timeIntervalSince1970 - Double(s.tv_sec) - Double(s.tv_usec) / 1e6) * 1000
    }
    private static func rest(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    private static func median(_ v: [Double]) -> Double { let s = v.sorted(); return s.isEmpty ? .nan : s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2 }

    // MARK: the run

    static func run() {
        // Refuse to go on unless everything the app writes lands in the private home.
        func plain(_ p: String) -> String { URL(fileURLWithPath: p).resolvingSymlinksInPath().path + "/" }      // /var and /private/var are one place
        guard let given = env["CFFIXED_USER_HOME"], !given.isEmpty, HelperClient.readOnly else { stop("not a read-only run with its own home") }
        let home = plain(given), support = plain(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path)
        guard support.hasPrefix(home) else { stop("the home folder is not private: \(support)") }
        guard PL.machService != "com.perflimiter." + "helper" else { stop("the real helper's name is still in this copy") }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)
        say("launch.mainMs", sinceStart())
        let model = Shared.model
        say("launch.modelMs", sinceStart())
        guard plain(model.historyFiles.directory).hasPrefix(home) else { stop("the history is not in the private home") }
        model.helperOutdated = false                       // there is no bundle here to compare the helper with
        Task { @MainActor in await measure(model); exit(0) }
        app.run()
    }

    private static func measure(_ model: AppModel) async {
        var readings = 0
        let first = model.sample.date
        let sink = model.$sample.dropFirst().sink { _ in readings += 1 }
        defer { sink.cancel() }
        while model.sample.date == first { await rest(0.002) }
        say("launch.firstReadingMs", sinceStart())
        let started = use()
        say("launch.cpuMs", started.cpuMs); say("launch.instructionsM", started.instructions)

        let idle = Double(env["PLM_SECONDS"] ?? "") ?? 60, settle = Double(env["PLM_SETTLE"] ?? "") ?? 8
        let pages = (env["PLM_PAGES"] ?? "general").split(separator: ",").map(String.init)
        let hasReplay = pages.contains("replay")
        await rest(settle)
        holdings("afterLaunch")

        /// What a stretch of doing nothing costs.
        func watch(_ name: String) async {
            await rest(settle)
            let a = use(), before = asks(), n = readings
            await rest(idle)
            let b = use(), after = asks(), s = (b.at - a.at) / 1000, per = 60 / s
            say("\(name).cpuMsPerMin", (b.cpuMs - a.cpuMs) * per); say("\(name).instructionsMPerMin", (b.instructions - a.instructions) * per)
            say("\(name).mainMsPerMin", (b.main - a.main) * per); say("\(name).childMsPerMin", (b.childMs - a.childMs) * per)
            say("\(name).wakeupsPerMin", (b.wakeups - a.wakeups) * per); say("\(name).readingsPerMin", Double(readings - n) * per)
            say("\(name).helperReadingsPerMin", Double(after.telemetry - before.telemetry) * per)
            say("\(name).helperStatusPerMin", Double(after.status - before.status) * per)
            say("\(name).memoryMB", b.footprintMB); say("\(name).peakMB", b.peakMB)
        }

        // Closed, then with a reading in the menu bar: the history is recorded in both, but more often in the second.
        await watch("closed")
        model.menuBarStyle = "cpugpu"
        await watch("recording")
        let f0 = wall(); model.flushHistory(); say("history.flushMs", wall() - f0)
        model.menuBarStyle = "icon"

        let panel = OffScreen(PopoverView().environmentObject(model))
        let settings = OffScreen(SettingsView().environmentObject(model))
        /// Opens a window and draws it. Wall time holds up to 1 ms of waiting for the app to notice.
        func open(_ w: OffScreen, _ isOpen: () -> Bool, picture: Bool = true) async -> (ms: Double, cpu: Double) {
            let t = wall(), c = mainCPU()
            w.show(true)
            var tries = 0
            while !isOpen() { await rest(0.0005); tries += 1; if tries > 4000 { stop("a view did not notice that it is shown") } }
            if picture { w.draw() } else { w.contentView?.layoutSubtreeIfNeeded() }
            return (wall() - t, mainCPU() - c)
        }
        func close(_ w: OffScreen, _ isOpen: () -> Bool) async {
            w.show(false)
            while isOpen() { await rest(0.0005) }
        }
        let panelOpen = { model.panelVisible }, settingsOpen = { model.settingsVisible }

        let p = await open(panel, panelOpen)
        say("draw.panel.firstMs", p.ms); say("draw.panel.firstCPUMs", p.cpu)
        keep(panel, "panel")
        await watch("panel")
        // One reading with the panel on screen, and what it makes the main thread do.
        await sampleCost(model, "samplePanel")
        await close(panel, panelOpen)

        for page in hasReplay ? ["history", "replay"] : ["history"] {
            model.settingsTab = page
            let o = await open(settings, settingsOpen)
            say("draw.open-\(page).firstMs", o.ms)
            await watch(page)
            keep(settings, "idle-\(page)")
            await close(settings, settingsOpen)
        }
        await rest(1)
        await sampleCost(model, "sampleClosed")

        // Drawing, with the app's own timer held still so no reading falls into a measurement.
        hold(model)
        var ms: [Double] = [], cpu: [Double] = []
        for _ in 0..<7 {
            let o = await open(panel, panelOpen); hold(model); ms.append(o.ms); cpu.append(o.cpu)
            await rest(0.3); await close(panel, panelOpen); hold(model); await rest(0.2)
        }
        say("draw.panel.ms", median(ms)); say("draw.panel.cpuMs", median(cpu))
        model.settingsTab = "general"
        _ = await open(settings, settingsOpen); hold(model)
        for page in pages {
            ms = []; cpu = []; var work: [Double] = []
            for i in 0..<5 {
                model.settingsTab = page == "general" ? "about" : "general"; settings.draw(); await rest(0.5); settings.draw(); await rest(0.1)
                let t = wall(), c = mainCPU(), w = use().instructions
                model.settingsTab = page
                await Task.yield()
                settings.draw()
                let shown = wall() - t
                if i == 0 { keep(settings, "timed-\(page)", again: false) }
                await rest(0.5)                             // 2.5.0 fades from page to page; the late passes count too
                settings.draw()
                if i == 0 { say("draw.\(page).firstMs", shown); keep(settings, "page-\(page)") } else { ms.append(shown); cpu.append(mainCPU() - c); work.append(use().instructions - w) }
            }
            say("draw.\(page).ms", median(ms)); say("draw.\(page).settledCPUMs", median(cpu)); say("draw.\(page).settledInstructionsM", median(work))
            say("draw.\(page).views", Double(count(settings.contentView)))
        }
        #if PL_REPLAY
        for (name, range) in [("quarter", HistoryRange.quarter), ("day", .day), ("week", .week), ("month", .month)] {
            model.settingsTab = "replay"; model.replay.choose(range); model.replay.backToLive(); settings.draw(); await rest(0.4); settings.draw()
            ms = []; cpu = []
            for i in 0..<60 {
                let t = wall(), c = mainCPU()
                model.replay.drag(to: 0.2 + 0.6 * Double(i) / 60)
                await Task.yield()
                settings.contentView?.layoutSubtreeIfNeeded(); settings.displayIfNeeded()
                ms.append(wall() - t); cpu.append(mainCPU() - c)
                await rest(0.004)
            }
            ms.sort()
            say("drag.\(name).ms", median(ms)); say("drag.\(name).p95Ms", ms[56]); say("drag.\(name).cpuMs", median(cpu))
            model.replay.backToLive()
        }
        model.replay.choose(.quarter)
        #endif
        await close(settings, settingsOpen)

        // The same two windows a hundred times, as the menu-bar app keeps and reuses them.
        for i in 1...100 {
            _ = await open(panel, panelOpen, picture: false); await rest(0.03); await close(panel, panelOpen)
            model.settingsTab = pages[i % pages.count]
            _ = await open(settings, settingsOpen, picture: false); await rest(0.03); await close(settings, settingsOpen)
            if i == 20 || i == 60 { await rest(3); holdings("afterCycles\(i)") }
        }
        await rest(settle)
        holdings("afterCycles100")
    }

    /// How much there is on a page, as the number of AppKit views under it.
    private static func count(_ v: NSView?) -> Int { v.map { 1 + $0.subviews.reduce(0) { $0 + count($1) } } ?? 0 }

    /// The timer is made anew when the pace changes, so this is called again after every opening and closing.
    private static func hold(_ model: AppModel) { model.timer?.fireDate = .distantFuture }

    private static func sampleCost(_ model: AppModel, _ name: String) async {
        hold(model)
        await rest(0.5)
        var cpu: [Double] = [], all: [Double] = []
        for _ in 0..<30 {
            let c = mainCPU(), u = use()
            model.tick()
            await rest(0.25)                                // the reading comes back and what shows it is updated
            cpu.append(mainCPU() - c); all.append(use().cpuMs - u.cpuMs)
        }
        say("\(name).mainMs", median(cpu)); say("\(name).mainMaxMs", cpu.max() ?? 0); say("\(name).allMs", median(all))
        model.timer?.fireDate = Date().addingTimeInterval(model.timer?.timeInterval ?? 1)
    }

    /// PLM_PICTURES=<folder>: what was drawn, to see that the views were really there.
    private static func keep(_ w: OffScreen, _ name: String, again: Bool = true) {
        guard let dir = env["PLM_PICTURES"] else { return }
        if again { w.draw() }
        try? w.lastPicture?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }
}
