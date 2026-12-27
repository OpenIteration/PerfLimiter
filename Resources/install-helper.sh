#!/bin/bash
# Installs the PerfLimiter root helper as a LaunchDaemon. Run as root: install-helper.sh <PerfLimiter.app>
set -euo pipefail
APP="${1:?usage: install-helper.sh /path/to/PerfLimiter.app}"
LABEL=com.perflimiter.helper
SRC="$APP/Contents/Library/LaunchServices/$LABEL"
PLIST="$APP/Contents/Resources/$LABEL.plist"
[ "$(id -u)" = 0 ] || { echo "must run as root"; exit 1; }
[ -f "$SRC" ] && [ -f "$PLIST" ] || { echo "helper files missing from $APP"; exit 1; }
# A downloaded app carries macOS's quarantine mark, `install` copies it to the new files, and launchd
# then refuses to load the helper ("Bootstrap failed: 5"). So the mark is taken off what was installed.
unquarantine() { /usr/bin/xattr -d com.apple.quarantine "$1" 2>/dev/null || true; }
# bootout can return before the old job has gone, and the next step must not run beside it: the helper
# may still be giving the Mac back. Waits until launchd no longer lists the job, 20 s at the most.
wait_unloaded() { local i; for ((i = 0; i < 100; i++)); do launchctl print "system/$LABEL" >/dev/null 2>&1 || return 0; sleep 0.2; done; }

# Stop an older copy first. It gives live limits back on SIGTERM and keeps the saved settings. The new
# copy switches the limits on again only with "Resume limits after a normal restart", and not when the
# old copy was 2.5.0 or earlier: those did not save whose limits they were.
if launchctl print "system/$LABEL" >/dev/null 2>&1; then
  launchctl bootout "system/$LABEL" 2>/dev/null || true
  wait_unloaded
fi
install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
install -o root -g wheel -m 755 "$SRC" "/Library/PrivilegedHelperTools/$LABEL"
unquarantine "/Library/PrivilegedHelperTools/$LABEL"
install -o root -g wheel -m 644 "$PLIST" "/Library/LaunchDaemons/$LABEL.plist"
unquarantine "/Library/LaunchDaemons/$LABEL.plist"
install -d -o root -g wheel -m 755 "/Library/Application Support/PerfLimiter"
if [ -f "$APP/Contents/MacOS/plctl" ]; then
  # Only when it is missing: an existing folder keeps its owner and permissions.
  [ -d /usr/local/bin ] || install -d -o root -g wheel -m 755 /usr/local/bin
  install -o root -g wheel -m 755 "$APP/Contents/MacOS/plctl" /usr/local/bin/plctl
  unquarantine /usr/local/bin/plctl
fi
launchctl enable "system/$LABEL" 2>/dev/null || true
launchctl bootstrap system "/Library/LaunchDaemons/$LABEL.plist"
echo "installed"
