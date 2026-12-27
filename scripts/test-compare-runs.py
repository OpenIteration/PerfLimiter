#!/usr/bin/env python3
"""Checks scripts/llm-benchmark.py and compare-runs-export.py against a pretend model server and a pretend
plctl on this machine. No real limit is set, no real model is asked and no real reading is taken."""
import http.server, importlib.util, json, os, subprocess, sys, tempfile, threading, time, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("export", os.path.join(HERE, "compare-runs-export.py"))
export = importlib.util.module_from_spec(spec); sys.dont_write_bytecode = True; spec.loader.exec_module(export)
spec = importlib.util.spec_from_file_location("bench", os.path.join(HERE, "llm-benchmark.py"))
bench = importlib.util.module_from_spec(spec); spec.loader.exec_module(bench)


def row(level="default", run=1, **change):
    capped = level not in ("default", "100")
    r = dict(kind="llm", record="perflimiter.run.v1", session="0123456789ab", runs_planned=2, level=level, run=run, model="private-model",
             tokens=1500, token_source="usage", complete=True, long_complete=True, long_prompt_tokens=4500, decode_samples=9,
             decode_cap_w=21.0 if capped else None, power_source="ac", tok_per_s=90.0 + run if capped else 100.0 + run,
             long_prefill_tok_per_s=1000.0, decode_chip_w=30.0 if capped else 40.0)
    r.update(change)
    return {k: v for k, v in r.items() if v != "GONE"}


def session(**change):
    """Two runs of two levels; `change` is made to the second row."""
    second = {k: v for k, v in {**row("30", 1), **change}.items() if v != "GONE"}
    return [row("default", 1), second, row("default", 2), row("30", 2)]


def text(rows):
    return "\n".join(json.dumps(r) for r in rows)


class Export(unittest.TestCase):
    def refused(self, rows, part, label=None):
        with self.assertRaises(export.Refused) as c:
            export.convert(rows if isinstance(rows, str) else text(rows), label)
        self.assertIn(part, str(c.exception))

    def test_means_spread_and_no_model_name(self):
        out = export.convert(text(session()))
        self.assertEqual([r["gpuTargetPct"] for r in out["rows"]], [None, 30])
        self.assertEqual(out["rows"][0], dict(gpuTargetPct=None, runs=2, decodeTps=101.5, promptTps=1000.0, chipW=40.0,
                                             decodeTpsSpread=1.0, promptTpsSpread=0.0, chipWSpread=0.0))
        self.assertNotIn("private", json.dumps(out))
        self.assertEqual(out["cohort"], "session-0123456789ab")

    def test_what_cannot_be_vouched_for_is_refused(self):
        for change, part in [
            (dict(record="GONE"), "Older results"), (dict(token_source="chunks"), "did not report"), (dict(complete=False), "cut off"),
            (dict(long_complete=False), "cut off"), (dict(long_complete="GONE"), "cut off"), (dict(decode_samples=2), "power readings"),
            (dict(decode_cap_w=None), "GPU cap"), (dict(decode_cap_w="changed"), "GPU cap"),
            (dict(decode_cap_w="unknown"), "could not be read"), (dict(level="default", run=2, decode_cap_w="unknown"), "could not be read"), (dict(power_source="battery"), "power sources"),
            (dict(power_source=None), "power sources"), (dict(session="ffffffffffff"), "starts"), (dict(model="other"), "models"),
            (dict(tokens=1400), "differ in length"), (dict(long_prompt_tokens=9000), "differ in length"), (dict(run=2), "interrupted"),
            (dict(tok_per_s=0), "tok_per_s"), (dict(tok_per_s=True), "tok_per_s"), (dict(decode_chip_w="GONE"), "decode_chip_w"), (dict(level="101"), "level"),
        ]:
            with self.subTest(part=part, change=change):
                self.refused(session(**change), part)

    def test_the_cap_has_to_fit_the_level(self):
        def rows(*caps):
            return [row(level, run, runs_planned=1 if len(caps) == 3 else 2, decode_cap_w=cap) for level, run, cap in caps]
        off = ("default", 1, None)
        self.refused(rows(off, ("default", 2, None), ("30", 1, 69.0), ("30", 2, 12.0)), "30 % was held at different")
        self.refused(rows(off, ("30", 1, 69.0), ("50", 1, 40.0)), "50 % was held at a lower")
        export.convert(text(rows(off, ("30", 1, 24.0), ("50", 1, 40.0))))
        export.convert(text(rows(off, ("5", 1, 8.0), ("10", 1, 8.0))))          # both at the lowest cap PerfLimiter sets
        export.convert(text(rows(off, ("default", 2, None), ("30", 1, 24.0), ("30", 2, 24.1))))     # rounded when it was printed

    def test_other_refusals(self):
        self.refused("", "no rows"); self.refused(text(session())[:-5], "cut off or not JSON"); self.refused('{"kind":"gpu"}', "not a row")
        self.refused(session()[:3], "interrupted")
        self.refused([r for r in session() if r["level"] == "30"], "limits off")
        self.refused([dict(r, decode_cap_w=21.0) for r in session()], "GPU cap")       # a cap although limits are off
        self.refused(session(), "label", "/Users/me")


class Server(http.server.BaseHTTPRequestHandler):
    usage = True
    def log_message(self, *a): pass
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        long = len(body["messages"][0]["content"]) > 5000
        self.send_response(200); self.end_headers()
        def say(o): self.wfile.write(b"data: " + (o if isinstance(o, bytes) else json.dumps(o).encode()) + b"\n\n"); self.wfile.flush()
        time.sleep(0.05)
        seconds = 0.05 if body["max_tokens"] <= 32 else 1.0
        for _ in range(10):
            say({"choices": [{"delta": {"content": "two words"}}]}); time.sleep(seconds / 10)
        if self.usage: say({"choices": [], "usage": {"completion_tokens": 40, "prompt_tokens": 4500 if long else 30}})
        say(b"[DONE]")


# Answers `watch` ten times a second with what `set` last asked for; everything else is only noted down.
# Like a Mac without a whole-Mac power reading: "-" in the last column.
PLCTL = r"""#!/bin/sh
echo "$@" >> "$FAKE/calls"
case "$1" in
off) echo none > "$FAKE/cap";;
set) echo 21.0 > "$FAKE/cap";;
watch) i=0; while [ $i -lt 100 ]; do i=$((i+1)); read cap < "$FAKE/cap"; [ "$cap" = none ] && w=40.0 || w=30.0
  echo "${i}s 1 1 1 1 9.0 $cap 0 1 1 50.0 $w -"; sleep 0.1; done;;
esac
"""


class WatchLines(unittest.TestCase):
    def rows(self, *lines):
        w = bench.Watch.__new__(bench.Watch)        # no plctl is started
        w.rows, w.p = [], type("P", (), {"stdout": lines})
        w._read()
        return [dict(r, at=i) for i, r in enumerate(w.rows)]

    def test_a_missing_figure_costs_only_itself(self):
        rows = self.rows("  time   CPU%  cores  CPU W   GPU%  GPU W  cap W  ANE W  P-MHz  GPU-MHz  SoC°C  chipW   sysW",
                         "1s 1 1 ~1.0 1 - none 0 1 1 - ~40.0 -", "2s 1 1 - 1 9.0 21.0 0 1 1 50.0 - 60.0")
        self.assertEqual([{k: r[k] for k in ("cap_w", "gpu_w", "soc_c", "chip_w", "mac_w")} for r in rows],
                         [dict(cap_w=None, gpu_w=None, soc_c=None, chip_w=40.0, mac_w=None),
                          dict(cap_w=21.0, gpu_w=9.0, soc_c=50.0, chip_w=None, mac_w=60.0)])
        self.assertEqual(bench.mean(rows, "chip_w", 2), 40.0)

    def test_only_chip_power_that_was_read_counts(self):
        line = "{}s 1 1 1 1 9.0 none 0 1 1 50.0 {} -".format
        rows = self.rows(line(1, "10.0"), line(2, "40.0"), line(3, "-"), line(4, "42.0"))
        self.assertEqual(bench.decode_power(rows, (0, 9)), dict(decode_samples=2, decode_chip_w=41.0, decode_cap_w=None))
        self.assertEqual(bench.decode_power(self.rows(line(1, "-"), line(2, "-")), (0, 9)), dict(decode_samples=0))

    def test_a_cap_nobody_could_read_is_not_no_cap(self):
        line = "{}s 1 1 1 1 9.0 {} 0 1 1 50.0 40.0 -".format
        for caps in (("?", "?", "?"), ("none", "none", "?"), ("21.0", "21.0", "?")):
            with self.subTest(caps=caps):
                rows = self.rows(*[line(i, c) for i, c in enumerate(caps, 1)])
                self.assertEqual(bench.decode_power(rows, (0, 9))["decode_cap_w"], "unknown")


class WholeWay(unittest.TestCase):
    def benchmark(self, usage):
        Server.usage = usage
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Server)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        with tempfile.TemporaryDirectory() as d:
            for name, body in (("plctl", PLCTL), ("pmset", "#!/bin/sh\necho \"Now drawing from 'AC Power'\"\n")):
                with open(os.path.join(d, name), "w") as f: f.write(body)
                os.chmod(os.path.join(d, name), 0o755)
            env = dict(os.environ, CTL=os.path.join(d, "plctl"), PMSET=os.path.join(d, "pmset"), FAKE=d, PYTHONDONTWRITEBYTECODE="1")
            subprocess.run([sys.executable, os.path.join(HERE, "llm-benchmark.py"), "--url", f"http://127.0.0.1:{server.server_port}/v1", "--model", "m",
                            "--levels", "default,30", "--runs", "1", "--cool", "0"], cwd=d, env=env, check=True, capture_output=True, timeout=60)
            server.shutdown(); server.server_close()
            with open(os.path.join(d, "calls")) as f: calls = f.read().splitlines()
            with open(os.path.join(d, "build/bench/llm.jsonl")) as f: return f.read(), calls

    def test_a_benchmark_becomes_a_comparison(self):
        results, calls = self.benchmark(usage=True)
        out = export.convert(results, "test")
        self.assertEqual([(r["gpuTargetPct"], r["chipW"]) for r in out["rows"]], [(None, 40.0), (30, 30.0)])
        self.assertEqual(calls[-1], "off")
        first = json.loads(results.splitlines()[0])
        self.assertIn("chip_w", first)        # the older fields are still there
        self.assertIn("tok_per_joule_chip", first)
        self.assertNotIn("mac_w", first)      # not read, so not written

    def test_pieces_are_not_taken_for_tokens(self):
        results, _ = self.benchmark(usage=False)
        with self.assertRaises(export.Refused): export.convert(results)


if __name__ == "__main__":
    unittest.main(verbosity=1)
