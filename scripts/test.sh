#!/bin/bash
# Runs the unit tests. With the Command Line Tools (no Xcode) a build right after a source
# change sometimes cannot find the swift-testing macro plugin; running again fixes it.
cd "$(dirname "$0")/.."
for attempt in 1 2 3 4; do
  out=$(swift test 2>&1); code=$?
  echo "$out" | grep -q "TestingMacros' not found" || break
  [ $attempt = 4 ] && { echo "swift-testing macro plugin not found after 4 attempts"; exit 2; }
done
# The failures, and not the tests that are skipped here on purpose, which carry the same sign.
show() { echo "$out" | sed -E 's/\x1b\[[0-9;]*m//g' | grep -E "✘|Test run with|error:" | grep -vE " skipped\.$| skipped: " | cut -c1-400 | head -80; echo "(${SECONDS} s since the start)"; }
show
# Not built, or stopped half way: there is nothing more to try.
echo "$out" | grep -q "Test run with" || { echo "$out" | tail -20; [ $code = 0 ] && code=2; exit $code; }
# The app's own model over a pretend helper. It reads files in the home folder, so it gets an empty
# one, in the read-only mode that also draws the pictures: no helper is asked and nothing is changed.
# Also after a failure above, so that one run on a build machine names everything that fails.
isolated() {
  local home; home=$(mktemp -d "${TMPDIR:-/tmp}/perflimiter-test.XXXXXX") || exit 2
  out=$(CFFIXED_USER_HOME="$home" PERFLIMITER_SNAPSHOT_DIR="$home/pictures" PERFLIMITER_SNAPSHOT_ISOLATED=1 \
        swift test --skip-build --filter "$1" 2>&1); local result=$?
  rm -rf "$home"
  show
  # It ended before its last test: say where, or the tests after that point would be missed without a word.
  echo "$out" | grep -q "Test run with" || { echo "$1 did not reach its end (exit $result). Its last lines:"; echo "$out" | tail -25 | cut -c1-400; [ $result = 0 ] && result=2; }
  if [ $result = 0 ] && ! echo "$out" | grep -qE "Test run with [1-9]"; then echo "no test ran for $1"; result=2; fi
  [ $code = 0 ] && code=$result
}
isolated WholeApp
# On their own: they use the same preferences as WholeApp, whose tests take turns only among themselves.
isolated HardwarePage
isolated SidebarStandsStill
exit $code
