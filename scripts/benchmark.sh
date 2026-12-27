#!/bin/bash
# benchmark.sh — repeatable measurements for the README and website.
#
# For each setting it runs a synthetic load (plbench), waits for it to settle, then averages
# PerfLimiter's own telemetry (helper mode: powermetrics CPU power, SMC chip and Mac power,
# temperature) and plbench throughput over the same window. Every setting is run RUNS times,
# with a cool-down between runs. Limits are always switched off at the end, even on Ctrl-C.
#
# Loads: gpu (Metal matrix multiply), cpu (integer loop), compile (the same generated C files with
# clang -O2), video (frames drawn with Core Image on the GPU and encoded as H.264).
# Each load runs in a session of its own: a command waiting in a terminal is never paused, so a CPU
# limit measured on it would show background priority only.
#
# Usage: scripts/benchmark.sh [gpu|cpu|compile|video|all]      (needs the helper installed)
# Output: build/bench/results.jsonl (one JSON object per run) and a summary on stdout.
set -u
cd "$(dirname "$0")/.."
CTL=${CTL:-/usr/local/bin/plctl}
BENCH=${BENCH:-.build/release/plbench}
OUT=${OUT:-build/bench}
RUNS=${RUNS:-2}
LOAD=${LOAD:-22}      # seconds of load per run
SETTLE=${SETTLE:-8}   # seconds before measuring
WINDOW=${WINDOW:-10}  # seconds measured
COOL=${COOL:-15}      # seconds of rest between runs
WHAT=${1:-all}
case $WHAT in gpu|cpu|compile|video|all) ;; *) echo "use: scripts/benchmark.sh [gpu|cpu|compile|video|all]"; exit 2;; esac
. scripts/bench-rate.sh
mkdir -p "$OUT"
: > "$OUT/results.jsonl"

APP_WAS_RUNNING=0
b=""      # the running load
restore() {
  $CTL off >/dev/null 2>&1      # first: a paused load is resumed, so that it can end
  [ -n "$b" ] && kill "$b" 2>/dev/null
  [ $APP_WAS_RUNNING = 1 ] && open -a /Applications/PerfLimiter.app
}
trap 'restore; exit 130' INT TERM
trap restore EXIT
if pgrep -x PerfLimiter >/dev/null; then APP_WAS_RUNNING=1; osascript -e 'quit app "PerfLimiter"' >/dev/null 2>&1; sleep 2; fi

[ -x "$BENCH" ] || swift build -c release --product plbench >/dev/null
$CTL chip | head -4

# watch columns: time CPU% cores CPUW GPU% GPUW capW ANEW P-MHz GPU-MHz SoC°C chipW sysW
measure() { # kind level label plctl-args bench-mode run
  local kind=$1 level=$2 label=$3 args=$4 mode=$5 run=$6
  if [ "$args" = off ]; then $CTL off >/dev/null; else $CTL $args >/dev/null; fi
  $BENCH --own-session $mode $LOAD > "$OUT/$label-$run.bench" &
  b=$!
  sleep "$SETTLE"
  $CTL watch "$WINDOW" --helper > "$OUT/$label-$run.watch"
  wait $b
  b=""
  local w; w=$(awk 'NR>1 && $1 ~ /s$/ { n++; c+=$2; cw+=$4; g+=$5; gw+=$6; t+=$11; ch+=$12; sy+=$13; if ($7!="none") cap=$7 }
       END { if (!n) exit; printf "\"cpu_pct\":%.1f,\"cpu_w\":%.2f,\"gpu_pct\":%.1f,\"gpu_w\":%.2f,\"cap_w\":%s,\"soc_c\":%.1f,\"chip_w\":%.2f,\"mac_w\":%.2f",
                       c/n, cw/n, g/n, gw/n, (cap==""?"null":cap), t/n, ch/n, sy/n }' "$OUT/$label-$run.watch")
  # throughput: average over the measured window (skip the settle period)
  local tp; tp=$(rate_of "$kind" "$OUT/$label-$run.bench" "$SETTLE" "$((SETTLE + WINDOW))")
  echo "{\"kind\":\"$kind\",\"level\":\"$level\",\"run\":$run,$w,$tp}" | tee -a "$OUT/results.jsonl"
  $CTL off >/dev/null
  sleep "$COOL"
}

if [ "$WHAT" = gpu ] || [ "$WHAT" = all ]; then
  echo "== GPU: Metal matrix multiply, CPU unlimited"
  for r in $(seq 1 "$RUNS"); do
    measure gpu default gpu-default off gpu "$r"
    for l in 80 50 30; do measure gpu "$l" "gpu-$l" "set --unlink --cpu 100 --gpu $l" gpu "$r"; done
  done
fi
if [ "$WHAT" = cpu ] || [ "$WHAT" = all ]; then
  echo "== CPU: 16-thread integer loop, GPU unlimited"
  for r in $(seq 1 "$RUNS"); do
    measure cpu default cpu-default off "cpu 16" "$r"
    for l in 80 50 30; do measure cpu "$l" "cpu-$l" "set --unlink --cpu $l --gpu 100" "cpu 16" "$r"; done
  done
fi

if [ "$WHAT" = compile ] || [ "$WHAT" = all ]; then
  echo "== Compile: the same C files with clang -O2, GPU unlimited"
  for r in $(seq 1 "$RUNS"); do
    measure compile default compile-default off compile "$r"
    for l in 80 50 30; do measure compile "$l" "compile-$l" "set --unlink --cpu $l --gpu 100" compile "$r"; done
  done
fi
if [ "$WHAT" = video ] || [ "$WHAT" = all ]; then
  echo "== Video: 1080p frames drawn on the GPU and encoded, CPU unlimited"
  for r in $(seq 1 "$RUNS"); do
    measure video default video-default off render "$r"
    for l in 80 50 30; do measure video "$l" "video-$l" "set --unlink --cpu 100 --gpu $l" render "$r"; done
  done
fi

echo "== Summary (mean of $RUNS runs)"
python3 - "$OUT/results.jsonl" <<'PY'
import json, sys, collections
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
g = collections.defaultdict(list)
for r in rows: g[(r["kind"], r["level"])].append(r)
for (kind, level), rs in g.items():
    m = lambda k: sum(r[k] for r in rs) / len(rs)
    spread = lambda k: max(r[k] for r in rs) - min(r[k] for r in rs)
    if kind in ("compile", "video"):
        print(f"{kind} {level:>7}: {m('rate'):6.1f} {rs[0]['unit']} (±{spread('rate')/2:.1f})  chip {m('chip_w'):5.1f} W  "
              f"{m('rate')/max(m('chip_w'),0.1):6.2f} per joule  SoC {m('soc_c'):4.1f} °C  Mac {m('mac_w'):5.1f} W")
    elif kind == "gpu":
        print(f"gpu {level:>7}: {m('gpu_w'):5.1f} W (±{spread('gpu_w')/2:.1f})  {m('gpu_gflops'):6.0f} GFLOP/s  "
              f"{m('gpu_gflops')/max(m('gpu_w'),0.1):5.1f} GFLOP/J  SoC {m('soc_c'):4.1f} °C  Mac {m('mac_w'):5.1f} W")
    else:
        print(f"cpu {level:>7}: {m('cpu_pct'):5.1f} % busy  {m('cpu_w'):5.1f} W  {m('cpu_mops'):6.0f} Mops/s  "
              f"{m('cpu_mops')/max(m('cpu_w'),0.1):6.0f} Mops/J  SoC {m('soc_c'):4.1f} °C  Mac {m('mac_w'):5.1f} W")
PY
