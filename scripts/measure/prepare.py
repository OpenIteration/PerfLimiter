#!/usr/bin/env python3
"""Two small jobs for scripts/measure-app.sh.

  prepare.py patch <source copy>          put MeasureApp.swift into a private copy and cut it off from the helper
  prepare.py seed <home> <source copy>    a made-up week of history, with the figures that version records

A change that does not fit the sources exactly once stops the run: a copy that still knows the real
helper is never built."""
import json, math, os, re, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))


def edit(path, changes):
    text = open(path, encoding="utf-8").read()
    for old, new, wanted in changes:
        n = text.count(old)
        if n != 1 and (wanted or n):
            sys.exit(f"{path}: expected once, found {n} times: {old}")
        text = text.replace(old, new)
    open(path, "w", encoding="utf-8").write(text)


def patch(root):
    app = os.path.join(root, "Sources/PerfLimiter")
    edit(os.path.join(root, "Sources/PerfLimiterShared/Protocol.swift"), [
        ('machService = "com.perflimiter.helper"', 'machService = "com.perflimiter.measure.nobody"', True)])
    edit(os.path.join(app, "HelperClient.swift"), [
        ("private func proxy(_ onError: @escaping (Error) -> Void) -> PerfLimiterHelperProtocol? {",
         "private func proxy(_ onError: @escaping (Error) -> Void) -> PerfLimiterHelperProtocol? {\n        if getpid() > 0 { return nil }", True),
        ("func status(_ done: @escaping (HelperStatus?) -> Void) {",
         "func status(_ done: @escaping (HelperStatus?) -> Void) {\n        if getpid() > 0 { MeasureApp.status(done); return }", True),
        ("func telemetry(_ done: @escaping (TelemetrySample?) -> Void) {",
         "func telemetry(_ done: @escaping (TelemetrySample?) -> Void) {\n        if getpid() > 0 { MeasureApp.telemetry(done); return }", True)])
    edit(os.path.join(app, "AppModel.swift"), [
        ("private var timer: Timer?", "var timer: Timer?", True),
        ("private func tick() {", "func tick() {", True),
        # 2.5.0 registers itself to open at login on its first run.
        ("try? SMAppService.mainApp.register()", "_ = 0", False)])
    edit(os.path.join(app, "HistoryReminder.swift"), [
        # The home folder is private (MeasureApp checks), so the real recording to disk can be measured.
        ('static let historyWritable = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] == nil && !devMode && !measureMode',
         "static let historyWritable = true", True)])
    main = os.path.join(app, "main.swift")
    text = open(main, encoding="utf-8").read()
    start = 'if let dir = ProcessInfo.processInfo.environment["PERFLIMITER_SNAPSHOT_DIR"] {'
    if text.count(start) != 1:
        sys.exit(f"{main}: the start of the app was not found")
    open(main, "w", encoding="utf-8").write(text.replace(start, "if getpid() > 0 { MainActor.assumeIsolated { MeasureApp.run() } } else " + start))
    with open(os.path.join(HERE, "MeasureApp.swift"), encoding="utf-8") as f:
        open(os.path.join(app, "MeasureApp.swift"), "w", encoding="utf-8").write(f.read())


def seed(home, root):
    core = open(os.path.join(root, "Sources/PerfLimiterCore/History.swift"), encoding="utf-8").read()
    folder = os.path.join(home, "Library/Application Support/PerfLimiter")
    os.makedirs(folder, exist_ok=True)
    now = int(time.time()) // 60 * 60
    with open(os.path.join(folder, "history.jsonl"), "w", encoding="utf-8") as f:
        for i in range(7 * 1440 - 5, 0, -1):
            t = now - i * 60
            wave = 0.5 + 0.5 * math.sin(i / 97.0) * math.cos(i / 13.0)
            mean = {"cpuUsage": 8 + 60 * wave, "gpuUsage": 4 + 70 * wave, "cpuPower": 2 + 20 * wave, "gpuPower": 1 + 30 * wave,
                    "systemPower": 12 + 60 * wave, "memoryUsed": 30 + 20 * wave, "temperature": 45 + 30 * wave, "batteryCharge": 50 + 40 * wave}
            if re.search(r"case .*fanSpeed", core):
                mean["fanSpeed"] = 1500 + 2500 * wave
            if re.search(r"case memoryPressure", core):
                mean["memoryPressure"] = 1
            n = 12
            stats = {k: [round(v * 0.8, 2), round(v * 1.2, 2), round(v * n, 2), n] for k, v in mean.items()}
            if "memoryPressure" in stats:
                stats["memoryPressure"] = [1, 1, n, n]
            joules = {k: round(mean[k] * 60, 1) for k in ("systemPower", "cpuPower", "gpuPower")}
            f.write(json.dumps({"b": {"t": t, "seconds": 60, "stats": stats, "joules": joules}}, separators=(",", ":")) + "\n")
            if i % 170 == 0:
                f.write(json.dumps({"e": {"time": t + 7, "kind": "note", "text": f"A made-up note, number {i // 170}."}}) + "\n")


if len(sys.argv) == 3 and sys.argv[1] == "patch":
    patch(sys.argv[2])
elif len(sys.argv) == 4 and sys.argv[1] == "seed":
    seed(sys.argv[2], sys.argv[3])
else:
    sys.exit(__doc__)
