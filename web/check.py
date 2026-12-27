#!/usr/bin/env python3
"""Checks a staged site without a browser. Usage: web/stage.sh && python3 web/check.py [build/site]"""
import hashlib, json, math, os, re, sys
from decimal import Decimal
from html.parser import HTMLParser

root = os.path.join(sys.argv[1] if len(sys.argv) > 1 else "build/site", "PerfLimiter")
bad = []
def need(ok, msg):
    if not ok: bad.append(msg)

class Page(HTMLParser):
    def __init__(s, name):
        super().__init__(); s.name, s.ids, s.refs, s.rows, s.table, s.cell, s.h, s.meta = name, [], [], {}, None, None, [], {}
        s.section, s.cell2, s.printed = None, None, {}
        s.ld, s.in_ld, s.hints, s.hint, s.links = [], False, {}, None, []
        s.feed(open(os.path.join(root, name), encoding="utf-8").read())
    def handle_starttag(s, tag, attrs):
        a = dict(attrs)
        if tag == "script" and a.get("type") == "application/ld+json": s.in_ld = True; s.ld.append("")
        if "id" in a: s.ids.append(a["id"])
        if tag == "a": s.links.append(a)
        for k in ("href", "src", "poster", "data-zoom"):
            if a.get(k): s.refs.append(a[k])
        s.refs += [x.split()[0] for x in a.get("srcset", "").split(",") if x.strip()]
        for k in ("data-v", "data-was"):
            if k in a: s.cell2 = (s.section, k, a[k]); s.printed[s.cell2] = ""
        if tag == "section": s.section = a.get("id")
        if tag == "img": need("alt" in a, f"{s.name}: image without alt {a.get('src')}"); need("width" in a or a.get("src", "").startswith("data:"), f"{s.name}: image without size {a.get('src')}")
        if tag == "meta": s.meta[a.get("name") or a.get("property")] = a.get("content")
        need("style" not in a and not any(k.startswith("on") for k in a), f"{s.name}: inline style or handler on <{tag}>")
        if re.fullmatch("h[1-6]", tag): s.h.append(int(tag[1]))
        if tag == "table": s.table = a.get("id"); s.rows[s.table] = []; s.last = s.table
        if tag == "p" and "hint" in a.get("class", "").split() and getattr(s, "last", None) not in (None, *s.hints): s.hint = s.last; s.hints[s.hint] = ""
        if tag == "tr" and s.table: s.rows[s.table].append([])
        if tag in ("td", "th") and s.table: s.cell = ""
    def handle_endtag(s, tag):
        if tag == "script": s.in_ld = False
        if tag == "p" and s.hint is not None: s.hint = None
        if tag in ("strong", "small"): s.cell2 = None
        if tag == "table": s.table = None
        if tag in ("td", "th") and s.cell is not None: s.rows[s.table][-1].append(s.cell.strip()); s.cell = None
    def handle_data(s, d):
        if s.in_ld: s.ld[-1] += d
        if s.hint is not None: s.hints[s.hint] += d
        if s.cell is not None: s.cell += d
        if s.cell2: s.printed[s.cell2] += d

pages = {n: Page(n) for n in ("index.html", "guide.html", "404.html")}
for n, p in pages.items():
    dup = {i for i in p.ids if p.ids.count(i) > 1}
    need(not dup, f"{n}: duplicate ids {dup}")
    need(p.h.count(1) == 1 and all(b - a <= 1 for a, b in zip(p.h, p.h[1:])), f"{n}: heading order {p.h}")
    for r in p.refs:
        if r.startswith(("https://", "data:")): continue
        need(not r.startswith("http:"), f"{n}: insecure {r}")
        path, _, frag = r.partition("#")
        if path.startswith("/"):
            need(path.startswith("/PerfLimiter/"), f"{n}: outside the project path {r}"); path = path[len("/PerfLimiter/"):]
        path = re.sub(r"^\./", "", path.split("?")[0]) or ("index.html" if r.startswith(("./", "/")) else n)
        need(os.path.isfile(os.path.join(root, path)), f"{n}: missing file {r}")
        if frag and path in pages: need(frag in pages[path].ids, f"{n}: missing target {r}")

# Addresses people already use.
for i in "keep-speed apps demo measurements controls monitoring compatibility install security faq releases support tip-start donate no-crypto film overclock".split():
    need(i in pages["index.html"].ids, f"index.html: old link #{i} is gone")
for i in "apps apps-units apps-protected install compatibility overclock controls gpu-control cpu-control fan-control ai-memory core-20 compare-runs restore monitoring demo measurements bench-table llm-table security faq releases support".split():
    need(i in pages["guide.html"].ids, f"guide.html: old link #{i} is gone")

# The Overclock film: a wide and a tall version, each with its captions and poster, on both pages. The first film keeps its address.
def size(path):  # width and height of the picture track of an mp4, or of a WebP
    b = open(path, "rb").read()
    if path.endswith(".webp"):
        if b[12:16] == b"VP8X": return int.from_bytes(b[24:27], "little") + 1, int.from_bytes(b[27:30], "little") + 1
        if b[12:16] == b"VP8L": n = int.from_bytes(b[21:25], "little"); return (n & 0x3FFF) + 1, (n >> 14 & 0x3FFF) + 1
        return int.from_bytes(b[26:28], "little") & 0x3FFF, int.from_bytes(b[28:30], "little") & 0x3FFF
    return max(((int.from_bytes(b[m.end() + n:m.end() + n + 4], "big") >> 16, int.from_bytes(b[m.end() + n + 4:m.end() + n + 8], "big") >> 16) for m in re.finditer(b"tkhd", b) for n in [88 if b[m.end()] else 76]), default=(0, 0))
need(os.path.isfile(os.path.join(root, "assets/overclock.mp4")), "the first Overclock film is gone")
for shape, want in (("16x9", (1920, 1080)), ("9x16", (1080, 1920))):
    for end in (".mp4", "-poster.webp", ".vtt"):
        name = f"assets/overclock-mac-{shape}{end}"; path = os.path.join(root, name)
        if not os.path.isfile(path): need(False, f"film: {name} is missing"); continue
        if end == ".vtt": need(open(path, encoding="utf-8").read().startswith("WEBVTT"), f"film: {name} has no captions")
        else: fit = want if end == ".mp4" else (want[0] * 2 // 3, want[1] * 2 // 3); need(size(path) == fit, f"film: {name} is {size(path)}, not {fit}")
        for n in ("index.html", "guide.html"): need(end == ".vtt" or "./" + name in open(os.path.join(root, n), encoding="utf-8").read(), f"{n}: doesn't use {name}")

# The first screen and the social card show the released app with invented data, and say so.
front = open(os.path.join(root, "index.html"), encoding="utf-8").read().split('<section class="ch" id="gpu"')[0]
need(re.search(r'<figure class="sheet"><figcaption>[^<]*example data[^<]*</figcaption>', front) and re.search(r'class="note panel-note">[^<]*example data', front), "index.html: the first-screen panel must be labelled as example data")
for n in ("index.html", "guide.html"):
    for key in ("og:image:alt", "twitter:image:alt"):
        said = pages[n].meta.get(key, ""); need("example data" in said and "Overclock" not in said, f"{n}: {key} must say the menu shows example data")
# The first-screen picture shows the menu with example limits on, and its description says that it is an example.
top = re.search(r'<img src="\./assets/shots/top\.webp"[^>]*alt="([^"]*)"', open(os.path.join(root, "index.html"), encoding="utf-8").read())
need(top and "example data" in top.group(1) and "Overclock" not in top.group(1), "index.html: the first picture must say it shows example data")

# A film that can't play leaves its stills behind, and the wide Sustained performance film stays under 5 MB.
need(os.path.getsize(os.path.join(root, "assets/overclock-mac-16x9.mp4")) < 5_000_000, "film: overclock-mac-16x9.mp4 is 5 MB or more")
for n, sets in (("index.html", ("sustained", "full-speed")), ("guide.html", ("sustained",))):
    html = open(os.path.join(root, n), encoding="utf-8").read()
    errors = re.findall(r'<div class="film-error"[^>]* hidden>.*?</ul>', html, re.S)
    need(len(errors) == len(sets), f"{n}: {len(errors)} video fallbacks with stills, not {len(sets)}")
    for block, kind in zip(errors, sets):
        got = re.findall(r'<img src="\./(assets/stills/[^"]+)" width="640" height="360" loading="lazy" decoding="async" alt="([^"]{20,})">', block)
        need([a for a, _ in got] == [f"assets/stills/{kind}-{i}.jpg" for i in (1, 2, 3)] and len({b for _, b in got}) == 3, f"{n}: the {kind} fallback needs its three described stills")

# App budgets came with 2.4.0: both places that explain them say from which version on, because older downloads don't have them.
for n in ("index.html", "guide.html"):
    part = open(os.path.join(root, n), encoding="utf-8").read().split('<section', 1)[1]
    part = next(x for x in part.split("<section") if re.match(r'[^>]*id="apps"', x))
    need("New in version 2.4.0" in part and "future release" not in part, f"{n}: #apps must say since which version")

# What the pages say about the app must be what the app has: buttons by the names on them, and where its limits were really tried.
# When a later version has been tried on a physical Mac, change the sentence and this check together.
words = {n: re.sub(r"\s+", " ", re.sub(r"<[^>]+>", "", open(os.path.join(root, n), encoding="utf-8").read())) for n in ("index.html", "guide.html")}
for n, text in words.items():
    need("Settings → General → Uninstall PerfLimiter…" in text, f"{n}: must name the button Uninstall PerfLimiter…")
    need(all("2.5.0 and earlier" in text[max(0, m.start() - 60):m.start()] for m in re.finditer("Settings → Helper → Uninstall…", text)), f"{n}: Settings → Helper → Uninstall… is the button of 2.5.0 and earlier, say so")
    need("changes has been made on a physical Mac yet" in text and "pretend hardware" in text, f"{n}: must say that later versions weren't tried on a physical Mac")
    need("The app itself handles display brightness, so that comes back when you open PerfLimiter again" in text, f"{n}: must say that brightness isn't restored by the helper after a crash")
    need("After version 2.5.0 the menu first asks up to three short questions. Answer or skip the first one, and Install Helper… follows." in text, f"{n}: the install step must say that the first questions come before Install Helper…")
guide_words = words["guide.html"]
need("runs only on battery" not in guide_words and "unless you set a Desk profile" in guide_words, "guide.html: Optimize can also limit on the power adapter")
need("Pin A and Pin B" in guide_words, "guide.html: the first pins are called Pin A and Pin B")
need("After any first questions, the menu shows" in guide_words, "guide.html: the first questions come before Install Helper…")

# Every printed result must match data/benchmarks.json.
d = json.load(open(os.path.join(root, "data/benchmarks.json")))
f = lambda v, k=0: f"{v:,.{k}f}"
nm = lambda l: "Off" if l == 100 else f"{l}%"
gpu = {r["level"]: r for r in d["gpu"]}; cpu = {r["level"]: r for r in d["cpu"]}; llm = {r["level"]: r for r in d["llm"]["results"]}
order = lambda t: sorted(t, reverse=True)
index, guide = pages["index.html"].rows, pages["guide.html"].rows
temp = lambda r: f(r["soc_c"], 1) + " °C"
# Energy of a fixed job, 100,000 GFLOP, at the measured speed and power. docs/benchmarks.md states two of them in words.
job = lambda r: f(100000 / r["gflops"] * r["power_w"] / 1000, 1) + " kJ"
method = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "docs", "benchmarks.md")
need(f"uses\n{job(gpu[100])[:-3]} kJ vs {job(gpu[50])} of GPU energy" in re.sub(r"uses\s+", "uses\n", open(method, encoding="utf-8").read()), "docs/benchmarks.md states other energies than the data gives")
# Work per watt: throughput over the average power of the same run. Under 1 W a one-decimal reading is too coarse to divide by.
want = {
    "gpu-table": [[nm(l), f(gpu[l]["power_w"], 1) + " W", f(gpu[l]["gflops"]) + " GFLOP/s", f"{round(100 * gpu[l]['gflops'] / gpu[100]['gflops'])}%", temp(gpu[l]), f(gpu[l]["gflops"] / gpu[l]["power_w"], 1) + " GFLOP/J", job(gpu[l])] for l in order(gpu)],
    "cpu-table": [[nm(l), f(cpu[l]["cpu_w"], 1) + " W", f(cpu[l]["mops"]) + " Mops/s", f"{round(100 * cpu[l]['mops'] / cpu[100]['mops'])}%", temp(cpu[l]), f(cpu[l]["mops"] / cpu[l]["cpu_w"]) + " Mops/J" if cpu[l]["cpu_w"] >= 1 else "Not given"] for l in order(cpu)],
}
for t, rows in want.items(): need(index[t][1:] == rows, f"{t}: page {index[t][1:]} data {rows}")
for l, row in zip(order(llm), index["llm-table"][1:]):
    r = llm[l]; cells = " | ".join(row)
    for v in (nm(l), f(r["decode_tok_s"], 1), f(r["prefill_tok_s"]), f(r["chip_w"], 1)): need(v in cells, f"llm-table: {v} not in {cells}")
    need(row[4:] == [temp(r), f(r["tok_per_joule_chip"], 2) + " tokens/J"], f"llm-table {nm(l)}: temperature and work per watt {row[4:]}")
need(len(index["llm-table"]) == len(llm) + 1, "llm-table: row count")
need(guide["bench-table"][1:] == [[nm(l), f(gpu[l]["power_w"], 1) + " W", f(gpu[l]["gflops"]) + " GFLOP/s", f(cpu[l]["cpu_w"], 1) + " W", f(cpu[l]["busy_pct"], 1) + "%", f(cpu[l]["mops"]) + " Mops/s"] for l in order(gpu)], "guide bench-table differs from the data")

# "Keep the speed you need": the printed rows are the Local AI rows of the same data and of the example the apps share, and the choices printed for a page
# without scripts follow the rule of the shared cases. web/keep.test.mjs checks the page's own arithmetic and words.
shared = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "shared", "comparison", "v1")
exact = lambda path: json.load(open(path, encoding="utf-8"), parse_float=Decimal)
example = {r["gpuTargetPct"]: (r["runs"], r["decodeTps"], r["promptTps"], r["chipW"]) for r in exact(os.path.join(shared, "example.json"))["rows"]}
part = open(os.path.join(root, "index.html"), encoding="utf-8").read()
part = part[part.index('id="keep-speed"'):part.index('id="overclock"')]
said = {None if t == "off" else int(t): (int(n), Decimal(a), Decimal(b), Decimal(w)) for t, n, a, b, w in re.findall(r'data-target="(\w+)" data-runs="(\d+)" data-generation="([\d.]+)" data-prompt="([\d.]+)" data-chip="([\d.]+)"', part)}
need(said == example, f"keep-speed: the rows {said} differ from the shared example {example}")
need(example == {None if r["level"] == 100 else r["level"]: tuple(Decimal(str(r[k])) for k in ("runs", "decode_tok_s", "prefill_tok_s", "chip_w")) for r in d["llm"]["results"]}, "the shared example differs from data/benchmarks.json")
base = example[None]
def chosen(generation, prompt):
    fits = [t for t, r in example.items() if r[1] * 100 >= base[1] * generation and (prompt is None or r[2] * 100 >= base[2] * prompt)]
    return min(fits, key=lambda t: (example[t][3], t is not None, -(t or 0)))
called = lambda t: "Limits off" if t is None else f"GPU {t}%"
cases = exact(os.path.join(shared, "cases.json"))["example"]
for c in cases: need(chosen(c["minGeneration"], c["minPrompt"]) == c["expected"], f"keep-speed: the rule fails the shared case {c}")
need([r[:3] for r in index["goals-table"][1:]] == [[f"{c['minGeneration']}%", "Off" if c["minPrompt"] is None else f"{c['minPrompt']}%", called(c["expected"])] for c in cases], "goals-table differs from the shared cases")
need(f'id="keep-headline" role="status">{called(chosen(95, None))} used the least' in part and re.search(r'class="chosen" data-target="30"', part), "keep-speed: the printed start must be the choice for 95%")
need("One measured Mac. These are not your Mac’s results." in part and "two runs per setting" in part and "Run-to-run variation unknown for these rows." in part and "130.7 to 135.6 tokens per second" in part, "keep-speed: must say it is one measured Mac, two runs, never the visitor's")

# What each setting changes against limits off: power, throughput and work per watt, as the example computes them (demo.js).
half = lambda v: math.floor(v + 0.5)   # as JavaScript rounds
moved = lambda n: "Unchanged" if n == 0 else f"{abs(n)}% {'higher' if n > 0 else 'lower'}"
change = []
for name, rows_, pw, work, per in (("GPU", gpu, "power_w", "gflops", None), ("CPU", cpu, "cpu_w", "mops", None), ("Local AI, GPU", llm, "chip_w", "decode_tok_s", "tok_per_joule_chip")):
    b = rows_[100]
    for l in order(rows_):
        if l == 100: continue
        r = rows_[l]
        ratio = r[per] / b[per] if per else (r[work] / r[pw]) / (b[work] / b[pw]) if r[pw] >= 1 else None
        change.append([f"{name} {l}%", moved(half(100 * r[pw] / b[pw]) - 100), moved(half(100 * r[work] / b[work]) - 100), "Not given" if ratio is None else moved(half((ratio - 1) * 100))])
need(index.get("change-table", [None])[1:] == change, f"change-table: page {index.get('change-table')} data {change}")

need(guide.get("bench-more", [None])[1:] == [[nm(l), temp(gpu[l]), f(gpu[l]["gflops"] / gpu[l]["power_w"], 1) + " GFLOP/J", job(gpu[l]), temp(cpu[l]), f(cpu[l]["mops"] / cpu[l]["cpu_w"]) + " Mops/J" if cpu[l]["cpu_w"] >= 1 else "Not given"] for l in order(gpu)], "guide bench-more differs from the data")
need(guide["llm-table"][1:] == [[nm(l), f(llm[l]["decode_tok_s"], 1) + " tok/s", f(llm[l]["prefill_tok_s"]) + " tok/s", f(llm[l]["gpu_w"], 1) + " W", f(llm[l]["chip_w"], 1) + " W", f(llm[l]["tok_per_joule_chip"], 2), temp(llm[l])] for l in order(llm)], "guide llm-table differs from the data")
need(re.search(r'id="temp-note">[^<]*Temperatures weren’t controlled for[^<]*rough guide only', open(os.path.join(root, "guide.html"), encoding="utf-8").read()), "guide: the temperature caveat is gone")

# Temperatures and work per watt are saved figures: each table says which version measured them.
for t in ("gpu-table", "cpu-table", "llm-table"):
    need(f"PerfLimiter {d['app_version']}" in pages["index.html"].hints.get(t, ""), f"{t}: the note under it must name PerfLimiter {d['app_version']}")
    need("emperatures" in pages["index.html"].hints.get(t, ""), f"{t}: the note under it must say how far to trust the temperatures")
target = next(r["cap_w"] for r in d["gpu"] if r["level"] == 50)
need(f"target on this Mac is {target:.0f} W" in pages["index.html"].hints.get("gpu-table", ""), "gpu-table: the 50% target must be told apart from the measured power")

# GPU control is experimental and depends on the driver. Every description that offers it must say so, so a redesign can't drop it.
offers = re.compile(r"GPU[^.]*\b(power|limit|limits|target|cap)\b|\b(power|limit|limits|target)\b[^.]*GPU", re.I)
for n in ("index.html", "guide.html"):
    p = pages[n]; found = {k: p.meta.get(k) for k in ("description", "og:description", "twitter:description")}
    for k, text in enumerate(p.ld):
        block = json.loads(text); found[f"JSON-LD {k}"] = block.get("description", "")
        need(block.get("author", {}).get("name") == "OpenIteration", f"{n}: JSON-LD author must be OpenIteration")
    need(p.ld and all(found[k] is not None for k in ("description", "og:description", "twitter:description")), f"{n}: a description is missing")
    for k, text in found.items():
        if text and offers.search(text): need("experimental" in text.lower() and "driver" in text.lower(), f"{n}: {k} offers a GPU limit without saying it is experimental and driver-dependent")

# What a search shows: a short title, and the plain words people look for. No promise of speed or battery life.
home = open(os.path.join(root, "index.html"), encoding="utf-8").read()
title = re.search(r"<title>([^<]*)</title>", home)[1]; said = pages["index.html"].meta.get("description", "")
need(len(title) <= 60 and "CPU limiter" in title, f"index.html: title {title!r} must name the CPU limiter in at most 60 characters")
need(all(w in said for w in ("CPU limiter", "power and temperature monitor", "Free")), "index.html: the description must say free, CPU limiter and power and temperature monitor")
need(not re.search(r"boost|faster|battery", title + said, re.I), "index.html: the title or description promises speed or battery life")

# The release record: what the site claims about the app must not go beyond the release that web/release.py verified.
rec = None
try: rec = json.load(open(os.path.join(root, "data/release.json")))
except (OSError, ValueError): need(False, "data/release.json is missing or unreadable: python3 web/release.py --record")
if rec:
    v = str(rec.get("version", "")); hexes = lambda s, k: bool(re.fullmatch(f"[0-9a-f]{{{k}}}", str(s)))
    need(rec.get("schema") == 1 and re.fullmatch(r"\d+\.\d+\.\d+", v) and rec.get("tag") == f"v{v}" and hexes(rec.get("commit"), 40), "release record: version, tag or commit")
    need(rec.get("build_run", {}).get("conclusion") == "success" and isinstance(rec["build_run"].get("id"), int), "release record: no successful Build run")
    files = {x.get("name"): x for x in rec.get("files", [])}
    for name in (f"PerfLimiter-{v}.dmg", f"PerfLimiter-{v}.zip", f"PerfLimiter-{v}.dmg.sha256"):
        x = files.get(name, {})
        need(hexes(x.get("sha256"), 64) and isinstance(x.get("size"), int) and x["size"] > 0 and x.get("url") == f"https://github.com/OpenIteration/PerfLimiter/releases/download/v{v}/{name}", f"release record: {name}")
    number = lambda s: tuple(int(x) for x in s.split("."))
    major = str(rec.get("requires", {}).get("macos", "")).split(".")[0]
    notarized = rec.get("signing", {}).get("notarized")
    need(isinstance(notarized, bool) and major.isdigit(), "release record: signing or requirements")
    if rec.get("schema") == 1 and re.fullmatch(r"\d+\.\d+\.\d+", v):
        for n in ("index.html", "guide.html"):
            html = open(os.path.join(root, n), encoding="utf-8").read()
            for said in re.findall(r"\b\d+\.\d+\.\d+\b", html) + re.findall(r"\b[Vv]ersions? (\d+\.\d+)\b", html):
                need(number(said) <= number(v), f"{n}: names version {said}, newer than the verified {v}")
            for url in re.findall(r"https://github\.com/OpenIteration/PerfLimiter/releases/download/[^\"'<> ]+", html):
                need(url in [x.get("url") for x in files.values()], f"{n}: links a file that isn't in the release record: {url}")
            for said in re.findall(r"macOS (\d+)(?:\+| or later| Sonoma or later)", html):
                need(said == major, f"{n}: says macOS {said} or later, the release needs {major}")
            # Without JavaScript, or without an answer from GitHub, the page itself offers the recorded release: its version and its files.
            base = f"PerfLimiter-{v}"; offered = {key: files.get(base + end, {}) for key, end in (("data-download", ".dmg"), ("zip", ".zip"), ("sha", ".dmg.sha256"))}
            links = [a for a in pages[n].links if "data-download" in a]
            need(links and all(a.get("href") == offered["data-download"].get("url") for a in links), f"{n}: every download link must be the recorded {base}.dmg")
            for a in pages[n].links:
                if a.get("data-asset") in ("zip", "sha"): need(a.get("href") == offered[a["data-asset"]].get("url"), f"{n}: the {a['data-asset']} link differs from the release record")
            meta = re.search(r'id="release-meta">([^<]*)<', html); size = offered["data-download"].get("size")
            need(meta and isinstance(size, int) and f"Version {v}, {size / 1e6:,.1f} MB" in meta[1], f"{n}: the printed version and size differ from the release record")
            cmd = re.search(r'id="sum-cmd">([^<]*)<', html)
            need(cmd and cmd[1] == f"shasum -a 256 -c {base}.dmg.sha256", f"{n}: the checksum command differs from the release record")
            if notarized is False:   # "notarized" may only be denied or asked about; the noun "notarization" explains why
                words = re.sub(r"<[^>]+>", " ", html)
                about = [x.strip() for x in re.split(r"(?<=[.?!])\s", words) if re.search(r"notari[sz]ed\b", x, re.I) and not x.strip().endswith("?")]
                need(about, f"{n}: must say that the app isn't notarized")
                for x in about: need(re.search(r"\bnot\b|n’t|n't", x, re.I), f"{n}: claims notarization: {x[:120]}")

# The figures printed in the tour are the featured rows of the same data, with the limits-off value beside them.
seen = 0
for (section, kind, key), text in pages["index.html"].printed.items():
    rows, level = {"gpu": (gpu, 50), "cpu": (cpu, 50), "local-ai": (llm, 30)}[section]
    v = rows[100 if kind == "data-was" else level][key]; seen += 1
    need(f"{v:,}" in text or f(v) == text.strip("Of: ") or f(v, 1) in text, f"tour {section} {key}: page {text!r} data {v}")
need(seen == 16, f"tour: {seen} printed figures instead of 16")

# The one measured figure on the first screen: the 50% and limits-off rows of the same data, with what qualifies it.
line = re.search(r'<p class="figure-line">(.*?)</p>', open(os.path.join(root, "index.html"), encoding="utf-8").read(), re.S)
want = f"GPU at 50%: {f(gpu[50]['power_w'], 1)} W instead of {f(gpu[100]['power_w'], 1)} W, {round(100 * gpu[50]['gflops'] / gpu[100]['gflops'])}% of throughput kept. One synthetic test, one M4 Max, version {d['app_version']}."
need(line and line.group(1) == want, f"first screen: the measured line must read {want!r}, not {line and line.group(1)!r}")

# Donation files: fingerprints match, and no address is typed into the site.
ws = json.load(open(os.path.join(root, "donate/wallets.json")))["wallets"]
for w in ws: need(hashlib.sha256(open(os.path.join(root, "donate", w["qr"]), "rb").read()).hexdigest() == w["sha256"], f"{w['id']}: QR fingerprint")
total = 0
for dp, _, fs in os.walk(root):
    for n in fs:
        path = os.path.join(dp, n); total += os.path.getsize(path); rel = os.path.relpath(path, root)
        need(b"PLACEHOLDER" not in open(path, "rb").read(), f"placeholder: {rel}")
        need(not n.startswith(".") and not n.endswith((".swift", ".patch", ".sh", ".py", ".md", ".mjs")), f"should not be published: {rel}")
        if rel.startswith("donate") or not n.endswith((".html", ".js", ".css", ".json", ".xml", ".txt", ".svg", ".vtt")): continue
        text = open(path, encoding="utf-8").read()
        for w in ws: need(w["address"] not in text, f"{rel}: wallet address typed into the site")
        need("/Users/" not in text, f"{rel}: local path")
        need("Lochan911" not in text, f"{rel}: the old account name")
s = pages["index.html"].meta.get("perflimiter:support-url", "")
need(s == "" or s.startswith("https://"), "support URL must be empty or https")
print("\n".join(bad) if bad else f"OK: links, anchors, results, QR fingerprints ({len(ws)}) and published files. Total {total / 1e6:.1f} MB")
sys.exit(bool(bad))
