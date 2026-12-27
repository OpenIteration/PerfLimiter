#!/bin/bash
# Checks how benchmark.sh reads plbench's lines, on made-up lines. No load is started.
cd "$(dirname "$0")/.." || exit 1
. scripts/bench-rate.sh
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pl-bench-test.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT
failed=0
check() { if [ "$2" = "$3" ]; then echo "  ok    $1"; else echo "  FAIL  $1: got $2"; failed=1; fi; }

printf 't=  %ss  cpu=%7.1f Mops/s  gpu=%7.1f GFLOP/s\n' 1 100 10 2 200 20 3 300 30 4 400 40 > "$WORK/cpu"
check "operations: only the lines inside the window" "$(rate_of cpu "$WORK/cpu" 1 3)" '"cpu_mops":250,"gpu_gflops":25'
printf 't=  %ss  compile=%7.1f files/s\n' 1 2 2 14 3 16 4 90 > "$WORK/compile"
check "files compiled per second" "$(rate_of compile "$WORK/compile" 1 3)" '"rate":15.0,"unit":"files/s"'
{ echo "plbench: still on the terminal (started as the head of its group)"; printf 't=  %ss  render=%7.1f frames/s\n' 1 30 2 60 3 90; } > "$WORK/video"
check "frames per second, other lines left out" "$(rate_of video "$WORK/video" 1 3)" '"rate":75.0,"unit":"frames/s"'
: > "$WORK/none"
check "a load that said nothing counts as nothing" "$(rate_of video "$WORK/none" 1 3)" '"rate":0.0,"unit":"frames/s"'

[ $failed = 0 ] && echo "All benchmark-rate checks passed." || echo "Some benchmark-rate checks failed."
exit $failed
