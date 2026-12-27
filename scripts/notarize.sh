#!/bin/bash
# notarize.sh: sends a Developer ID signed PerfLimiter.app or .dmg to Apple and staples the ticket.
# Optional: nothing runs it unless you ask. It needs a paid Apple Developer account. See docs/releasing.md.
# Usage: scripts/notarize.sh <path/to/PerfLimiter.app | path/to/PerfLimiter-x.y.z.dmg>
# Credentials, one of:
#   PL_NOTARY_PROFILE   a profile you saved with "xcrun notarytool store-credentials"
#   PL_NOTARY_APPLE_ID, PL_NOTARY_TEAM_ID and PL_NOTARY_PASSWORD (an app-specific password; for CI)
set -euo pipefail

TARGET="${1:?path to PerfLimiter.app or a .dmg}"
case "$TARGET" in *.app|*.dmg) ;; *) echo "not a .app or .dmg: $TARGET" >&2; exit 2 ;; esac
[ -e "$TARGET" ] || { echo "not found: $TARGET" >&2; exit 2; }

if [ -n "${PL_NOTARY_PROFILE:-}" ]; then
  CRED=(--keychain-profile "$PL_NOTARY_PROFILE")
elif [ -n "${PL_NOTARY_APPLE_ID:-}" ] && [ -n "${PL_NOTARY_TEAM_ID:-}" ] && [ -n "${PL_NOTARY_PASSWORD:-}" ]; then
  CRED=(--apple-id "$PL_NOTARY_APPLE_ID" --team-id "$PL_NOTARY_TEAM_ID" --password "$PL_NOTARY_PASSWORD")
else
  echo "no notary credentials: set PL_NOTARY_PROFILE, or PL_NOTARY_APPLE_ID, PL_NOTARY_TEAM_ID and PL_NOTARY_PASSWORD" >&2
  exit 2
fi

SEND="$TARGET"
if [[ "$TARGET" == *.app ]]; then            # Apple takes an archive of the app; the ticket goes on the app itself
  WORK="$(mktemp -d)"
  trap 'rm -rf "$WORK"' EXIT
  SEND="$WORK/PerfLimiter.zip"
  ditto -c -k --keepParent "$TARGET" "$SEND"
fi

xcrun notarytool submit "$SEND" "${CRED[@]}" --wait
# Stapling fails when Apple did not accept the upload, so a refused build stops here.
xcrun stapler staple "$TARGET"
xcrun stapler validate "$TARGET"
echo "Notarized and stapled: $TARGET"
