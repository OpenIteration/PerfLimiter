#!/bin/bash
# Draws Settings > AI models > Compare runs from the app's own code: empty, the M4 Max example at
# 95 %, and the example with long prompts protected at 85 % and at 90 %, each light and dark.
# Nothing is started or changed: no app, no helper, no model, no network, and no window on screen.
# The figures are the built-in example, measured once on one Mac; drawing them measures nothing.
# Usage: scripts/demo-compare-runs.sh [folder]   (default: build/demo/compare-runs)
set -u            # no pipefail: `grep -q` stops reading early, and that would look like a failure
cd "$(dirname "$0")/.."
out=${1:-build/demo/compare-runs}
mkdir -p "$out" && out=$(cd "$out" && pwd) || exit 2
pages="1-empty 2-example-95 3-long-prompts-85 4-long-prompts-90"
for p in $pages; do rm -f "$out/$p-light.png" "$out/$p-dark.png"; done       # an old picture must not pass for a new one

# With the Command Line Tools the macro plugin is sometimes not found right after a change; see test.sh.
for attempt in 1 2 3 4 5 6; do
  log=$(swift build --build-tests 2>&1); code=$?
  echo "$log" | grep -q "TestingMacros' not found" || break
done
[ $code = 0 ] || { echo "$log" | grep -E "\.swift:[0-9]+:.*error:" | sort -u | cut -c1-220 | head -10; echo "The tests could not be built."; exit 1; }

# An empty home folder, so that no saved text size or colour changes the pictures.
home=$(mktemp -d "${TMPDIR:-/tmp}/perflimiter-demo.XXXXXX") || exit 2
trap 'rm -rf "$home"' EXIT
log=$(CFFIXED_USER_HOME="$home" PERFLIMITER_RENDER_DIR="$out" swift test --skip-build --filter CompareRunsDemo 2>&1); code=$?
[ $code = 0 ] || { echo "$log" | grep -E "✘|error:" | head -20; echo "The page did not say what this demo expects."; exit 1; }
for p in $pages; do
  for look in light dark; do
    [ -s "$out/$p-$look.png" ] || { echo "Missing: $p-$look.png"; exit 1; }
    echo "$out/$p-$look.png"
  done
done
