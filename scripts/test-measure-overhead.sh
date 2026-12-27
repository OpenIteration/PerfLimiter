#!/bin/bash
# Checks measure-overhead.sh against stand-in processes. Nothing of PerfLimiter is started, and
# nothing on the Mac is changed: the stand-ins sleep, and one does a few milliseconds of sums.
cd "$(dirname "$0")/.." || exit 1
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pl-overhead-test.XXXXXX") || exit 1
failed=0
check() { if eval "$2"; then echo "  ok    $1"; else echo "  FAIL  $1"; failed=1; fi; }

. scripts/measure-overhead.sh
check "median of an odd number of runs, with its range" '[ "$(printf "3\n1\n2\n" | stats)" = "2.00 1.00 3.00 3" ]'
check "median of an even number of runs" '[ "$(printf "10\n2\n4\n8\n" | stats)" = "6.00 2.00 10.00 4" ]'
check "no runs give no figure" '! printf "" | stats >/dev/null'
check "a watchdog is named" '[ "$(label_of "/x/com.perflimiter.helper --watchdog 12")" = "com.perflimiter.helper (watchdog)" ]'
check "other programs keep their name" '[ "$(label_of "/usr/bin/powermetrics --samplers cpu_power")" = "powermetrics" ]'
set +u

# A stand-in "helper": one child that stays (called like the watchdog), children that come and go.
cat > "$WORK/dog" <<'DOG'
#!/bin/bash
while :; do sleep 1; done
DOG
cat > "$WORK/standin" <<'STAND'
#!/bin/bash
"$1" --watchdog $$ &
while :; do i=0; while [ $i -lt 300 ]; do i=$((i + 1)); done; sleep 0.7; done
STAND
chmod +x "$WORK/dog" "$WORK/standin"
"$WORK/standin" "$WORK/dog" &
stand=$!
disown "$stand"      # no "Terminated" line at the end
sleep 0.5
dog=$(pgrep -P "$stand" -f -- --watchdog | head -1)
stop() {
  [ -n "${stand:-}" ] && kill "$stand" 2>/dev/null
  [ -n "${dog:-}" ] && kill "$dog" 2>/dev/null
  rm -rf "$WORK"
}
trap stop EXIT

out=$(WARMUP=1 SETTLE=1 RUNS=3 scripts/measure-overhead.sh 3 stand-in "$stand" 2>&1); code=$?
echo "$out" | sed 's/^/    | /'
check "it ends well" '[ $code = 0 ]'
check "the method is stated" 'echo "$out" | grep -q "^method: warm-up 1 s; 3 windows of 3 s, each after a 1 s settle"'
check "three windows are reported" '[ "$(echo "$out" | grep -c "^run ")" = 3 ]'
check "the watchdog child is found and measured" 'echo "$out" | grep -Eq "^  $dog .*\(watchdog\) +child .*3 of 3 runs"'
check "the listed process has a median and a range" 'echo "$out" | grep -Eq "^  $stand .*listed +[0-9.]+ %  \([0-9.]+ – [0-9.]+, 3 of 3 runs\)"'
check "a combined figure with its range" 'echo "$out" | grep -Eq "^combined: [0-9.]+ % of one core \([0-9.]+ – [0-9.]+ over 3 runs\)"'
check "short-lived children are listed, not measured" 'echo "$out" | grep -Eq "^  sleep ×[0-9]+"'
check "a pid that is not there is refused" '! scripts/measure-overhead.sh 3 none 999999 >/dev/null 2>&1'
check "zero runs are refused" '! RUNS=0 WARMUP=0 SETTLE=0 scripts/measure-overhead.sh 3 none "$stand" >/dev/null 2>&1'
refused() { RUNS=3 WARMUP=0 SETTLE=0 arguments "$@" >/dev/null 2>&1; [ $? = 2 ]; }
check "bad arguments end with 2" 'refused && refused 3 none && refused 0 none 1 && refused x none 1'

[ $failed = 0 ] && echo "All overhead-script checks passed." || echo "Some overhead-script checks failed."
exit $failed
