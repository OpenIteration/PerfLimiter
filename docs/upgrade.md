# Update PerfLimiter on a Mac, or go back

PerfLimiter doesn't update itself. You replace the app, and sometimes the helper with it. Windows isn't covered here.

**What was tried:** the scripts that update and remove the helper have automatic tests with pretend system commands
(`UpdateUninstallTests`, `InstallScriptTests`). There is no record of a full update, or of going back, on a real Mac.
The steps come from reading the code.

## Before you start

- [ ] Finish or stop anything that is measuring: **Check**, **Calibrate**, **Did it help?** or a benchmark.
- [ ] Note your version: **Settings → Helper** shows the helper's, Finder → **Get Info** the app's.
- [ ] Read "Changed" and "Not tested" for the new version in [CHANGELOG.md](../CHANGELOG.md).
- [ ] If the panel says *Restore pending*, press **Retry** and don't go on until it is gone.
- [ ] Press **Quit & restore** in the panel. It gives your settings back and ends the app.
- [ ] Keep what you would miss, while the app is closed. In Terminal:

  ```bash
  mkdir -p ~/Desktop/PerfLimiter-backup
  cp -R ~/Library/"Application Support"/PerfLimiter ~/Desktop/PerfLimiter-backup/
  defaults export com.perflimiter.app ~/Desktop/PerfLimiter-backup/preferences.plist
  ```

  These are your history, profiles and choices. They can name apps you use, so don't post them.

## Update

- [ ] Download the `.dmg` and its `.sha256` from the [releases](../../../releases) and check it in the folder they are in:
      `shasum -a 256 -c PerfLimiter-<version>.dmg.sha256` has to say `OK`.
- [ ] Open the disk image and drag PerfLimiter to Applications. Choose **Replace**.
- [ ] Open it. If macOS blocks it, choose **System Settings → Privacy & Security → Open Anyway**. The app is not notarized by
      Apple.
- [ ] If the panel offers **Update Helper…**, press it and enter an administrator password. The app compares the helper files,
      so it also asks when only the build differs. **Not now** leaves the old helper working; newer controls may then not work.

Updating the helper switches off what PerfLimiter holds at that moment. Coming from 2.5.0 or earlier, that is so even with
**Resume limits after a normal restart** on, this one time: the old helper did not save whose limits they were. Switch the
limits on once more afterwards. Later updates bring the CPU and GPU limits back if you chose that.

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

What is different in 2.6.0: the page *Monitor* is called *Now*, and *All readings* in the panel opens it. The first GPU limit, fixed
fan speed or own GPU memory size is asked about once unless it was in use already (ticked for Optimize counts). In the panel, the graphs, readings
and apps now stand above **Limit performance**. Optimize still doesn't start by itself when the app opens; *Resume Optimize after a normal
restart* is a new option, off until you choose it. `plctl set` now also ends the full fan speed and larger GPU memory of Sustained performance.

## Go back to the version before

Remove the helper **with the version that installed it**, before you replace the app. It knows how to undo everything it
wrote down; an older one may not.

- [ ] Do all of *Before you start*, the backup included. It closes the app.
- [ ] Open PerfLimiter again. The next two steps need it.
- [ ] Press **Restore everything** in the panel and wait until it says that everything is restored.
- [ ] **Settings → Helper → Uninstall…**. The helper gives everything back once more. If something could not be restored,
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
- If the older app behaves oddly, quit it and put the backup back: replace `~/Library/Application Support/PerfLimiter` with
  your copy, then `defaults import com.perflimiter.app ~/Desktop/PerfLimiter-backup/preferences.plist`.
- Don't go back before 2.0.0. The older helper keeps no record of what it changed.

## If something is stuck

| What you see | What to do |
|---|---|
| *Restore pending* | Press **Retry**. The helper also tries by itself. **How to undo?** gives the way by hand |
| *Nothing was removed* while uninstalling | Do what the message says and uninstall again. The files stay on purpose, so that nothing is forgotten |
| *Bootstrap failed: 5* with 2.5.0 or earlier | Nothing is limited. Take the quarantine mark off as in [Go back](#go-back-to-the-version-before), then install the helper again |
| The helper doesn't start | **Settings → Helper → Reinstall Helper…**. Its log is `/Library/Logs/PerfLimiter-helper.log` |
| The app is gone and the helper is still there | Install the same version again and use **Uninstall…** there |

Taking a bad release back for everyone is a job for maintainers: [releasing.md](releasing.md#taking-a-release-back).
