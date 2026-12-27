#!/usr/bin/env python3
"""Is the release that the website offers really the tested one? Reads GitHub and this repository, and changes nothing but the record
and, with --record, the version and file links that the pages carry without JavaScript.

Usage: python3 web/release.py             check the newest release, and the record against it
       python3 web/release.py --record    write site/data/release.json and the pages' plain links, only if every check passes
       python3 web/release.py --gate      for the Pages workflow: fail unless the committed record still matches
       --no-download                      with --record or without: take GitHub's own checksum of each file
The page itself asks GitHub for the newest stable release. This looks behind that answer: one stable
release, a tag that belongs to a commit, a successful Build run of exactly that source, the expected
files and no others, and checksums that match the files people get. A checksum shows that a file is unchanged, not who made it.
GH_TOKEN is used if set; without it GitHub allows 60 questions an hour."""
import hashlib, json, os, plistlib, re, sys, urllib.error, urllib.request
REPO = "OpenIteration/PerfLimiter"
BUILD = ".github/workflows/build.yml"   # the workflow that builds and checks the app. A green release or Pages run says nothing about that.
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RECORD = os.path.join(ROOT, "site", "data", "release.json")
DOWNLOADED, FROM_GITHUB = "downloaded files", "GitHub's record of each file (not downloaded)"

def built(runs, commit, tree=None):
    """Successful Build runs of the tagged source: of the commit itself, or of another commit whose files are exactly the same
    (a release branch before it was merged). A git tree id names every file, so equal ids mean equal files. For a pull request
    GitHub builds the branch merged into its base; those are the branch's own files when it already held everything on main."""
    return [r for r in runs if r.get("conclusion") == "success" and str(r.get("path", "")).split("@")[0] == BUILD
            and (r.get("head_sha") == commit or bool(tree) and (r.get("head_commit") or {}).get("tree_id") == tree)]

def judge(rel, commit, runs, sums, digests, tree=None):
    """Every reason not to offer this release. Pure, so that it can be tested."""
    bad = []; tag = rel.get("tag_name") or ""; v = tag[1:]
    if not re.fullmatch(r"v\d+\.\d+\.\d+", tag): return [f"tag {tag!r} is not a stable version"]
    if rel.get("draft") or rel.get("prerelease"): bad.append("draft or prerelease")
    if not re.fullmatch(r"[0-9a-f]{40}", commit or ""): bad.append("the tag belongs to no commit")
    if not built(runs, commit, tree): bad.append(f"no successful Build run for {commit}")
    base = f"PerfLimiter-{v}"; want = {base + ".dmg", base + ".zip"}
    names = {a["name"]: a for a in rel.get("assets", [])}; full = f"{base}-symbols.zip"   # the full programs, for reading crash reports. Not offered on the site.
    for n in sorted(want | {base + ".dmg.sha256"}):
        if n not in names: bad.append(f"missing {n}")
        elif names[n]["browser_download_url"] != f"https://github.com/{REPO}/releases/download/{tag}/{n}": bad.append(f"{n}: unexpected address")
    for n in sorted(want & set(names)):
        size, digest = digests.get(n, (0, ""))
        if size != names[n]["size"]: bad.append(f"{n}: {size} bytes instead of {names[n]['size']}")
        if n in sums and sums[n] != digest: bad.append(f"{n}: checksum differs from the published one")
    if base + ".dmg" in names and base + ".dmg" not in sums: bad.append("no published checksum for the DMG")
    if base + ".zip.sha256" in names:
        if names[base + ".zip.sha256"]["browser_download_url"] != f"https://github.com/{REPO}/releases/download/{tag}/{base}.zip.sha256": bad.append(f"{base}.zip.sha256: unexpected address")
        if base + ".zip" in names and base + ".zip" not in sums: bad.append("no published checksum for the ZIP")
    for n in sorted(set(names) - {w + e for w in want for e in ("", ".sha256")} - {full}): bad.append(f"unexpected file {n}")
    if full in names and names[full]["browser_download_url"] != f"https://github.com/{REPO}/releases/download/{tag}/{full}": bad.append(f"{full}: unexpected address")
    return bad

def make_record(rel, commit, runs, digests, how, minimum_macos, tree=None):
    """What the site may claim about the release. Only for a release that judge() accepted."""
    run = max(built(runs, commit, tree), key=lambda r: (r.get("head_sha") == commit, r["id"])); tag = rel["tag_name"]
    return {"schema": 1, "product": "PerfLimiter for Mac", "version": tag[1:], "tag": tag, "commit": commit, "published_at": rel["published_at"],
            "build_run": {"id": run["id"], "url": f"https://github.com/{REPO}/actions/runs/{run['id']}", "workflow": BUILD, "conclusion": "success", "commit": run["head_sha"],
                          "covers": "this commit" if run["head_sha"] == commit else "a commit with the same files"},
            "files": [{"name": n, "size": digests[n][0], "sha256": digests[n][1], "url": f"https://github.com/{REPO}/releases/download/{tag}/{n}"} for n in sorted(digests)],
            "digests_from": how,
            # From this repository's Info.plist and build scripts, not from GitHub.
            "requires": {"macos": minimum_macos, "chip": "Apple Silicon"}, "signing": {"signature": "ad-hoc", "notarized": False}}

def stale(record, rel, commit, runs, digests, tree=None):
    """Every way in which the committed record no longer describes what people get."""
    if not isinstance(record, dict) or record.get("schema") != 1: return ["there is no release record"]
    bad = []
    if record.get("tag") != rel.get("tag_name"): return [f"the record is for {record.get('tag')}, the newest release is {rel.get('tag_name')}"]
    if record.get("version") != (rel.get("tag_name") or "")[1:]: bad.append("record: version and tag differ")
    if record.get("commit") != commit: bad.append(f"the tag moved: {commit} instead of {record.get('commit')}")
    if record.get("published_at") != rel.get("published_at"): bad.append("the release was published again")
    if record.get("build_run", {}).get("id") not in [r.get("id") for r in built(runs, commit, tree)]: bad.append("the recorded Build run is not a successful one of this source")
    listed = {f.get("name"): (f.get("size"), f.get("sha256"), f.get("url")) for f in record.get("files", [])}
    live = {n: (s, d, f"https://github.com/{REPO}/releases/download/{rel['tag_name']}/{n}") for n, (s, d) in digests.items()}
    for n in sorted(set(listed) | set(live)):
        if listed.get(n) != live.get(n): bad.append(f"{n}: {'not in the record' if n not in listed else 'no longer offered' if n not in live else 'differs from the record'}")
    return bad

def api(path):
    head = {"User-Agent": "release-check", "Accept": "application/vnd.github+json"}
    if os.environ.get("GH_TOKEN"): head["Authorization"] = f"Bearer {os.environ['GH_TOKEN']}"
    with urllib.request.urlopen(urllib.request.Request(f"https://api.github.com/repos/{REPO}/{path}", headers=head), timeout=60) as r: return json.load(r)

def get(url):
    h, n, first = hashlib.sha256(), 0, b""
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "release-check"}), timeout=60) as r:
        while part := r.read(1 << 20): h.update(part); n += len(part); first = first or part[:4096]
    return n, h.hexdigest(), first

def collect(api, get, download=True, recorded=None):
    rel = api("releases/latest"); tag = rel["tag_name"]
    at = api(f"commits/{tag}"); commit, tree = at["sha"], ((at.get("commit") or {}).get("tree") or {}).get("sha")
    runs = api(f"actions/runs?head_sha={commit}&per_page=50")["workflow_runs"] + api("actions/workflows/build.yml/runs?status=success&per_page=100")["workflow_runs"]
    # An old release's run can be further back than the newest hundred.
    if isinstance(recorded, int) and recorded not in [r.get("id") for r in runs]:
        try: runs.append(api(f"actions/runs/{recorded}"))
        except urllib.error.HTTPError as e:   # deleted: it can't vouch for anything, and a new record must still be possible
            if e.code != 404: raise
    sums, digests = {}, {}
    if download:
        for a in rel["assets"]:
            size, digest, first = get(a["browser_download_url"]); digests[a["name"]] = (size, digest)
            if a["name"].endswith(".sha256"):
                for line in first.decode().splitlines():
                    m = re.fullmatch(r"([0-9a-f]{64})\s+\*?(?:.*/)?([^/]+)", line.strip())
                    if m: sums[m[2]] = m[1]
    else:
        for a in rel["assets"]:
            m = re.fullmatch(r"sha256:([0-9a-f]{64})", a.get("digest") or "")
            if m: digests[a["name"]] = (a["size"], m[1])
        # A checksum file has one line. If GitHub's checksum of that file is the checksum of the expected line, the line is what it holds.
        for n, (_, digest) in digests.items():
            if n + ".sha256" in digests and hashlib.sha256(f"{digest}  {n}\n".encode()).hexdigest() == digests[n + ".sha256"][1]: sums[n] = digest
    return rel, commit, tree, runs, sums, digests

PAGES = [os.path.join(ROOT, "site", n) for n in ("index.html", "guide.html")]

def into_page(html, record):
    """The page with the recorded version and files written into it. A visitor without JavaScript, or one GitHub
    doesn't answer, gets exactly these. web/check.py refuses a page that differs from the record."""
    v = record["version"]; files = {f["name"]: f for f in record["files"]}; base = f"PerfLimiter-{v}"; dmg = files[base + ".dmg"]
    urls = {"data-download": dmg["url"], 'data-asset="zip"': files[base + ".zip"]["url"], 'data-asset="sha"': files[base + ".dmg.sha256"]["url"]}
    def link(m):
        for mark, url in urls.items():
            if re.search(rf"\s{mark}(?=[\s=>])", m[0]): return re.sub(r'(\shref=")[^"]*', lambda h: h[1] + url, m[0])
        return m[0]
    html = re.sub(r"<a\s[^>]*>", link, html)
    html = re.sub(r'(id="sum-cmd">)[^<]*', lambda m: f"{m[1]}shasum -a 256 -c {base}.dmg.sha256", html)
    return re.sub(r'(id="release-meta">[^<]*?Version )\d+\.\d+\.\d+, [\d.,]+ MB', lambda m: f"{m[1]}{v}, {dmg['size'] / 1e6:,.1f} MB", html)

def write_pages(record, pages):
    for page in pages:
        with open(page, encoding="utf-8", newline="") as f: was = f.read()
        now = into_page(was, record)
        if now != was:
            with open(page, "w", encoding="utf-8", newline="") as f: f.write(now)

def read_record(path=RECORD):
    try:
        with open(path, encoding="utf-8") as f: return json.load(f)
    except (OSError, ValueError): return None

def main(argv=(), api=api, get=get, path=RECORD, pages=None):
    if pages is None: pages = PAGES if path == RECORD else []   # a record kept elsewhere never rewrites the site
    unknown = set(argv) - {"--record", "--gate", "--no-download"}
    if unknown or {"--record", "--gate"} <= set(argv) or {"--gate", "--no-download"} <= set(argv): print(__doc__); return 2
    download = "--no-download" not in argv
    record = read_record(path)
    try: rel, commit, tree, runs, sums, digests = collect(api, get, download, ((record or {}).get("build_run") or {}).get("id"))
    except Exception as e:   # no answer, a timeout, a refusal or an unreadable answer: nothing is verified
        print(f"FAIL  GitHub could not be checked: {type(e).__name__}: {e}"); return 1
    bad = judge(rel, commit, runs, sums, digests, tree)
    print(f"{rel.get('tag_name')} · commit {commit} · published {rel.get('published_at')}")
    for n, (size, digest) in sorted(digests.items()): print(f"  {n}  {size} bytes  {digest}")
    if not bad and "--record" in argv:
        with open(os.path.join(ROOT, "Resources", "Info.plist"), "rb") as f: minimum = plistlib.load(f)["LSMinimumSystemVersion"]
        new = make_record(rel, commit, runs, digests, DOWNLOADED if download else FROM_GITHUB, minimum, tree)
        with open(path, "w", encoding="utf-8") as f: json.dump(new, f, indent=2); f.write("\n")
        write_pages(new, pages)
        print(f"Recorded in {os.path.relpath(path, ROOT)}{' and in the pages' if pages else ''}. Run web/check.py, then commit it.")
    elif not bad and (record is not None or "--gate" in argv): bad = stale(record, rel, commit, runs, digests, tree)
    print("\n".join("FAIL  " + b for b in bad) if bad else "The offered release is the tested one."); return 1 if bad else 0

if __name__ == "__main__": sys.exit(main(sys.argv[1:]))
