#!/usr/bin/env python3
"""compare-runs-export.py — turns one session of scripts/llm-benchmark.py into a file for Compare runs.

It reads one llm.jsonl and writes perflimiter.comparison.v1 (docs/compare-runs.md). It runs offline, measures
nothing and calls no other program. Rows it cannot vouch for are refused with the reason; nothing is filled in.
A row counts only when the server itself reported the token counts, the answer ended, chip power was read while
it was being generated, and a GPU cap was there (or, with limits off, was not). Older llm.jsonl files do not
say these things, so they are refused as a whole.

Usage:
  scripts/compare-runs-export.py build/bench/llm.jsonl [--label NAME] [-o results.json]
"""
import argparse, json, math, os, re, sys

RECORD = "perflimiter.run.v1"
FEWEST_SAMPLES = 3
MOST_BYTES = 20_000_000


class Refused(Exception):
    pass


def number(row, key, where):
    v = row.get(key)
    if isinstance(v, bool) or not isinstance(v, (int, float)) or not math.isfinite(v) or v <= 0:
        raise Refused(f"{where}: “{key}” is missing or not above zero.")
    return v


def read(text):
    rows = []
    for n, line in enumerate(text.splitlines(), 1):
        if not line.strip():
            continue
        try:
            row = json.loads(line)
        except ValueError:
            raise Refused(f"Line {n} is cut off or not JSON.")
        if not isinstance(row, dict) or row.get("kind") != "llm":
            raise Refused(f"Line {n} is not a row of llm-benchmark.py.")
        if row.get("record") != RECORD:
            raise Refused(f"Line {n} does not say how it was measured (no {RECORD}). Older results cannot be converted: "
                          "they may count stream pieces instead of tokens, and their power also covers the prompt. Measure again.")
        rows.append((n, row))
    if not rows:
        raise Refused("There are no rows.")
    return rows


def check(n, row):
    where = f"Line {n}"
    level = row.get("level")
    if level != "default" and not (isinstance(level, str) and re.fullmatch(r"\d{1,3}", level) and int(level) <= 100):
        raise Refused(f"{where}: unknown level.")
    if row.get("token_source") != "usage":
        raise Refused(f"{where}: the server did not report how many tokens it generated.")
    if row.get("complete") is not True or row.get("long_complete") is not True:
        raise Refused(f"{where}: an answer was cut off, or the long prompt was skipped.")
    samples = row.get("decode_samples")
    if not isinstance(samples, int) or samples < FEWEST_SAMPLES:
        raise Refused(f"{where}: fewer than {FEWEST_SAMPLES} power readings while generating. Use a larger --max-tokens.")
    cap = row.get("decode_cap_w")
    if cap == "unknown":
        raise Refused(f"{where}: the GPU cap could not be read for the whole answer.")
    capped = level not in ("default", "100")
    if (cap is not None) != capped or capped and (isinstance(cap, bool) or not isinstance(cap, (int, float)) or not cap > 0):
        asked = "changed during the answer" if capped and cap is not None else "was missing" if capped else "was there with limits off"
        raise Refused(f"{where}: the GPU cap {asked}.")
    if row.get("power_source") not in ("ac", "battery"):
        raise Refused(f"{where}: the power source changed or is not known.")
    return dict(target=None if level == "default" else int(level), run=row.get("run"), cap=cap if capped else None,
                tokens=number(row, "tokens", where), prompt=number(row, "long_prompt_tokens", where),
                decodeTps=number(row, "tok_per_s", where), promptTps=number(row, "long_prefill_tok_per_s", where),
                chipW=number(row, "decode_chip_w", where))


def convert(text, label=None):
    rows = read(text)
    for key, what in (("session", "starts of the benchmark"), ("model", "models"), ("power_source", "power sources"), ("runs_planned", "plans")):
        if len({json.dumps(r.get(key)) for _, r in rows}) != 1:
            raise Refused(f"The file mixes different {what}.")
    planned, session = rows[0][1].get("runs_planned"), rows[0][1].get("session")
    if not isinstance(planned, int) or isinstance(planned, bool) or planned < 1 or not isinstance(session, str) or not re.fullmatch(r"[0-9a-f]{12}", session):
        raise Refused("The file does not say which session it is from.")
    runs = [check(n, r) for n, r in rows]
    for key, what in (("tokens", "answers"), ("prompt", "long prompts")):
        sizes = [r[key] for r in runs]
        if max(sizes) - min(sizes) > max(sizes) / 100:
            raise Refused(f"The {what} differ in length by more than 1 %, so the runs did different work.")
    # The wattage a level stands for is not in the file, so only this much can be seen: one level has one cap, and a
    # lower level never a higher one. Two low levels can share the lowest cap. plctl prints one decimal.
    capped = sorted((r for r in runs if r["cap"] is not None), key=lambda r: (r["target"], r["cap"]))
    for a, b in zip(capped, capped[1:]):
        if a["target"] == b["target"] and b["cap"] - a["cap"] > 0.15:
            raise Refused(f"GPU {a['target']} % was held at different GPU caps: {a['cap']:g} W and {b['cap']:g} W.")
        if a["target"] != b["target"] and a["cap"] - b["cap"] > 0.15:
            raise Refused(f"GPU {b['target']} % was held at a lower GPU cap ({b['cap']:g} W) than GPU {a['target']} % ({a['cap']:g} W).")
    out = []
    for target in sorted({r["target"] for r in runs}, key=lambda t: 101 if t is None else t, reverse=True):
        mine = [r for r in runs if r["target"] == target]
        name = "limits off" if target is None else f"GPU {target} %"
        if sorted(r["run"] for r in mine if isinstance(r["run"], int)) != list(range(1, planned + 1)):
            raise Refused(f"{name}: not every one of the {planned} planned runs is there exactly once. The benchmark was interrupted.")
        row = dict(gpuTargetPct=target, runs=len(mine))
        for key in ("decodeTps", "promptTps", "chipW"):
            row[key] = round(math.fsum(r[key] for r in mine) / len(mine), 4)
        if len(mine) > 1:
            for key in ("decodeTps", "promptTps", "chipW"):
                row[key + "Spread"] = round(max(r[key] for r in mine) - min(r[key] for r in mine), 4)
        out.append(row)
    if out[0]["gpuTargetPct"] is not None:
        raise Refused("There is no run with limits off to compare with (level default).")
    label = label or "session-" + session
    if not re.fullmatch(r"[A-Za-z0-9._-]{1,64}", label):
        raise Refused("The label may have 1 to 64 letters, digits, dots, hyphens or underscores.")
    return dict(schema="perflimiter.comparison.v1", source="local-summary", scope="chip-during-generation",
                targetKind="mac-gpu-calibrated-percent", cohort=label, rows=out)


def main():
    ap = argparse.ArgumentParser(description="Turns one llm.jsonl into a file for Compare runs.")
    ap.add_argument("results")
    ap.add_argument("--label", help="your own name for this comparison (letters, digits, . _ -)")
    ap.add_argument("-o", "--output", help="a new file; without it the result goes to standard output")
    a = ap.parse_args()
    try:
        with open(a.results, "rb") as f:
            data = f.read(MOST_BYTES + 1)
        if len(data) > MOST_BYTES:
            raise Refused("The file is too large to be a results file.")
        text = json.dumps(convert(data.decode("utf-8"), a.label), indent=2) + "\n"
        if a.output:
            with open(a.output, "x") as f:           # never over a file that is there
                f.write(text)
        else:
            sys.stdout.write(text)
    except (Refused, OSError, UnicodeDecodeError) as e:
        sys.exit(f"Not converted. {e}")


if __name__ == "__main__":
    main()
