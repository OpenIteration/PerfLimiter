#!/bin/bash
# Measures what PerfLimiter itself costs. Read-only: it changes no setting and installs nothing.
#
#   scripts/measure-overhead.sh <seconds> <label> <pid> [<pid> ...]
#   scripts/measure-overhead.sh --check <cpu %> <memory MB> <wake-ups> <seconds>   (judge given numbers only)
#
# The three combined figures (the median over the runs) are held against limits, and the script exits 1
# when one is exceeded. The limits are for every PerfLimiter process together with the windows closed and
# limits off, a little above what was recorded for 2.1.0 (5.75 % of one core, about 123 MB):
# MAX_CPU_PERCENT (7), MAX_MEMORY_MB (150), MAX_WAKEUPS_PER_SECOND (1). NO_LIMITS=1 only measures, for
# runs with a window open.
# Exit 0 = within the limits, 1 = over a limit or a process vanished, 2 = bad arguments.
#
# Method. After a warm-up (WARMUP, 60 s), the same window of <seconds> is measured RUNS times (3),
# each after a settle period (SETTLE, 10 s). For each process: CPU time used over the window as a
# percentage of ONE logical core, as the median and the range over the runs, plus the memory
# footprint, idle wake-ups and energy impact that `top` reports for each window.
# Give the app's pid and the helper's. The processes they start are found by themselves, among them
# the helper's watchdog and powermetrics (run for CPU power while the app is open), and are listed
# and counted. One that did not live through a whole window is listed by name; its CPU time is not
# in the figures.
# For a number worth publishing: 15 minutes idle (`900`), nothing else in use.
#
# To measure a build without touching the installed app, start a passive copy first:
#   PERFLIMITER_MEASURE=1 build/PerfLimiter.app/Contents/MacOS/PerfLimiter &
#   PERFLIMITER_MEASURE=1 PERFLIMITER_OPEN=panel build/PerfLimiter.app/Contents/MacOS/PerfLimiter &
#   PERFLIMITER_MEASURE=1 PERFLIMITER_OPEN=apps build/PerfLimiter.app/Contents/MacOS/PerfLimiter &
#   PERFLIMITER_MEASURE=1 PERFLIMITER_OPEN=settings:history build/PerfLimiter.app/Contents/MacOS/PerfLimiter &
# (settings tabs: general limits optimize battery history hardware monitor helper about support)
# A passive copy reads like the real app but sends no commands to the helper, writes no history
# file and posts no notifications.
set -u
MAX_CPU_PERCENT=${MAX_CPU_PERCENT:-7}
MAX_MEMORY_MB=${MAX_MEMORY_MB:-150}
MAX_WAKEUPS_PER_SECOND=${MAX_WAKEUPS_PER_SECOND:-1}
number() { [[ $1 =~ ^[0-9]+([.][0-9]+)?$ ]]; }
# judge <cpu %> <memory MB> <wake-ups in the window> <window seconds>
judge() {
  local v
  for v in "$@"; do number "$v" || { echo "not a number: $v" >&2; return 2; }; done
  awk -v c="$1" -v m="$2" -v w="$3" -v d="$4" -v C="$MAX_CPU_PERCENT" -v M="$MAX_MEMORY_MB" -v W="$MAX_WAKEUPS_PER_SECOND" 'BEGIN {
    if (d <= 0) { print "window must be longer than 0 s"; exit 2 }
    r = w / d; bad = 0
    printf "%s CPU %.2f %% of one core (limit %s)\n", (c > C ? "OVER" : "ok  "), c, C; if (c > C) bad = 1
    printf "%s memory %.1f MB (limit %s)\n", (m > M ? "OVER" : "ok  "), m, M; if (m > M) bad = 1
    printf "%s wake-ups %.2f per second (limit %s)\n", (r > W ? "OVER" : "ok  "), r, W; if (r > W) bad = 1
    exit bad }'
}

# Seconds of CPU time a process has used (nothing when it is gone).
secs() { ps -o cputime= -p "$1" 2>/dev/null | awk -F'[:.]' '{ if (NF==4) print $1*3600+$2*60+$3+$4/100; else if (NF==3) print $1*60+$2+$3/100 }'; }

# "median low high count" of the numbers on standard input, one per line.
stats() {
  sort -n | awk '{ v[NR] = $1 } END { if (!NR) exit 1
    m = NR % 2 ? v[(NR+1)/2] : (v[NR/2] + v[NR/2+1]) / 2
    printf "%.2f %.2f %.2f %d\n", m, v[1], v[NR], NR }'
}

# "pid ppid command" for every process started, directly or further down, by the pids given.
descendants() {
  ps -axo pid=,ppid=,command= | awk -v roots="$*" '
    BEGIN { n = split(roots, r, " "); for (i = 1; i <= n; i++) root[r[i]] = 1 }
    { pid[NR] = $1; parent[$1] = $2; line[NR] = $0 }
    END { for (i = 1; i <= NR; i++) { p = pid[i]; if (p in root) continue
            for (a = parent[p]; a > 1; a = parent[a]) if (a in root) { print line[i]; break } } }'
}

# The program name, with "watchdog" said where the command line says so.
label_of() {
  awk -v c="$1" 'BEGIN { dog = c ~ / --watchdog( |$)/; sub(/ .*/, "", c); sub(/.*\//, "", c); print c (dog ? " (watchdog)" : "") }'
}

USAGE="use: scripts/measure-overhead.sh <seconds> <label> <pid> [<pid> ...]"
# Refuses arguments that cannot be meant, with 2. RUNS, WARMUP and SETTLE are set by then.
arguments() {
  local n
  [ $# -ge 3 ] || { echo "$USAGE" >&2; return 2; }
  for n in "$1" "$RUNS"; do case $n in ''|*[!0-9]*|0) echo "<seconds> and RUNS are whole numbers above 0" >&2; return 2;; esac; done
  for n in "$WARMUP" "$SETTLE"; do case $n in ''|*[!0-9]*) echo "WARMUP and SETTLE are whole numbers of seconds" >&2; return 2;; esac; done
}

# Sourced (by the test): only the functions above.
[ "${BASH_SOURCE[0]}" = "$0" ] || return 0

if [ "${1:-}" = --check ]; then
  [ $# -eq 5 ] || { echo "--check <cpu %> <memory MB> <wake-ups> <seconds>" >&2; exit 2; }
  judge "$2" "$3" "$4" "$5"; exit $?
fi
WARMUP=${WARMUP:-60}; SETTLE=${SETTLE:-10}; RUNS=${RUNS:-3}
arguments "$@" || exit 2
SECS=$1; LABEL=$2; shift 2
for p in "$@"; do [ -n "$(secs "$p")" ] || { echo "pid $p: no such process"; exit 1; }; done
ROOTS="$*"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pl-overhead.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT TERM

echo "## $LABEL — $(date -u +%FT%TZ), $(sysctl -n hw.model), macOS $(sw_vers -productVersion), $(pmset -g batt | head -1 | sed "s/Now drawing from //;s/'//g")"
echo "method: warm-up ${WARMUP} s; ${RUNS} windows of ${SECS} s, each after a ${SETTLE} s settle; CPU time as % of one logical core; median and range"
sleep "$WARMUP"

: > "$WORK/names"; : > "$WORK/values"; : > "$WORK/combined"; : > "$WORK/brief"; : > "$WORK/memory"; : > "$WORK/wakeups"; : > "$WORK/window"
MISSING=0
run=1
while [ "$run" -le "$RUNS" ]; do
  sleep "$SETTLE"
  descendants $ROOTS > "$WORK/start"
  : > "$WORK/before"; : > "$WORK/seen"
  for p in $ROOTS $(awk '{print $1}' "$WORK/start"); do echo "$p $(secs "$p")" >> "$WORK/before"; done
  ARGS=(); for p in $(awk '{print $1}' "$WORK/before"); do ARGS+=(-pid "$p"); done
  T0=$(date +%s)
  top -l 2 -s "$SECS" -stats pid,command,cpu,mem,idlew,power "${ARGS[@]}" 2>/dev/null > "$WORK/top" &
  TOPPID=$!
  while kill -0 "$TOPPID" 2>/dev/null; do descendants $ROOTS >> "$WORK/seen"; sleep 1; done
  wait "$TOPPID"
  T1=$(date +%s); D=$((T1 - T0)); [ "$D" -gt 0 ] || D=1
  echo "run $run (${D} s):"
  SUM=0; : > "$WORK/measured"
  # The listed processes and those they had already started when the window opened.
  while read -r p a; do
    name=$( { ps -o command= -p "$p" 2>/dev/null || awk -v p="$p" '$1 == p { $1 = ""; $2 = ""; print substr($0, 3) }' "$WORK/start"; } | head -1)
    name=$(label_of "$name")
    b=$(secs "$p")
    case " $ROOTS " in *" $p "*) kind=listed;; *) kind=child;; esac
    if [ -z "$a" ] || [ -z "$b" ]; then
      if [ "$kind" = listed ]; then echo "  pid $p: gone before the window ended"; MISSING=1; else echo "$p $name" >> "$WORK/brief"; fi
      continue
    fi
    pct=$(awk -v a="$a" -v b="$b" -v d="$D" 'BEGIN { printf "%.2f", (b - a) / d * 100 }')
    SUM=$(awk -v s="$SUM" -v p="$pct" 'BEGIN { printf "%.2f", s + p }')
    line=$(awk '/^PID/{n++} n==2' "$WORK/top" | awk -v p="$p" '$1 == p { print "mem " $(NF-2) "  idle wake-ups " $(NF-1) "  energy impact " $NF }')
    if [ -n "$line" ]; then echo "$p" >> "$WORK/measured"; elif [ "$kind" = listed ]; then MISSING=1; fi
    printf "  %-7s %-34s %-6s %7s %%   %s\n" "$p" "$name" "$kind" "$pct" "$line"
    grep -q "^$p " "$WORK/names" || echo "$p $kind $name" >> "$WORK/names"
    echo "$p $pct" >> "$WORK/values"
  done < "$WORK/before"
  echo "$SUM" >> "$WORK/combined"
  # Memory and wake-ups of the same processes. top writes 159M+, 7776K, 1G- and 493+ .
  awk '/^PID/{n++} n==2' "$WORK/top" | awk -v ids="$(awk '{printf "%s ", $1}' "$WORK/measured")" '
    BEGIN { n = split(ids, k, " "); for (i = 1; i <= n; i++) want[k[i]] = 1 }
    $1 in want { v = $(NF-2); u = v; gsub(/[^BKMG]/, "", u); gsub(/[^0-9.]/, "", v)
      mem += v * (u == "G" ? 1024 : u == "K" ? 1 / 1024 : u == "B" ? 1 / 1048576 : 1)
      v = $(NF-1); gsub(/[^0-9]/, "", v); wake += v }
    END { printf "%.1f %d\n", mem, wake }' > "$WORK/sums"
  read -r mem wake < "$WORK/sums"
  echo "$mem" >> "$WORK/memory"; echo "$wake" >> "$WORK/wakeups"; echo "$D" >> "$WORK/window"
  # Started during the window: seen, not measured.
  awk -v before="$(awk '{printf "%s ", $1}' "$WORK/before")" 'BEGIN { n = split(before, b, " "); for (i = 1; i <= n; i++) old[b[i]] = 1 } !($1 in old)' "$WORK/seen" |
    while read -r p _ command; do echo "$p $(label_of "$command")"; done >> "$WORK/brief"
  run=$((run + 1))
done

echo "summary (median, lowest – highest):"
while read -r p kind name; do
  read -r m lo hi n <<< "$(awk -v p="$p" '$1 == p { print $2 }' "$WORK/values" | stats)"
  printf "  %-7s %-34s %-6s %7s %%  (%s – %s, %s of %s runs)\n" "$p" "$name" "$kind" "$m" "$lo" "$hi" "$n" "$RUNS"
done < "$WORK/names"
read -r m lo hi n <<< "$(stats < "$WORK/combined")"
echo "combined: $m % of one core ($lo – $hi over $n runs)"
read -r mem memlo memhi _ <<< "$(stats < "$WORK/memory")"
read -r wake wakelo wakehi _ <<< "$(stats < "$WORK/wakeups")"
read -r window _ _ _ <<< "$(stats < "$WORK/window")"
echo "combined memory: $mem MB ($memlo – $memhi); idle wake-ups per window: $wake ($wakelo – $wakehi)"
if [ -s "$WORK/brief" ]; then
  echo "started or ended inside a window, so not in the figures:"
  sort -u "$WORK/brief" | awk '{ $1 = ""; print substr($0, 2) }' | sort | uniq -c | awk '{ n = $1; $1 = ""; print "  " substr($0, 2) " ×" n }'
fi
[ "${NO_LIMITS:-0}" = 1 ] && exit 0
judge "$m" "$mem" "$wake" "$window"; code=$?
[ "$MISSING" = 0 ] || { echo "OVER: a process was not measured to the end, so this run cannot pass"; code=1; }
exit $code
