#!/bin/bash
# check-secrets.sh: stops a build or release when a key, token or private file is about to be published.
# Usage: scripts/check-secrets.sh                 the files git tracks in this repository
#        scripts/check-secrets.sh <file-or-dir>   what is about to be shipped, for example the app bundle
# It looks for well-known key shapes and file names only. Passing is not proof that nothing is secret,
# and it does not read the git history. A finding names the file, never the matching text.
set -euo pipefail

CONTENT='-----BEGIN [A-Z ]*PRIVATE KEY( BLOCK)?-----'
CONTENT+='|gh[pousr]_[A-Za-z0-9]{36}'
CONTENT+='|github_pat_[A-Za-z0-9_]{60}'
CONTENT+='|AKIA[0-9A-Z]{16}'
CONTENT+='|xox[abprs]-[0-9]{8,}-[A-Za-z0-9-]{10,}'
CONTENT+='|AIza[0-9A-Za-z_-]{35}'
CONTENT+='|(^|[^A-Za-z0-9_-])sk-(ant-|proj-)?[A-Za-z0-9_-]{40}'
CONTENT+='|(sk|rk)_live_[0-9A-Za-z]{24}'
NAMES='(^|/)(\.env(\..*)?|id_(rsa|ed25519|ecdsa)|payment-links\.json|.*\.(p12|pfx|p8|pem|key|keychain|keychain-db|mobileprovision|provisionprofile))$'

if [ $# -eq 0 ]; then
  cd "$(dirname "$0")/.."
  list() { git ls-files -z; }
else
  for p in "$@"; do [ -e "$p" ] || { echo "not found: $p" >&2; exit 2; }; done
  TARGETS=("$@")
  list() { find "${TARGETS[@]}" -type f -print0; }
fi

found=0 seen=0
while IFS= read -r -d '' f; do
  [ -f "$f" ] && [ ! -L "$f" ] || continue
  seen=$((seen + 1))
  if printf '%s\n' "$f" | grep -Eq "$NAMES"; then echo "private file: $f"; found=1; fi
  # -a: keys inside binaries count too. LC_ALL=C: binary bytes must not stop the search.
  rc=0; LC_ALL=C grep -aEq -e "$CONTENT" -- "$f" || rc=$?
  case $rc in
    0) echo "looks like a key or token: $f"; found=1 ;;
    1) ;;
    *) echo "could not read: $f"; found=1 ;;
  esac
done < <(list)

[ "$seen" -gt 0 ] || { echo "no files to check" >&2; exit 2; }
[ "$found" = 0 ] && echo "No keys, tokens or private files found in $seen files." || { echo "Secrets check failed." >&2; exit 1; }
