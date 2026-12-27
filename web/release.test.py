"""What web/release.py must refuse. No network. Usage: python3 web/release.test.py"""
import copy, importlib.util, os, sys
s = importlib.util.spec_from_file_location("release", os.path.join(os.path.dirname(os.path.abspath(__file__)), "release.py")); r = importlib.util.module_from_spec(s); s.loader.exec_module(r)
C, D, Z = "a" * 40, "d" * 64, "e" * 64
def asset(n, size=10, tag="v9.8.7", repo=r.REPO): return {"name": n, "size": size, "browser_download_url": f"https://github.com/{repo}/releases/download/{tag}/{n}"}
B = "PerfLimiter-9.8.7"
good = dict(rel={"tag_name": "v9.8.7", "draft": False, "prerelease": False, "assets": [asset(B + ".dmg"), asset(B + ".zip"), asset(B + ".dmg.sha256")]}, commit=C,
            runs=[{"id": 7, "conclusion": "success", "head_sha": C, "path": r.BUILD}], sums={B + ".dmg": D}, digests={B + ".dmg": (10, D), B + ".zip": (10, Z)})
bad = []
def case(name, change, word):
    g = copy.deepcopy(good); change(g); out = r.judge(**g)
    ok = any(word in x for x in out) if word else out == []
    print(("ok    " if ok else "FAIL  ") + name); bad.extend([] if ok else [f"{name}: {out}"])
case("the tested release", lambda g: None, "")
case("a prerelease", lambda g: g["rel"].update(prerelease=True), "prerelease")
case("a draft", lambda g: g["rel"].update(draft=True), "draft")
case("a preview tag", lambda g: g["rel"].update(tag_name="v9.8.7-beta.1"), "stable")
case("a Windows tag", lambda g: g["rel"].update(tag_name="windows-0.1.0"), "stable")
case("a missing DMG", lambda g: g["rel"]["assets"].pop(0), "missing")
case("no checksum file", lambda g: (g["rel"]["assets"].pop(2), g.update(sums={})), "missing")
case("a stale checksum", lambda g: g.update(sums={B + ".dmg": Z}), "differs")
case("an empty checksum file", lambda g: g.update(sums={}), "no published checksum")
case("half a download", lambda g: g["digests"].update({B + ".dmg": (4, D)}), "bytes instead")
case("another repository", lambda g: g["rel"]["assets"].__setitem__(0, asset(B + ".dmg", repo="somebody/PerfLimiter")), "address")
case("a file of another version", lambda g: g["rel"]["assets"].__setitem__(0, asset(B + ".dmg", tag="v9.8.6")), "address")
case("tests of another commit", lambda g: g.update(runs=[{"conclusion": "success", "head_sha": "b" * 40, "path": r.BUILD}]), "no successful Build run")
case("failed tests", lambda g: g.update(runs=[{"conclusion": "failure", "head_sha": C, "path": r.BUILD}]), "no successful Build run")
case("only the release run passed, not the build", lambda g: g.update(runs=[{"conclusion": "success", "head_sha": C, "path": ".github/workflows/release.yml"}]), "no successful Build run")
def twin(tree, path=r.BUILD): return {"id": 8, "conclusion": "success", "head_sha": "b" * 40, "path": path, "head_commit": {"tree_id": tree}}
case("a build of the same files on another commit", lambda g: g.update(runs=[twin("t1")], tree="t1"), "")
case("a build of other files on another commit", lambda g: g.update(runs=[twin("t2")], tree="t1"), "no successful Build run")
case("the same files, but not the build workflow", lambda g: g.update(runs=[twin("t1", ".github/workflows/pages.yml")], tree="t1"), "no successful Build run")
case("a tag without a commit", lambda g: g.update(commit=None), "no commit")
case("an extra file", lambda g: g["rel"]["assets"].append(asset("Extra-Tool.dmg")), "unexpected file Extra-Tool.dmg")
case("the full programs for crash reports", lambda g: g["rel"]["assets"].append(asset(B + "-symbols.zip")), "")
case("the full programs from elsewhere", lambda g: g["rel"]["assets"].append(asset(B + "-symbols.zip", repo="somebody/PerfLimiter")), "symbols.zip: unexpected address")
case("the full programs of another version", lambda g: g["rel"]["assets"].append(asset("PerfLimiter-9.8.6-symbols.zip")), "unexpected file")
def zipsum(g, **more): g["rel"]["assets"].append(asset(B + ".zip.sha256", **more)); g["sums"][B + ".zip"] = Z
case("a ZIP with its checksum file", lambda g: zipsum(g), "")
case("a wrong ZIP checksum", lambda g: (zipsum(g), g["sums"].update({B + ".zip": D})), "checksum differs")
case("an unreadable ZIP checksum file", lambda g: (zipsum(g), g["sums"].pop(B + ".zip")), "no published checksum for the ZIP")
case("a ZIP checksum file from elsewhere", lambda g: zipsum(g, repo="somebody/PerfLimiter"), "zip.sha256: unexpected address")

# The record: what is written, and what makes it too old. main() runs on made-up answers, never on GitHub.
import contextlib, hashlib, io, json, socket, tempfile, urllib.error
def answers(tag="v9.8.7", commit=C, published="2026-01-02T03:04:05Z", conclusion="success", draft=False, content=b"one", drop=None, fail=None, lie=False, ziplie=False, extra=None, gone=None, branch=False, old=False):
    base = f"PerfLimiter-{tag[1:]}"; files = {base + e: content + e.encode() for e in (".dmg", ".zip")}
    files.update({n + ".sha256": f"{hashlib.sha256(b).hexdigest()}  {n}\n".encode() for n, b in list(files.items())})
    if lie: files[base + ".dmg.sha256"] = f"{'0' * 64}  {base}.dmg\n".encode()
    if ziplie: files[base + ".zip.sha256"] = f"{'0' * 64}  {base}.zip\n".encode()
    if drop: del files[base + drop]
    if extra: files[extra] = b"extra"
    assets = [dict(asset(n, len(b), tag), digest="sha256:" + hashlib.sha256(b).hexdigest()) for n, b in files.items()]
    def api(path):
        if fail: raise fail
        if path == "releases/latest": return {"tag_name": tag, "draft": draft, "prerelease": False, "published_at": published, "assets": assets}
        if path.startswith("commits/"): return {"sha": commit, "commit": {"tree": {"sha": "t1"}}}
        run = {"id": 7, "conclusion": conclusion, "head_sha": "c" * 40 if branch else commit, "path": r.BUILD, "head_commit": {"tree_id": "t1"}}
        if path == "actions/runs/7":
            if gone: raise urllib.error.HTTPError(path, gone, "gone", None, None)
            return run
        if path.startswith("actions/workflows/"): return {"workflow_runs": [run] if conclusion == "success" and not old else []}
        return {"workflow_runs": [] if branch else [run]}
    def get(url):
        b = files[url.rsplit("/", 1)[1]]; return len(b), hashlib.sha256(b).hexdigest(), b[:4096]
    return dict(api=api, get=get)
def run(name, argv, want, word="", path=None, **change):
    out = io.StringIO()
    with contextlib.redirect_stdout(out): code = r.main(argv, path=path, **answers(**change))
    ok = code == want and word in out.getvalue()
    print(("ok    " if ok else "FAIL  ") + name); bad.extend([] if ok else [f"{name}: {code} {out.getvalue()}"])
with tempfile.TemporaryDirectory() as d:
    rec, none = os.path.join(d, "release.json"), os.path.join(d, "absent.json")
    for how in ([], ["--no-download"]):
        label = "from GitHub's checksums" if how else "from the files"
        run(f"a record is written {label}", ["--record", *how], 0, "Recorded", path=rec)
        with open(rec) as f: got = json.load(f)
        good_record = got["version"] == "9.8.7" and got["commit"] == C and got["build_run"]["id"] == 7 and got["signing"]["notarized"] is False and len(got["files"]) == 4
        print(("ok    " if good_record else "FAIL  ") + f"the record holds tag, commit, run, files and signing ({label})"); bad.extend([] if good_record else [f"record: {got}"])
        run(f"the record matches {label}", how, 0, "tested one", path=rec)
        run(f"a false checksum file is refused {label}", how, 1, "checksum", path=rec, lie=True)
        run(f"a false ZIP checksum file is refused {label}", ["--record", *how], 1, "checksum", path=none, ziplie=True)
    run("the gate accepts a matching record", ["--gate"], 0, "tested one", path=rec)
    run("the gate without a record", ["--gate"], 1, "no release record", path=none)
    run("stale: a newer release", ["--gate"], 1, "newest release is v9.9.0", path=rec, tag="v9.9.0")
    run("a moved tag", ["--gate"], 1, "tag moved", path=rec, commit="b" * 40)
    run("a release published again", ["--gate"], 1, "published again", path=rec, published="2026-02-02T00:00:00Z")
    run("a replaced file", ["--gate"], 1, "differs from the record", path=rec, content=b"two")
    run("a removed file", ["--gate"], 1, "no longer offered", path=rec, drop=".zip.sha256")
    run("a missing file", ["--gate"], 1, "missing", path=rec, drop=".dmg")
    run("a draft is not offered", ["--gate"], 1, "draft", path=rec, draft=True)
    run("a failed build", ["--gate"], 1, "no successful Build run", path=rec, conclusion="failure")
    on_branch = os.path.join(d, "branch.json")
    run("a release built on its branch is recorded", ["--record"], 0, "Recorded", path=on_branch, branch=True)
    with open(on_branch) as f: got = json.load(f)["build_run"]
    print(("ok    " if got["commit"] == "c" * 40 and got["covers"] == "a commit with the same files" else "FAIL  ") + "and the record says so"); bad.extend([] if got["commit"] == "c" * 40 else [f"record: {got}"])
    run("the gate finds that run again, however old", ["--gate"], 0, "tested one", path=on_branch, branch=True, old=True)
    run("a deleted run vouches for nothing", ["--gate"], 1, "no successful Build run", path=on_branch, branch=True, old=True, gone=404)
    run("a refusal to show the run is a failure", ["--gate"], 1, "could not be checked", path=on_branch, branch=True, old=True, gone=403)
    run("a deleted run doesn't block a new record", ["--record"], 0, "Recorded", path=on_branch, gone=404, commit="b" * 40)
    # --record also writes the plain links of the pages, and only those.
    page = os.path.join(d, "page.html")
    with open(page, "w") as f: f.write('<a class="b" href="old" data-download>DMG</a><a href="old" data-asset="zip">ZIP</a><a href="old" data-asset="sha">sum</a><a href="old">other</a><span id="release-meta"> · Version 1.0.0, 1.0 MB</span><code id="sum-cmd">shasum -a 256 -c old</code>')
    with contextlib.redirect_stdout(io.StringIO()): code = r.main(["--record"], path=os.path.join(d, "paged.json"), pages=[page], **answers())
    with open(page) as f: got = f.read()
    at = f"https://github.com/{r.REPO}/releases/download/v9.8.7/PerfLimiter-9.8.7"
    want = f'<a class="b" href="{at}.dmg" data-download>DMG</a><a href="{at}.zip" data-asset="zip">ZIP</a><a href="{at}.dmg.sha256" data-asset="sha">sum</a><a href="old">other</a><span id="release-meta"> · Version 9.8.7, 0.0 MB</span><code id="sum-cmd">shasum -a 256 -c PerfLimiter-9.8.7.dmg.sha256</code>'
    ok = code == 0 and got == want
    print(("ok    " if ok else "FAIL  ") + "the pages get the recorded version and links"); bad.extend([] if ok else [f"pages: {code} {got}"])
    with contextlib.redirect_stdout(io.StringIO()): r.main(["--record"], path=os.path.join(d, "refused.json"), pages=[page], **answers(tag="v9.9.0", conclusion="failure"))
    with open(page) as f: ok = f.read() == want
    print(("ok    " if ok else "FAIL  ") + "a refused release leaves the pages alone"); bad.extend([] if ok else ["pages were rewritten for a refused release"])
    full = os.path.join(d, "full.json"); run("a release with the full programs is recorded", ["--record"], 0, "Recorded", path=full, extra="PerfLimiter-9.8.7-symbols.zip")
    run("and the record still matches", ["--gate"], 0, path=full, extra="PerfLimiter-9.8.7-symbols.zip")
    run("an extra file is not recorded", ["--record"], 1, "unexpected file", path=none, extra="Extra-Tool.dmg")
    run("a timeout is a failure", ["--gate"], 1, "timed out", path=rec, fail=socket.timeout("timed out"))
    run("no network is a failure", ["--gate"], 1, "could not be checked", path=rec, fail=urllib.error.URLError("offline"))
    run("nothing is recorded for a failed build", ["--record"], 1, "no successful Build run", path=none, conclusion="failure")
    print(("ok    " if not os.path.exists(none) else "FAIL  ") + "and no file is left behind"); bad.extend([] if not os.path.exists(none) else ["a record was written"])
    run("the gate may not skip the downloads", ["--gate", "--no-download"], 2, "Usage", path=rec)

print("\n".join(bad) or "all passed"); sys.exit(bool(bad))
