#!/bin/bash
# Checks which folders measure-app.sh may fill and empty. Nothing is built, started or measured; all files are in a
# temporary folder.
cd "$(dirname "$0")/.." || exit 1
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pl-measure-test.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT
failed=0
check() { if eval "$2"; then echo "  ok    $1"; else echo "  FAIL  $1"; failed=1; fi; }
claimed() { bash -c '. scripts/measure-app.sh; claim "$@"' claim "$@" >/dev/null 2>&1; }
state() { (cd "$1" && find . | sort | shasum); }

mkdir -p "$WORK/mine/keep"; echo 1 > "$WORK/mine/keep/file.txt"; echo 2 > "$WORK/mine/notes.txt"; before=$(state "$WORK/mine")
check "a folder with files in it is refused" '! claimed "$WORK/mine"'
check "also by the command itself, with a tag that does not exist" '! scripts/measure-app.sh prepare "$WORK/mine" v0-no-such-tag >/dev/null 2>&1'
ln -s "$WORK/mine" "$WORK/link"
check "and through a link" '! claimed "$WORK/link"'
check "and nothing in it was touched" '[ "$(state "$WORK/mine")" = "$before" ]'
check "a file is refused" '! claimed "$WORK/mine/notes.txt" && [ "$(cat "$WORK/mine/notes.txt")" = 2 ]'
check "a new folder is taken" 'claimed "$WORK/a b/new" && [ -d "$WORK/a b/new" ]'
mkdir "$WORK/empty"
check "an empty folder is taken" 'claimed "$WORK/empty"'
mkdir "$WORK/empty/Sources" "$WORK/empty/.build"
check "a wrong tag stops before anything is emptied" '! claimed "$WORK/empty" v0-no-such-tag && [ -d "$WORK/empty/Sources" ]'
check "and makes no folder" '! claimed "$WORK/never" v0-no-such-tag && [ ! -e "$WORK/never" ]'
check "a folder it made is emptied, but for the build products" 'claimed "$WORK/empty" && [ ! -e "$WORK/empty/Sources" ] && [ -d "$WORK/empty/.build" ]'
check "the repository and its folders are refused" '! claimed . && ! claimed docs && ! claimed docs/new-folder && [ -f docs/overhead.md ] && [ ! -e docs/new-folder ]'
check "/Applications is refused" '! claimed /Applications && ! claimed /Applications/PerfLimiter.app && ! claimed /Applications/pl-measure-test/new && [ ! -e /Applications/pl-measure-test ]'
[ $failed = 0 ] && echo "all passed"
exit $failed
