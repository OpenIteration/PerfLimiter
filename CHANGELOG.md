# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [2.9.0] — 2026-12-29

Ask your Mac in your own words. The new AI Assistant explains readings and proposes changes, and nothing changes before you press
**Apply Changes**.

**Read this first.** Nobody has yet applied a change through the assistant on a real Mac. Its proposals, changes and **Undo** were tested with
invented readings, a pretend helper and a pretend `batt`; a real small model answered over the real connection. A small model can be wrong, so
read the card before you apply it. The helper does the same as in 2.8.0 but carries the new version number, so the app asks for
**Update Helper…** (one administrator password).
[How to update, and how to go back](https://github.com/OpenIteration/PerfLimiter/blob/main/docs/upgrade.md).

### Added

- **AI Assistant**, in **Settings → Advanced**, off until you switch it on. Ask “Why is my Mac warm?” or “Limit the CPU to 80 %”, and a language
  model that runs on this Mac answers. A change comes as a card with the value now, the value after, what it costs and how to go back. After
  **Apply Changes** the value is read back, and **Undo** takes it back unless you changed it yourself meanwhile.
- It uses the models of [DENBOX AI](https://openiteration.github.io/DENBOX-AI-Website/), a free app you install separately, version 0.19.1 or
  newer. Open DENBOX AI once, then press **Connect** on the assistant's page. PerfLimiter brings no model and downloads none by itself.
- No account and no cloud model. Questions, answers and readings stay on this Mac. Hugging Face is contacted only when you search there or
  download a model.
- While it writes an answer it is a heavy load: 120 W for the whole chip on the M4 Max it was measured on, for a few seconds. Off, or with the
  page closed, no model program runs.

[How it works, what it costs, and what was not tried](https://github.com/OpenIteration/PerfLimiter/blob/main/docs/ai-assistant.md).

## [2.8.0] — 2026-12-29

Change things where you see them: a card beside a running app, a maximum charge for the battery, and a map from every reading to what can be
set there.

**Read this first.** All of this was tested with invented readings, a pretend helper and a pretend `batt`. No real battery limit was set, and
nobody has tried the card, the maximum charge or a change in Expert Mode by hand on a Mac yet. The helper does the same as in 2.7.0 but
carries the new version number, so the app asks for **Update Helper…** (one administrator password).
[How to update, and how to go back](https://github.com/OpenIteration/PerfLimiter/blob/main/docs/upgrade.md).

### Added

- **Quick card.** Point at a running app's sign and name for two seconds, in the panel or in All Apps, and a small card opens beside it with
  its CPU budget. A change goes out at once; **Reset** goes back to what was there, **Save CPU** keeps it. The GPU limit of the whole Mac can be
  moved from it too, if you ask for it, and goes back when the app quits. A tag says whether the budget is **Temporary** or **Saved**.
  **Make a profile…** writes the levels of now down as a profile for that app; it does nothing until you switch profiles on.
- **Maximum charge**, in **Settings → Battery**: every percent from 20 to 100 through the free tool `batt` if you installed it, or 80 to 100 % through a shortcut
  you make with Apple's own action. With `batt`, **Stop charging now** holds the
  battery where it is while the Mac runs from the adapter, until **Charge again**, and **Charge full once**
  goes to 100 % one time. Nothing is asked for before you press a button.
- **Expert Mode**, the last row of the panel: every reading leads to its part of the Mac, what it is connected to, and what can be set there.
  Before the first change a warning comes, and nothing is set before **Apply**.

### Changed

- The signs of running apps are faint until you point at them. With Increase Contrast, or with **Honeycomb and star sliders** off, they are not.
- The star sliders are slimmer. They are as easy to take hold of as before.
- The fan's sign turns as fast as the fan is measured to turn.

## [2.7.0] — 2026-12-28

A livelier look: thick star sliders for the levels, and the readings as a honeycomb. No limit works differently. Test tools can no longer
get into the login items.

**Read this first.** The app drew the new look off screen, and it was tested with invented readings and a pretend helper. Nobody has tried it
by hand in a real window, with VoiceOver or on other Macs yet. The helper does the same as in 2.6.0 but carries the new version number, so the
app asks for **Update Helper…** (one administrator password).
[How to update, and how to go back](https://github.com/OpenIteration/PerfLimiter/blob/main/docs/upgrade.md).

### Added

- **Star sliders.** The levels of the CPU, the GPU, the fans and an app's budget are thick sliders with a gradient, a few stars and a large
  knob. For the CPU and the GPU the name of the level stands above, from **Free** to **Strongest**, and an arrow sets it back to no limit.
  The stars twinkle once after a change and while you hold or point at the slider, and stand still otherwise.
- **Honeycomb.** The readings of the panel are coloured hexagons. Where a reading has a highest value, the cell fills up with it or shows its
  last minute. A click opens the control behind one. They also stand at the top of **Settings → Now**.
- Most pages in Settings start with their sign and one line that says what they are for.
- **Settings → General → Honeycomb and star sliders** switches all of this off. With Increase Contrast on in macOS the earlier look stays,
  and with Reduce Motion nothing moves.

### Fixed

- Only the PerfLimiter app itself can add itself to the login items. A copy started by a test tool could add that tool, which then opened a
  Terminal window at every login.

## [2.6.0] — 2026-12-27

See what is active, stop exactly one thing, look back at what the Mac did, and set limits for the work in front of you. The menu-bar panel
is still the whole app if that is all you want.

**Read this first.** Nothing of 2.6.0 has been tried on a physical Mac yet. On GitHub's virtual Macs, installing, updating, going back and
removing worked with the real helper. They have no fans, no battery and no GPU power control, so none of those limits was tried. A CPU
limit of 40 % slowed busy test programs there, and they ran at full speed again after it was switched off. The other
checks used a pretend helper and pretend hardware. The helper changed, so the app asks for **Update Helper…** (one administrator password).
[How to update, and how to go back](https://github.com/OpenIteration/PerfLimiter/blob/main/docs/upgrade.md).

### Added

**Stop and restore**
- Anything that could not be given back stands above everything else in the panel, with the reason, **Retry** and the steps by hand. A
  Retry that did not help says so.
- **What goes back, what stays?** under **Limit performance** shows what stopping the goal, the limits or everything gives back, and what
  stays on, before you press anything. `plctl off --preview` prints the list for `plctl off` and changes nothing.
- **How to undo?** (Settings → General) lists every active change, what it was before, how far it has come (asked for, set, checked,
  changed outside PerfLimiter, ended by itself, restore pending or not known) and the way back by hand.
- One control can be switched off or reset by itself under **What PerfLimiter has changed**.

**Goals** (Settings → Goals)
- Local AI, Build, Gaming, Quiet, Video export and Battery deadline. A preview lists every change before a goal starts. Give it an end
  time, or stop it on the page or in the panel. When it ends, only what it changed goes back. Fans, GPU memory and app budgets are never
  touched by a goal.
- Goals can be renamed, changed, duplicated, added and deleted. They stay on this Mac and never start by themselves. The levels they start
  with are suggestions, not measurements.
- **Battery deadline** also shows what the whole Mac may use on average to reach a time with a reserve left, beside its recent use on
  battery. That is an estimate to read. It is never sent to the GPU.

**Profiles** (Settings → Profiles)
- Named CPU and GPU levels, chosen by hand or, if you switch that on, by time, app in front and power source. A slider you move, or
  **Restore everything**, wins. A profile chosen by itself leaves the GPU limit alone unless you allow it. While a goal's limits are on,
  the profile waits and says so.
- Choosing by itself is off again after PerfLimiter restarts, after **Restore everything**, and after another person took the screen while
  a profile or limits were on. Switch it on again on the Profiles page. The profiles themselves stay.

**Replay** (Settings → Replay, or ⇧⌘H)
- Drag through the recorded past on one time axis, from 15 minutes to 30 days: CPU, GPU, power, temperature, memory and its pressure,
  fans, battery, limits and notes. It only reads. Looking back changes no setting.
- Pin two moments side by side, step from note to note, and go back to Live with one click or Escape.
- **What changed?** sets a stretch of time beside the equal stretch before it. It names coincidence, never a cause.
- Everything is there as a table too, which can be copied and marks estimated figures.

**Find anything** (⌘K)
- Finds pages, controls, settings and running apps, and goes there. A result that is held back says why. It never switches a limit on.
- **Undo** for PerfLimiter's own settings, from the Settings list, from ⌘K or with ⌘Z. Limits, fans, GPU memory and app budgets are not
  part of it; they have their own ways back.

**Inside this Mac** (Settings → Hardware)
- The parts of your Mac as a list, a table and a 3D cutaway. Choose a part and its layer lifts, with its live reading beside it. The
  picture is a schematic, not your Mac's exact layout.
- Each part answers five questions, with the reason: is it there, can it be read, may this version change it, was the effect measured
  here, and was giving it back verified here. The last two come from **Check** and count only for the same Mac model, macOS build and
  graphics driver.
- A fan's requested and real speed stand apart, with the time of the reading. Battery voltage is shown. Screens that come, go or change
  are noticed.

**Local AI** (Settings → AI models)
- **Compare runs…** finds, among measured results, the GPU limit that used the least chip power and still kept the speed you ask for. Use
  one published M4 Max example or your own file. It measures nothing, changes nothing and keeps nothing.
  [Guide and file format](https://github.com/OpenIteration/PerfLimiter/blob/main/docs/compare-runs.md).
- **Compare 30, 50 and 80 %…** shows reading a prompt and writing the answer apart at each GPU level.
- **Does my model fit?** can read a chosen model's own numbers, and takes several chats at once and the size of the conversation memory.

**History, comparisons and battery**
- **Did it help?** times a task you do yourself, three times with your setting and three times with one limit changed, then puts your
  setting back. It claims only what three pairs allow. **Compare jobs…** does the same with times or charge that you enter.
- History has a 30-day range, a table, the period before, and JSON beside CSV. It also records the fastest fan, the CPU and GPU levels
  asked for, the GPU power target, the number of apps with a budget and the memory pressure.
- Battery health as a chart, optional notes (low, unplugged, falling or paused on the adapter) and a travel checklist.

**Apps and the panel**
- Click a reading in the panel to open its control. Right-click it to move, unpin or hide it. Up to three graphs can be pinned.
- Each app row shows its last minute of CPU use. A budget of at most one core takes one step, for 15 minutes or an hour. Each budget in
  the panel has its time left and **Release now**.
- The panel says what is busy and offers one budget to try, filled in but not applied.
- An optional warning when the whole Mac is nearly out of memory, and a memory card on the **Now** page.

**Everyday**
- A first run in three steps, each of which can be skipped. **Keep awake** for a while. More readings in the menu bar, also on two lines.
- Text up to 200 %, light or dark, and optional keyboard shortcuts for six actions.
- **How it works** lists and searches every control: what it reaches, what it costs, how it is taken back. General links to the matching
  macOS settings and can play a sound when the adapter is connected.
- Brightness has its own ceiling on the adapter and on battery, with a ten-second preview. Scrolling over a fan slider changes the speed.
- **Uninstall PerfLimiter…** and **Disable PerfLimiter…** (Settings → General) list every step first and remove nothing while a setting
  still has to be given back.
- `plctl report --json` gives the status to programs.

### Changed
- **The panel has a new order.** Status, graphs, small readings and apps come first. **Limit performance**, the sliders and the fans are
  below them.
- **New names:** the Settings page Monitor is now called **Now**. It opens from **All readings** in the panel. **Restore everything**
  gives everything back and keeps the app running. **Move throttled apps to efficiency cores** (Settings → Limits) is now **Background
  priority (efficiency cores)**. It can only be changed while **Pause and resume heavy apps** is on, because it does nothing without it.
- Settings is a list that can be searched. It starts with Now, Apps, Goals, Replay and Hardware. The Limits page has the main switch and
  the CPU and GPU sliders too.
- A new look with soft depth. Cards lean slightly to the pointer. It rests with Reduce Motion, Increase Contrast, in Low Power Mode, and
  on battery with **Read less often on battery**. **Depth that follows the pointer** (Settings → General) switches it off. Small grey
  words, warnings and coloured figures are easier to read.
- The first use of **Limit performance** lists what will change. The GPU limit, a fixed fan speed and an own GPU memory size are asked
  about once, unless you used them already.
- Under the CPU slider a preview says from which level Low Power Mode and background priority are used.
- After a macOS update the GPU limit, fan speeds and GPU memory wait until **Settings → Check** passes again. Giving them back never
  waits. A Mac that never passed a check is not held.
- When another person takes the screen, the Mac-wide limits are given back.
- If one of the GPU limit, energy mode or GPU memory changes fails, the others of that request are taken back too.
- **Optimize** is now one choice of **Disabled**, **Preview** and **On**, and its levels can be edited. As before, it does not start by
  itself when the app opens. **Resume Optimize after a normal restart** is new, and off until you choose it.
- **Extra brightness** starts only when the normal brightness is at its maximum.
- `plctl set` and `plctl fan` end Sustained performance together with its full fan speed and larger GPU memory. In 2.5.0 `plctl set` left
  both and `plctl fan` left the GPU memory. A script that needs them has to ask for them again.
- `plctl`: a value or option it cannot read is refused and changes nothing. A later command without `--minutes` keeps the longer time that
  was left. `plctl performance off` and `plctl overclock off` end Sustained performance, a fixed fan speed and a GPU memory size equal to
  the offered one; CPU and GPU limits stay. In 2.5.0 they gave everything back, which `plctl off` still does. They and `plctl fan auto`
  leave app budgets alone.
- PerfLimiter reads less often when nothing is on screen, and starts no GPU measurement while the Mac is too hot.
- Closed, PerfLimiter does a small part of the work that 2.5.0 did. An open History page, opening Settings pages and the memory held
  after the windows have been used cost more than in 2.5.0. [The figures](https://github.com/OpenIteration/PerfLimiter/blob/main/docs/overhead.md).

### Fixed

**Installing and removing**
- **Install Helper** with a downloaded copy of the app could fail with "Bootstrap failed: 5". The installed files no longer keep macOS's
  quarantine mark.
- Uninstalling removes nothing unless everything was restored, and says what to do instead. Installing waits until the old helper has
  stopped, and no longer changes the permissions of an existing `/usr/local/bin`.
- **Not now** for a helper update counts for that build of the helper only.

**Off means off**
- Off and **Restore everything** work while a check, a calibration or a slow fan change runs. The test load ends at once.
- Pressed while the helper does not answer, they are no longer forgotten. They are sent again when it answers, and your slider positions
  stay.
- The app no longer says that macOS manages everything while the helper has not answered, is too old to list its changes, or cannot read
  its record.
- Switching limits off and quickly on again leaves them on.
- A setting could stay changed when the helper stopped between writing it and reading it back.
- Quitting gives your limits back even while another logged-in person has PerfLimiter open.
- Pressed while the helper is being updated, Off is not lost when the new helper takes the limits up again.
- Changing the Mac's clock no longer ends limits early or keeps them longer than `plctl --minutes` asked for.

**Fans**
- A fan that refuses its speed, or takes only part of it, goes back to macOS. If another tool changes one fan, PerfLimiter
  lets go of all of them. On an M5 that fan keeps the other tool's speed.
- A fixed speed that sleep or heat ended does not come back until you choose it again. A fan choice made during Sustained performance
  stays.

**CPU limit and priority**
- A command running in a terminal window is no longer paused.
- An app on **Never pause** could still be paused through its helpers or the programs it starts.
- Programs started by an app with background priority kept that priority after Off. Off no longer lifts a background priority that
  something else gave.

**GPU limit, profiles and Optimize**
- **Calibrate** could store a maximum measured in Low Power Mode.
- Whatever you change while **Calibrate** runs ends it, and your choice stays. Its end used to bring the settings from before back.
- **Link CPU and GPU** could set a GPU limit before you had allowed it.
- Profiles, comparisons and Optimize keep what you changed by hand and put back only their own changes.
- **Resume limits after a normal restart** did not work while the app was running. Limits that come back belong to the person who switched
  them on.

**Words and figures**
- Sustained performance is shown as active only when a reading shows the energy mode.
- The panel no longer says "Limited" or "capped" when nothing is, and does not go on describing the Mac after the helper stopped
  answering.
- A missing CPU power reading is left out instead of counting as 0 W. A sensor that does not answer leaves a gap.
- In History a mean counts time, not the number of readings, so an hour with a window open no longer outweighs a day in the background.
- **Does my model fit?** measured only one part of a split model, and did not look at the GPU memory limit in force.
- A shorter **Keep history for** deletes at once. A damaged line no longer hides the rest of the history.
- The display ceiling was not applied when the limits were already on at launch. The charge reminder went on showing after unplugging.
- VoiceOver has names for the sliders and for each small reading. States no longer rely on colour alone. Small readings are not cut off on
  Macs with a lot of memory.

### Not tested
- **On a physical Mac: nothing of 2.6.0.** Limits, goals, profiles, stopping and restoring were tested with a pretend helper, the helper's
  rules with pretend devices. Earlier results in the documents come from earlier versions.
- What was tried with the real helper, on 26 December 2026 on GitHub's virtual Macs (macOS 15.8 and 26.7): a fresh install,
  the update from 2.4.2 and 2.5.0, going back, and removing. All of it worked, the app stayed open for 20 seconds, and saved levels were
  kept. Those Macs have no fans, no battery and no GPU power control, so no fan, battery or GPU limit was tried.
- A CPU limit of 40 % for the whole Mac (`plctl set --cpu 40`) slowed our own busy test programs there from 93 to 97 % of the CPU to 7 to
  17 %, and `plctl off` gave them their speed back. They got less than 40 % because the work of macOS itself counts too and is never paused.
- A restart, sleep, a second screen, two people logged in, and a chip hot enough to end a fixed fan speed.
- **Install Helper** worked from a copy marked as downloaded on two virtual Macs (macOS 15 and 26). The install script changed after that,
  and 2.5.0 did not fail there, so the repair of "Bootstrap failed: 5" is not proven on a Mac that had it.
- The new windows with a real pointer and with VoiceOver speaking. They were checked off screen.
- Any physical Mac other than a MacBook Pro M4 Max, in any version.

The app is signed ad hoc and not notarized by Apple.

### Website and documents
- Website: a new chapter, **Keep the speed you need**, makes the same choice as Compare runs with one measured Mac. A line can be dragged
  to compare it with limits off. The first screen names version, macOS requirement and signing status, on phones too. Cards and buttons
  answer the pointer and the keyboard.
- [Everything the app does, and how each part was checked](https://github.com/OpenIteration/PerfLimiter/blob/main/docs/features.md).
- For developers: the build and the release now also run the tests of the whole app over a pretend helper. `plbench compile` and
  `plbench render` are new loads, and no figure from them is published. `scripts/compare-runs-export.py` makes a file for Compare runs.
  `shared/` holds example records that no app writes yet.

## [2.5.0] — 2026-12-22

### Changed
- **Overclock** is now called **Sustained performance**, because that is what it does: it helps a Mac hold its speed in long, heavy work. Apple keeps
  control of clocks and voltage, and short tasks don't get faster. Settings, `plctl overclock` and old links keep working. `plctl performance` is new.
- Before it starts, it says whether Low Power Mode is switched off and whether your limits end.
- Full fan speed and more GPU memory are extras that are off until you choose them. A choice you made earlier stays.
- **Battery** explains Apple's own charge limit (80 to 100 %, macOS Tahoe 26.4 or later) and where to find it. PerfLimiter doesn't set it.
- **Extra brightness** names the screen and the room macOS reports for it. It ends when PerfLimiter dims the display, and doesn't start while it does.

### Fixed
- `plctl status` said Low Power Mode was on when it was only set for the other power source.

### Not tested
- Sustained performance and Extra brightness were not switched on for real with this version. Their texts and rules were tested.
- A real sleep, external or mirrored screens, other Macs and older macOS versions. Checked on a MacBook Pro M4 Max with macOS 27.3.

## [2.4.2] — 2026-12-22

### Changed
- Settings no longer switch off as a whole without the helper. Login, menu bar, support button and display settings always work. Only controls that
  need the helper are off, and the page says why: not installed, not answering, or not understood by this app.
- A helper update can wait: **Not now** hides the notice until the next helper version.
- A fixed fan speed ends with sleep. The fans stay with macOS until you choose **Custom** again, as the settings page already said.
  Before, the speed came back after waking. This part is in the helper and needs **Update Helper…**.
- **AI models:** the estimate is now a range with its parts, and says *Likely fits*, *Tight* or *Likely too big*. If you know the model’s own numbers
  you can enter them. A smaller model or a shorter conversation is suggested before more memory for the GPU.

### Fixed
- Cancelling the helper update no longer hides that there is one.
- With two screens, the menu panel takes its largest height from the screen it is on, also after a monitor was plugged in or out.

### Not tested
- A second display and a real sleep. Both were checked with simulated screens and simulated fans only.
- Other Macs and macOS versions. Checked on a MacBook Pro M4 Max with macOS 27.3.

### Website
- The Mac home page and guide now link to PerfLimiter for Windows, which has its own repository and website. Windows visitors see that download first. macOS downloads and the 3D tour stay unchanged.

## [2.4.1] — 2026-12-22

### Fixed
- The menu panel left an empty, see-through strip under the menu bar after its content got shorter, for example when the
  "Helper update available" card went away. The window now always has the height of its content, and its top edge stays in place.
- The panel starts and stops scrolling at once when its content gets too tall for the screen, not up to a second later.

The helper's behavior is unchanged. The app still offers **Update Helper…** (administrator password), because it compares the files; limits and
app budgets keep working with the 2.4.0 helper until you do.

### Not tested
- A second display, a smaller screen and other macOS versions. Checked on a MacBook Pro M4 Max with macOS 27.3.

## [2.4.0] — 2026-12-22

Manage one app and leave the rest alone. What macOS allows and what was measured: [docs/per-app-resources.md](docs/per-app-resources.md).

### Added
- **Apps** in the menu and in a window of its own: running apps with their helpers added up, CPU, memory and, where the driver
  reports it, GPU time. Search, sort, pin and filter. Works without the helper.
- **CPU time for one app:** an approximate upper budget in core equivalents, CPU % or share of the Mac, for as long as you choose.
  It works with **Limit performance** off, and several apps can have different budgets. Protected apps are shown but can't be limited.
- **Memory alert for one app:** a warning when an app stays above your number. It never limits, frees or ends anything.
- **Save for later** and, for signed apps, **Use at launch**.

### Changed
- The menu says what is still active when **Limit performance** is off, for example "Mac limits off · 2 app budgets".
- The Mac-wide CPU limit and app budgets share one scheduler. An app with its own budget is left out of the Mac-wide one unless the total is too small.
- At low CPU levels every busy app keeps background priority. Before, an app could switch back and forth between efficiency and all cores.
- The watchdog also acts when the helper hangs, not only when it ends.
- PerfLimiter never resumes a program that somebody else had paused.
- **After updating, choose "Update Helper…" once** (administrator password) to use CPU budgets. With an older helper, the list and memory alerts still work.

### Measured (MacBook Pro, M4 Max, 48 GB, macOS 27.3, on small test apps made for this)
- Budgets of 0.5, 1.0 and 1.5 cores at the same time held 0.50, 1.00 and 1.50 on average. An app without a budget kept its speed.
- After the app or its CPU limiter was killed, every paused test app ran again. A hung limiter was noticed within 1.6 seconds.

### Not tested
- A budget on a real app such as a browser, sleep and wake with a budget on, two logged-in users, a memory alert delivered as a macOS
  notification, and any other Mac. Tight budgets can cause stutter, long loads or audio dropouts.

## [2.3.0] — 2026-12-21

For people who run AI models, and for everybody whose Mac is not the one this app was developed on.

### Added
- **GPU memory** is its own control: Auto (macOS decides) or Custom (a size in GB), in the panel and in Settings, with or
  without the limits and Overclock. It can also be set below macOS's own value. Auto, Quit and a crash give it back.
- **Settings → AI models:** estimates whether a model fits, from its size or from the model file, sets the needed GPU
  memory with one click, and shows which AI apps were started before the change and must be reopened.
- **Settings → Check:** switches every control on for a moment, measures whether something really happened, gives
  everything back and says what works on this Mac. About one minute. The result can be copied or shared, without personal data.
- `plctl gpu-memory <GB>|auto|info`.
- [docs/ai-models.md](docs/ai-models.md).

### Changed for other M-series chips (tested with simulated Macs only)
- Ultra: the power of both halves of the chip is added up. M5, M5 Pro and M5 Max: the new core kinds and clock tables.
- M5 fan controller: other key names and no unlock step.
- Macs that call the Low Power setting `lowpowermode`, and Macs that report the chip temperature under other names.

### Fixed
- `plctl <command> --help` now only shows the help. Before, `plctl set --help` switched the limits on.

### Measured by the new check (MacBook Pro, M4 Max, 48 GB, macOS 27.3)
- GPU 68 W without a limit, 27 W at 40 %. CPU 100 % busy without a limit, 41 % when limited to 40 %. A new program could use
  44032 MB of GPU memory instead of 38338. Fans, energy modes and Extra brightness followed as well.
- After the app was killed while it held 43 GB, macOS's own value was back in 2 seconds.

### Not tested
- Any other Mac. A model that really fills the higher GPU memory. A restart with "Set my size again" switched on. Sleep and wake.

## [2.2.1] — 2026-12-21

### Added
- Extra brightness: the warning has a checkbox, ticked by default, that sets the normal macOS brightness to maximum first.
  Your earlier brightness comes back when Extra brightness ends, on Quit, and at the next start after a crash. If the
  brightness was changed in between, by you or by macOS, that value stays.

## [2.2.0] — 2026-12-21

Two optional switches that push the Mac harder instead of limiting it. Both warn first, every time.

### Added
- **Overclock** (panel): macOS High Power Mode where the Mac offers it (otherwise Low Power Mode off), all fans at their
  own maximum, and a higher GPU memory limit for big AI models started afterwards. The last two can be unticked in the warning. The warning
  names this Mac's own numbers. It is not a true overclock: Apple's top clocks cannot be raised, and the app says so.
- **Extra brightness** (panel, XDR screens only): ordinary windows can use up to 1.6 times the normal signal, within the
  headroom macOS reports. Ends by itself on heat, sleep, a display change, or at 20 % battery or less.
- `plctl overclock on|off|info`; `info` shows what this Mac offers and Apple's top clocks, and changes nothing.
- [docs/overclock.md](docs/overclock.md): what both switches do and do not do, which Macs offer what, and sources.

### Measured (one MacBook Pro, M4 Max, macOS 27.3; 4 minutes of synthetic full CPU and GPU load per run)
- Overclock against normal, minutes 2 to 4: GPU about 2 % faster, CPU the same within the spread, chip about 11 °C cooler
  (60 instead of 71 °C), whole Mac 3 W more. The gain in speed is small, and the warning in the app says so.
- After the app was killed with Overclock on, energy modes, fans and GPU memory were back in about 1 second.

### Changed
- With every fan at its own maximum, a hot chip no longer hands the fans back, because macOS could not cool more. Critical
  thermal pressure or a missing temperature reading still does. Lower fixed speeds behave as before.
- The panel scrolls when it does not fit on the screen.

### Not tested
- Other Macs than one MacBook Pro (M4 Max, macOS 27.3); sleep and wake; a real chip hot enough to end Overclock. The fan heat rules
  and the end of Extra brightness on heat were tested with simulated values; the rule that ends Overclock at critical heat
  has not been triggered in any test. Extra brightness was checked through the values macOS reports, not with a light meter.

## [2.1.1] — 2026-12-21

Much less memory and a lighter background: same readings, once a second, same graphs.

### Performance (measured on one Mac: MacBook Pro, M4 Max, macOS 27.3)
- Memory while a graph is on screen: menu-bar panel 309 → 45 MB, Settings → Monitor 311 → 40 MB, Settings →
  History 312 → 43 MB. The graphs were drawn with a SwiftUI Canvas, which held about 260 MB of graphics
  memory; they are now plain shapes and look the same.
- CPU while open, in % of one core: panel 1.7 → 1.0, Monitor 2.4 → 1.5, History 2.8 → 2.7. The panel was measured in
  an ordinary window, because macOS 27 does not open the menu-bar panel for a simulated click.
- Apple's `powermetrics`, which the helper runs for CPU power while the app is open, was started again every 30 s,
  and each start costs as much CPU time as about 20 readings (0.55 s). One run now lasts up to 10 minutes and still
  stops about 15 s after the app is closed.
- Each reading subscribes only to the 4 energy counters it uses instead of all 328: about 10 ms of CPU time
  instead of 12, or 13.5 instead of 21 on the efficiency cores, with the same values.
- Everything together with the windows closed and limits off (app, helper and `powermetrics`; one minute each, installed
  versions): 5.75 % of one core in 2.1.0, 4.69 % in 2.1.1 (app 0.2, helper 2.1 → 1.6, `powermetrics` 3.4 → 2.9).
  Most of what is left is `powermetrics` itself, the only source of measured CPU power on macOS 27.

### Fixed
- Panel: while plugged in, the bottom row was too narrow for its text ("plugged in" broke over two lines and the
  memory figure was cut off). Memory power (DRAM) now stands next to the memory figure.

### Not tested in 2.1.1
- The same list as for 2.1.0 below: sleep and wake, a real restart, the fan hand-back on a hot chip, other Macs.
  The limits and the fan control themselves were not changed in this version.

## [2.1.0] — 2026-12-21

The fans become their own control, next to the CPU and GPU limits, and the app costs far less while idle.

### Added (fan control; tested on the real fans of one Mac: MacBook Pro, M4 Max, 2 fans, macOS 27.3)
- A fan control next to the CPU and GPU limits in the menu-bar panel and in Settings → Limits: Auto (macOS runs
  the fans) or Custom (a fixed speed), the live speed of each fan, and a slider that sets the speed as it moves.
- **Custom works by itself.** It no longer needs "Limit performance", and it stays when the limits are switched
  off. Auto gives the fans back. While only the fans are held the menu bar shows a fan and the panel says so.
- Settings → Limits → Fans → More settings: "Set each fan separately" gives each fan its own speed. Both fans are
  still held together; one fan is never left with macOS next to a held one.
- The fans are called "Left fan" and "Right fan" on a notebook with two fans, not "CPU fan" and "GPU fan": on Apple
  Silicon both cool the same chip. The Mac this was built on does not report which fan is which, so the order
  follows the usual MacBook Pro one (not confirmed on that Mac) and a "Swap left and right" switch is there in
  case it is the other way round.
- `plctl fan 3000`, `plctl fan 2400,3600` and `plctl fan auto` set the fans without touching the limits.
- Measured on that Mac: taking the fans takes 9 to 10 s (macOS needs that long to let go), a new speed is
  reached in 2 to 3 s, the hand-back takes about 3 s. Requests outside the range are held at the range's ends
  (1350 and 5777 RPM there).

### Changed
- Whenever the fans go back to macOS (Auto, Quit, a crash, expired authorization, a hot chip, sleep without the
  app checking in, a helper restart) the fixed speed is forgotten: the fans stay on Auto until you choose Custom
  again. In 2.0.0 a fixed speed could start again by itself after a restart with "resume after restart" on.
- Switching "Limit performance" off no longer hands back fans you set to Custom. "Quit & restore" and `plctl off`
  still give back everything at once.
- The fan control is no longer labelled experimental. It still uses undocumented controller keys and has been
  tested on one Mac model; on any Mac every speed is read back, and the fans are given back if it did not take.
- Panel: the chip and whole-Mac power readings use a chip and a laptop icon and are labelled "Chip use" and
  "Mac use". The bolt and plug icons looked like charging while on battery.

### Fixed (fan safety; the rules below are tested with a simulated fan controller, the hand-backs on Off, Quit, crash and expiry also on the real fans)
- A missing or unreadable chip temperature was treated as a cool chip. A fixed fan speed is now refused
  without a temperature reading, and handed back if the reading disappears while a speed is held.
- The fans are taken from macOS only below 85 °C and with no thermal pressure reported by macOS. They are
  handed back at 95 °C (two checks in a row) or as soon as macOS reports serious thermal pressure. These
  are PerfLimiter's own conservative limits, not a statement about what is safe for a particular Mac.
- All fans or none: if one fan refuses, every fan goes back to macOS (before, the others stayed fixed).
- Sleep hands the fans back at once. After wake a fixed speed returns only when the app has checked in
  again and the temperature rules pass (before, it was set again immediately).
- Off, Quit and sleep no longer wait behind a fan controller that is still being switched (up to 20 s).
- A hand-back that cannot be confirmed is retried every 5 seconds while other limits stay on (before, only after Off).
- On Off the quick controls are given back first and the fans are confirmed last.
- A control that cannot be set again after the system moved it is given back instead of staying listed as applied.
- `plctl fan-lab` refuses to start without a temperature reading or on a warm chip, and stops if the chip gets hot.
- PerfLimiter's own hand-back was logged for one fan as "changed after PerfLimiter set it" (closing the
  controller's unlock returns every fan at once). Found on the real fans; the hand-back itself was correct.

### Performance (measured on one Mac, limits off, a passive copy of the new build next to the installed 2.0.0, before the fan control was added)
- With all windows closed the app now uses about 0.08 % of one CPU core (2.0.0: 3.3 %, 15-minute test), still
  taking one reading a second. The menu-bar item is redrawn only when what it shows changes.
- Settings draws nothing while it is not on screen, and the process list and fan state are read only while shown.
- The Monitor tab uses about 2.4 % while open (it was 24 %): live readings no longer animate every second.
  Other Settings tabs measure 1.9 to 2.8 %.
- Not improved yet: the helper (up to 3 %) and Apple's `powermetrics`, which it runs for CPU power while the app
  is open (about 3.6 %). The open menu-bar panel of the new build has not been measured. Settings uses 280 to
  310 MB of memory on the Monitor and History tabs.
- `scripts/measure-overhead.sh` repeats these measurements; `PERFLIMITER_MEASURE=1` starts a passive copy for them.

### Security
- The helper refuses connections from accounts that are neither the person logged in at the Mac, an
  administrator, nor root. (On hardware only the accepting path has run: the logged-in user is let in. A copy
  of `plctl` signed with another identifier was refused.)
- `SECURITY.md` lists what the helper can do (including fan speed), what a local program could
  do with it, and what a Developer ID build would change.

### Not tested in 2.1.0
- Sleep and wake, a real restart, the 95 °C and thermal-pressure hand-backs on a really hot chip (simulated only),
  which fan is left and which is right, clicking the controls with a mouse (the app's own functions behind the
  controls were run against the real fans instead), a Mac with one fan or more than two, any Mac other than the one above.

## [2.0.0] — 2026-12-20

A new control core: every change PerfLimiter makes is recorded, checked and given back.
A setting you change yourself always wins.

### Added
- **Control core.** One component makes every change. It reads the original value once, writes a
  record before touching anything, reads the change back, and on Off restores only what it still
  owns. A restore that cannot be confirmed is listed as "Restore pending" with Retry. See
  [docs/control-core.md](docs/control-core.md).
- **Fan speed (experimental).** Settings → Hardware → hold one fixed speed for all fans, inside the
  range the Mac reports. Handed back to macOS on Off, Quit, a crash, and when the chip reaches 100 °C.
- **Display brightness ceiling (experimental)** for the built-in display.
- **Optimize.** Off until you press Start, and it uses only the controls you tick. It eases those
  controls as the battery passes 40 %, 20 % and 10 %, and lets go on the power adapter. Moving a
  slider yourself ends it.
- **Battery page.** Charge, maximum capacity, cycle count and the condition macOS reports, with
  Apple's published cycle figure for exactly your model where one exists.
- **Charge reminder.** A notification when the charge reaches your level (default 70 %) on the power
  adapter. It is a reminder, not a charge limit: charging continues.
- **History.** Per-minute minimum, mean and maximum for power, usage, temperature and battery over
  1 minute to 7 days, kept on your Mac only (1, 7 or 30 days). Gaps stay empty. Export as CSV or delete.
- **Hardware page.** Every graphics device, display and power source the Mac reports, including ones
  PerfLimiter does not recognise, each marked as controllable or read-only.
- `plctl`: `battery`, `fans`, `prefs`, `selftest`, `brightness-check`, `set --fan`, `set --automatic`,
  and the diagnostics `fan-probe` and `fan-lab`.
- 64 unit tests for the control core, battery policy, history, charge reminder and fans (`scripts/test.sh`).

### Fixed
- The closed menu-bar panel kept redrawing once a second (measured: 26 % of one CPU core with nothing on
  screen). It now draws only while it is open (about 3 %).

### Changed
- **Off no longer overwrites your own changes.** If you switch Low Power Mode or the energy mode
  yourself while PerfLimiter is on, your choice stays, during use and after Off.
- **Quit always restores.** Limits no longer outlive the app.
- **Limits no longer come back after a restart by default.** Switch on Settings → General →
  **Resume limits after a normal restart** if you want that. They never come back after Off, a crash
  or an unfinished restore.
- The helper stops managing by itself when no app or `plctl` checks in.
- The helper is new (2.0): after updating, click **Update Helper…** and enter your password once.

### Tested, and not tested
- Tested on one Mac: MacBook Pro M4 Max (Mac16,5), macOS 27.3. On that Mac the GPU cap, energy mode,
  brightness ceiling and fan speed were each set, read back and restored on real hardware.
- **Not tested:** sleep and wake, a real restart, a real battery discharge through the Optimize
  levels (checked with a simulated battery level and real controls), the 100 °C fan hand-back on a hot
  chip, the charge reminder's system notification, external displays, and fan control on any other Mac.
  If a Mac's fan controller refuses a fixed speed, PerfLimiter says so and leaves the fans with macOS.
- Known: while the menu-bar panel or the settings window is open, the app uses 10–25 % of one CPU core
  for drawing. With both closed it measured about 3 % (the 0.5 % goal is not met yet).
- Not notarized by Apple, as before.

## [1.1.0] — 2026-12-20

### Added
- **New Buy me a beer flow:** pick $3, $5, $10, $25 or your own amount, then **Send cryptocurrency**
  (coin and network pickers, QR code, live estimate from CoinGecko with its age, Copy address,
  Open in wallet for Bitcoin, Ethereum, Base, BNB Smart Chain and Solana) or **I don't have crypto**
  (a short guide to buying from Coinbase or MoonPay, with their minimums and fees).
- Every wallet is checked by network: the network must be on a fixed list, the address must pass
  that network's checksum (bech32, Base58Check, EIP-55, Stellar strkey, Solana key length), and the
  QR picture must match its SHA-256 and decode to exactly the address. A failing wallet is switched
  off on its own and the others keep working.
- `plwallets`: runs those checks plus self-tests (including a tampered QR) in CI and before every release.
- Settings → General: hide the Buy me a beer button. Settings → About: version, licence and links.
- `scripts/benchmark.sh` and `scripts/llm-benchmark.py`, with results in [docs/benchmarks.md](docs/benchmarks.md):
  GPU 50 % halves GPU power under a synthetic load and keeps 79 % of the throughput; with a local
  35B LLM, GPU 30 % uses 23 % less chip power for 4 % slower generation.
- Website: <https://openiteration.github.io/PerfLimiter/>.
- README: troubleshooting, compatibility table, why the helper needs administrator rights.

### Changed
- USDC on Stellar is paused until that account is activated on the Stellar network.
- The helper's code is unchanged. Release builds are not byte-for-byte reproducible, though, so after
  updating from 1.0.x the app may show **Helper update available**: click it and enter your password once.

## [1.0.1] — 2026-12-20

### Fixed
- The memory reading in the menu-bar window no longer wraps onto two lines on Macs with large RAM.

### Added
- Screenshots in the README, rendered from the real app by `PERFLIMITER_SNAPSHOT_DIR=<dir>`.
- Continuous integration: every push and pull request is built on a GitHub Apple Silicon runner,
  the bundle signature is checked, and the donation QR fingerprints are verified.
- **DMG installer:** open it and drag PerfLimiter into Applications (`scripts/make-dmg.sh`).
- Release automation: pushing a `vX.Y.Z` tag builds the app, attaches the DMG, the zip and their
  SHA-256 files, and takes the release notes from this file.
- Issue forms, a pull request template, a code of conduct, Dependabot for workflow actions,
  and an `.editorconfig`.

## [1.0.0] — 2026-12-20

First public release.

### Added
- **GPU limit (real):** firmware GPU power target from 0 % to 100 % in 10 % steps, with calibration of what 100 % means on your Mac.
- **CPU limit (approximate):** a CPU-time budget that pauses and resumes heavy apps in 100 ms slices, plus macOS Low Power Mode and efficiency-core confinement at lower levels.
- **Link CPU and GPU** to one slider, and a single **Limit performance** switch that restores everything to macOS.
- **Privileged helper:** a LaunchDaemon reached over XPC and installed with one administrator prompt. It reapplies limits after sleep and after restart.
- **Failsafes:** limits are released if the app crashes; a watchdog resumes paused apps if the helper dies; crash-loop safe mode; release on SIGTERM.
- **Monitoring:**
  - CPU, GPU and Neural Engine usage and power, clocks, chip temperature, chip and whole-Mac power.
  - Memory and memory pressure, fans, battery, and the busiest apps.
  - CPU power from `powermetrics` while the app is open.
- **Hardware detection** for M1–M5: core counts, GPU cores and driver, Neural Engine, sensors and fans. A control is shown read-only when the Mac lacks it.
- **`plctl` command-line tool:** `status`, `set`, `off`, `watch`, `pm`, `chip`, `restart`, `shutdown`.
- **`plbench` and `scripts/verify.sh`** to measure each level on your own Mac.
- **Buy me a beer:** crypto QR codes, shown only after a fingerprint check and a check that the QR reads back as exactly the listed address.

[2.1.1]: https://github.com/OpenIteration/PerfLimiter/compare/v2.1.0...v2.1.1
[2.1.0]: https://github.com/OpenIteration/PerfLimiter/compare/v2.0.0...v2.1.0
[2.0.0]: https://github.com/OpenIteration/PerfLimiter/compare/v1.1.0...v2.0.0
[1.1.0]: https://github.com/OpenIteration/PerfLimiter/compare/v1.0.1...v1.1.0
[1.0.1]: https://github.com/OpenIteration/PerfLimiter/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/OpenIteration/PerfLimiter/releases/tag/v1.0.0
