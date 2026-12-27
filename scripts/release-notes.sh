#!/bin/bash
# Prints the GitHub release notes for one version: its section of CHANGELOG.md, then .github/release-install.md.
# GitHub shows every line end in release notes as a line break, so wrapped lines are joined here.
# Usage: scripts/release-notes.sh 2.6.0      (PL_NOTARIZE=1 leaves the "not notarized" paragraph out)
set -euo pipefail
cd "$(dirname "$0")/.."
v="${1:?usage: scripts/release-notes.sh <version>}"

section=$(awk -v v="$v" '
  index($0, "## [" v "]") == 1 {on=1; next}
  on && /^## \[/ {exit}
  on {print}
' "${PL_CHANGELOG:-CHANGELOG.md}")
[ -n "$section" ] || { echo "No CHANGELOG entry for $v" >&2; exit 1; }

if [ "${PL_NOTARIZE:-}" = 1 ]; then drop='/<!-- unnotarized:start -->/,/<!-- unnotarized:end -->/d'; else drop='/<!-- unnotarized:/d'; fi

# A line goes on with the one before it unless one of the two is blank, code, a heading, a rule, a table or a
# quote, or it starts a list entry of its own.
{ printf '%s\n' "$section"; sed -e "$drop" -e "s/VERSION/$v/g" .github/release-install.md; } | awk '
  function flush() { if (held) print text; held = 0 }
  /^[ \t]*```/ { flush(); code = !code; print; next }
  code { print; next }
  /^[ \t]*$/ || /^#+ / || /^---+[ \t]*$/ || /^[ \t]*[|>]/ || /^<!--/ { flush(); print; next }
  /^[ \t]*([-*+]|[0-9]+[.)]) / { flush(); text = $0; held = 1; next }
  held { sub(/^[ \t]+/, ""); text = text " " $0; next }
  { text = $0; held = 1 }
  END { flush() }
'
