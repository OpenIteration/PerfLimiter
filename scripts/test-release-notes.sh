#!/bin/bash
# Checks scripts/release-notes.sh on a made-up changelog and on the real one. Publishes nothing.
cd "$(dirname "$0")/.." || exit 1
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pl-notes-test.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT
failed=0
check() { if [ "$2" = "$3" ]; then echo "  ok    $1"; else echo "  FAIL  $1: got $2"; failed=1; fi; }

cat > "$WORK/log.md" <<'MD'
## [Unreleased]
- not yet

## [1.2.0] — 2026-01-01

A sentence that
goes on.
### Added
- One entry
  **with bold** words.
- Another
  - inside it
    and on

```bash
first
second
```
| a | b |
|---|---|

## [1.1.0] — 2025-01-01
- old
MD
cat > "$WORK/want.md" <<'MD'

A sentence that goes on.
### Added
- One entry **with bold** words.
- Another
  - inside it and on

```bash
first
second
```
| a | b |
|---|---|
MD
PL_CHANGELOG="$WORK/log.md" scripts/release-notes.sh 1.2.0 > "$WORK/got.md"
check "wrapped lines are joined; code, tables and lists stay" "$(sed '/^---$/,$d' "$WORK/got.md")" "$(cat "$WORK/want.md")"
check "the install part names the version" "$(grep -c 'PerfLimiter-1.2.0.dmg' "$WORK/got.md")" 1
check "a dot is only a dot" "$(PL_CHANGELOG="$WORK/log.md" scripts/release-notes.sh 1x2.0 2>&1)" "No CHANGELOG entry for 1x2.0"
check "the paragraph for a copy that is not notarized" "$(grep -c "isn't notarized" "$WORK/got.md")" 1
check "left out of a notarized release" "$(PL_NOTARIZE=1 PL_CHANGELOG="$WORK/log.md" scripts/release-notes.sh 1.2.0 | grep -c "notarized")" 0

v=$(sed -n '/CFBundleShortVersionString/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' Resources/Info.plist)
scripts/release-notes.sh "$v" > "$WORK/real.md"
check "this version has notes" "$?" 0
# No word may be lost or added by the joining.
words() { tr -s ' \n\t' '\n\n\n' | sed '/^$/d'; }
check "version $v: every word is kept, in order" "$(sed '/^---$/,$d' "$WORK/real.md" | words | cksum)" \
  "$(awk -v v="$v" 'index($0, "## [" v "]") == 1 {on=1; next} on && /^## \[/ {exit} on' CHANGELOG.md | words | cksum)"
check "version $v: no entry goes on in a second line" "$(awk '/^```/ {c=!c} !c && /^ +[^ -]/' "$WORK/real.md" | wc -l | tr -d ' ')" 0

[ $failed = 0 ] && echo "All release-notes checks passed." || echo "Some release-notes checks failed."
exit $failed
