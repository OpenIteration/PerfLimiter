#!/bin/bash
# Removes the PerfLimiter helper and restores normal behaviour. Run as root.
# (Arguments are ignored; the app passes its bundle path.)
LABEL=com.perflimiter.helper
[ "$(id -u)" = 0 ] || { echo "must run as root: sudo $0"; exit 1; }
# bootout can return before the old job has gone, and the next step must not run beside it: the helper
# may still be giving the Mac back. Waits until launchd no longer lists the job, 20 s at the most.
wait_unloaded() { local i; for ((i = 0; i < 100; i++)); do launchctl print "system/$LABEL" >/dev/null 2>&1 || return 0; sleep 0.2; done; }
# 1. Stop the daemon. On SIGTERM it resumes paused apps, removes the GPU cap and restores
#    Low Power Mode to what it was.
launchctl bootout "system/$LABEL" 2>/dev/null || true
wait_unloaded
# 2. Belt and braces: the same restore, run directly from the saved state.
#    Every change still recorded as ours is undone and verified first. Only when that worked (exit 0)
#    is anything removed. Otherwise the helper and its records stay, so the restore can be finished.
HELPER="/Library/PrivilegedHelperTools/$LABEL"
STATE="/Library/Application Support/PerfLimiter"
if [ -x "$HELPER" ]; then
  rc=0; "$HELPER" --recover || rc=$?
  if [ "$rc" -ne 0 ]; then
    launchctl bootstrap system "/Library/LaunchDaemons/$LABEL.plist" 2>/dev/null || true
    case "$rc" in
      3) echo "A setting could not be restored yet. Nothing was removed. Open PerfLimiter and press Retry (or run: plctl retry), then uninstall again." >&2 ;;
      4) echo "Nothing was removed: PerfLimiter's record of its changes cannot be read, so a setting may still be changed. Check the energy mode in System Settings > Battery (on a desktop Mac: Energy). A changed GPU memory limit may also still be set: it ends when you restart the Mac, or at once with: sudo sysctl iogpu.wired_limit_mb=0. Then move the damaged file (journal.json or throttled.json) out of $STATE and uninstall again." >&2 ;;
      *) echo "Nothing was removed: the restore stopped before it finished (status $rc). Uninstall again. If this repeats, install the helper again in PerfLimiter first." >&2 ;;
    esac
    exit "$rc"
  fi
elif [ -e "$STATE/journal.json" ]; then
  echo "Nothing was removed: the helper is missing, but its record of changes is still there. Install the helper again in PerfLimiter, then uninstall." >&2
  exit 5
fi
# 3. Remove files (only this app's own).
rm -f "/Library/LaunchDaemons/$LABEL.plist" "$HELPER" /usr/local/bin/plctl
rm -rf "$STATE"
rm -f /Library/Logs/PerfLimiter-helper.log /Library/Logs/PerfLimiter-helper.log.1 /Library/Logs/PerfLimiter-helper.err.log
echo "PerfLimiter helper removed; macOS manages performance."
