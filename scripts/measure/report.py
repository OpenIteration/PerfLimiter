#!/usr/bin/env python3
"""Medians, spread (lowest to highest) and run counts of the raw files of scripts/measure-app.sh.

  report.py <raw folder> [<version> ...]

Raw files are named <version>-<run>.tsv. The versions are shown in the order given (else by name). The
change of the median from each of them to the last one follows, with "apart" where the two spreads do
not overlap: a sign, not a proof."""
import glob, os, statistics, sys

if len(sys.argv) < 2:
    sys.exit(__doc__)
versions, order, notes = {}, [], []
for path in sorted(glob.glob(os.path.join(sys.argv[1], "*.tsv"))):
    name = os.path.basename(path).rsplit("-", 1)[0]
    for line in open(path, encoding="utf-8"):
        if line.startswith("#"):
            notes.append(f"{os.path.basename(path)}: {line[1:].strip()}")
        elif "\t" in line:
            key, value = line.rstrip("\n").split("\t")
            versions.setdefault(name, {}).setdefault(key, []).append(float(value))
            if key not in order:
                order.append(key)
if not versions:
    sys.exit("no raw files there")
names = sys.argv[2:] or sorted(versions)
if set(names) - set(versions):
    sys.exit("no raw files of " + ", ".join(sorted(set(names) - set(versions))))


def text(v):
    return f"{v:.0f}" if abs(v) >= 100 or v == int(v) else f"{v:.2f}" if abs(v) < 10 else f"{v:.1f}"


def cell(v):
    return "" if not v else f"{text(statistics.median(v))} ({text(min(v))} to {text(max(v))}, n={len(v)})"


def change(first, second):
    if not first or not second:
        return ""
    a, b = statistics.median(first), statistics.median(second)
    apart = min(first) > max(second) or min(second) > max(first)
    return (f"{(b - a) / a * 100:+.0f} %" if a else text(b - a)) + (", apart" if apart else "")


last, before = names[-1], names[:-1]
print("| Figure | " + " | ".join(names + [f"{last} against {n}" for n in before]) + " |")
print("|---|" + "---|" * (len(names) + len(before)))
for key in order:
    values = [versions[n].get(key, []) for n in names]
    print("| " + " | ".join([key] + [cell(v) for v in values] + [change(v, values[-1]) for v in values[:-1]]) + " |")
print("\nConditions:")
print("\n".join("- " + n for n in notes))
