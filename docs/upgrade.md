# Update PerfLimiter on a Mac, or go back

PerfLimiter doesn't update itself. You replace the app, and sometimes the helper with it. Windows isn't covered here.

**What was tried:** the scripts that update and remove the helper have automatic tests with pretend system commands
(`UpdateUninstallTests`, `InstallScriptTests`). On 26 December 2026, on GitHub's
virtual Macs (macOS 15.8 and 26.7) and with the real helper, a fresh install, the update from 2.4.2 and 2.5.0 to 2.6.0,
going back, and removing worked. The app stayed open for 20 seconds and saved levels were kept. Those Macs have no fans, no battery and no
GPU power control, so no fan, battery or GPU limit was tried. A CPU limit of 40 % slowed busy test programs there, and they ran at
full speed again after it was switched off. None of this was tried on a physical Mac.

## Before you start

- [ ] Finish or stop anything that is measuring: **Check**, **Calibrate**, **Did it help?** or a benchmark.
- [ ] Note your version: **Settings → Helper** shows the helper's, Finder → **Get Info** the app's.
- [ ] Read "Changed" and "Not tested" for the new version in [CHANGELOG.md](../CHANGELOG.md).
- [ ] If the panel says *Restore pending*, press **Retry** and don't go on until it is gone.
- [ ] Press **Quit & restore** in the panel. It gives your settings back and ends the app.
- [ ] Keep what you would miss, while the app is closed. In Terminal:

  ```bash
  B=~/Desktop/PerfLimiter-backup-$(date +%Y%m%d-%H%M%S)
  mkdir "$B"
  cp -R ~/Library/"Application Support"/PerfLimiter "$B"/
  defaults export com.perflimiter.app "$B"/preferences.plist
  ```

  Each backup gets its own folder, named after the date and time, so a later one never replaces it. These are your history, profiles and choices. They can name apps you use, so don't post them.

## Update

- [ ] Download the `.dmg` and its `.sha256` from the [releases](../../../releases) and check it in the folder they are in:
      `shasum -a 256 -c PerfLimiter-<version>.dmg.sha256` has to say `OK`.
- [ ] Open the disk image and drag PerfLimiter to Applications. Choose **Replace**.
- [ ] Open it. If macOS blocks it, choose **System Settings → Privacy & Security → Open Anyway**. The app is not notarized by
      Apple.
- [ ] If the panel offers **Update Helper…**, press it and enter an administrator password. The app compares the helper files,
      so it also asks when only the build differs. **Not now** leaves the old helper working; newer controls may then not work.

**Quit & restore** has already switched your limits off, so switch them on once more after the update. Limits that are on when you press
**Update Helper…** end too. Only when updating from 2.6.0 or later do the CPU and GPU limits then come back, and only with **Resume limits
after a normal restart** on.

2.5.0 and earlier could answer *Bootstrap failed: 5* when a downloaded copy installed the helper. Since 2.6.0 the installer takes
the quarantine mark off the files it installs. The fault could not be reproduced, so neither this nor the way around it for 2.5.0 is
proven. For an older version see [Go back](#go-back-to-the-version-before).

## Check that it worked

- [ ] **Settings → Helper** says *Running* with the new version and no *update available*.
- [ ] The panel says *Auto*, and **General → How to undo?** (since 2.6.0) lists no change you don't expect.
- [ ] Your history, saved app budgets and menu bar style are still there.
- [ ] Switch **Limit performance** on, move the GPU slider, look at **What's being applied**, and switch it off again.
- [ ] After a macOS update too: run **Settings → Check**. It takes about a minute, puts load on the Mac and changes settings
      while it runs, then puts them back. Save your work first.

What is different in 2.9.0: **Settings → Advanced → AI Assistant** is new and off. It does nothing until you switch it on and connect it to DENBOX AI
0.19.1 or newer. The helper does the same as in 2.8.0 and only its version number changed.

What is different in 2.8.0: pointing at a running app for two seconds opens a card with its CPU budget, the panel has a last row
**Expert Mode**, and **Settings → Battery** can ask for a maximum charge. None of them changes anything until you do. The helper does the same as
in 2.7.0 and only its version number changed. A maximum charge set through `batt` or Apple's shortcut belongs to them, so it stays when PerfLimiter goes.

What is different in 2.7.0: only the look. The helper does the same as in 2.6.0 and only its version number changed. **Settings → General →
Honeycomb and star sliders** brings the earlier look back.

What is different in 2.6.0: the page *Monitor* is called *Now*, and *All readings* in the panel opens it. The first GPU limit, fixed
fan speed or own GPU memory size is asked about once unless it was in use already (ticked for Optimize counts). In the panel, the graphs, readings
and apps now stand above **Limit performance**. Optimize still doesn't start by itself when the app opens; *Resume Optimize after a normal
restart* is a new option, off until you choose it. `plctl set` and `plctl fan` now also
end the full fan speed and larger GPU memory of Sustained performance, and `plctl overclock off` ends only Sustained performance.

## Go back to the version before

Remove the helper **with the version that installed it**, before you replace the app. It knows how to undo everything it
wrote down; an older one may not.

- [ ] Do all of *Before you start*, the backup included. It closes the app.
- [ ] Open PerfLimiter again. The next two steps need it.
- [ ] Press **Restore everything** in the panel and wait until it says that everything is restored.
- [ ] **Settings → Helper → Uninstall Helper…** (called **Uninstall…** up to 2.5.0), not **Uninstall PerfLimiter…**. The helper gives everything back once more. If something could not be restored,
      nothing is removed and the message says what to do. **Don't go on until it says that the helper was removed.**
- [ ] Quit PerfLimiter and move `/Applications/PerfLimiter.app` to the Trash.
- [ ] Get the older version from the [releases](../../../releases), check its `.sha256`, drag it to Applications and open it.
      If macOS blocks it, choose **System Settings → Privacy & Security → Open Anyway**.
- [ ] Only for **2.5.0 and earlier**, and only after the `.sha256` said `OK`: their installer copies macOS's quarantine mark
      to the helper, and macOS then refuses to start it. Take the mark off the app first, in Terminal:

      ```bash
      xattr -dr com.apple.quarantine /Applications/PerfLimiter.app
      ```

- [ ] Press **Install Helper…** and go through *Check that it worked*.

If Install Helper answers *Bootstrap failed: 5*, the mark was still there. Nothing on the Mac is limited then: the newer helper
gave everything back before it was removed, and the older one never started. Run the command above and press the button again.

What to expect:

- The helper starts fresh: its levels, **Never pause** list and **Resume limits after a normal restart** go with it.
- The older app keeps your preferences and history, and ignores files it doesn't know, such as `profiles.json` and `goals.json`. They are
  still there when you update again. The ticks on the **Optimize** page go both ways; look at them before you press Start.
- If the older app behaves oddly, quit it and put back the backup you made **before the update**, not the one you made before
  going back: the date is in the folder's name. Replace `~/Library/Application Support/PerfLimiter` with the copy in it, then run
  `defaults import com.perflimiter.app` followed by the path of its `preferences.plist`.
- Don't go back before 2.0.0. The older helper keeps no record of what it changed.

## If something is stuck

| What you see | What to do |
|---|---|
| *Restore pending* | Press **Retry**. The helper also tries by itself. **How to undo?** gives the way by hand |
| *Nothing was removed* while uninstalling | Do what the message says and uninstall again. The files stay on purpose, so that nothing is forgotten |
| *Bootstrap failed: 5* with 2.5.0 or earlier | Nothing is limited. Take the quarantine mark off as in [Go back](#go-back-to-the-version-before), then install the helper again |
| The helper doesn't start | **Settings → Helper → Reinstall Helper…**. Its log is `/Library/Logs/PerfLimiter-helper.log` |
| The app is gone and the helper is still there | Install the same version again and use **Settings → Helper → Uninstall Helper…** (up to 2.5.0: **Uninstall…**) there |

Taking a bad release back for everyone is a job for maintainers: [releasing.md](releasing.md#taking-a-release-back).
