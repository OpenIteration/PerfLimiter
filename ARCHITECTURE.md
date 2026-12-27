# Architecture (Swift package, macOS 14+)

| Target | What it is |
|---|---|
| PerfLimiter | Menu bar app and its panels |
| com.perflimiter.helper | Root helper that applies limits (Sources/PerfLimiterHelper) |
| PerfLimiterShared | Hardware access: IOKit, Metal, fans, battery, displays |
| PerfLimiterCore | Rules and logic without hardware; what the tests cover |
| plctl | Command line control |
| plbench | Metal load benchmark |
| DonationKit, plwallets | Donation addresses and their checks |

CPU limiting: AppBudgetPlanner.swift and ProcessLimiter.swift. Website: site/ and web/. Workflows: build.yml, pages.yml, release.yml.

## Settings pages

The Settings window is a searchable list (`SettingsSidebar.swift`). The `settingsTab` values are the ones the old tab bar
used, so saved selections still open; `now` and `settings` are aliases. `plctl` does not use them. Apps stands in the
list too and opens its own window.

| `settingsTab` value | Page | Group in the list | Note |
|---|---|---|---|
| `monitor` | Now | Workspace | Called Monitor up to 2.5.0; alias `now` |
| `goals` | Goals | Workspace | New in 2.6.0 |
| `replay` | Replay | Workspace | New in 2.6.0 |
| `hardware` | Hardware | Workspace | |
| `limits` | Limits | Controls | |
| `profiles` | Profiles | Controls | New in 2.6.0 |
| `ai` | AI models | Controls | |
| `optimize` | Optimize | Controls | |
| `battery` | Battery | Controls | |
| `history` | History | Records | |
| `check` | Check | Records | |
| `general` | General | Settings | Alias `settings` |
| `helper` | Helper | Settings | |
| `about` | How it works | Settings | |
| `support` | Support | Settings | |

Command K searches the same pages and every control on them. `Palette.swift` and `PaletteItems.swift` (core) hold the search and
the list, `Workspace.swift` opens the page and marks the control. A new control needs an entry there; a test reads the names on
the pages and fails without it. `UndoTrail.swift` and `SettingsUndo.swift` undo PerfLimiter's own settings, never a limit.

## Stop and restore

`MacState.swift` (core) says how far each request has come: requested, applied, verified, changed from outside, expired, restore
pending or not known. `StopPreview.swift` works out, from the same facts, what stopping the goal, the limits, everything or
`plctl off` gives back and what stays. It never delays the action itself. An Off that got no answer is kept as `OwedStop` and sent
again when the helper answers, unless something was switched on since.

## Goals

A goal holds rules, wishes, allowed controls and an end (`Goals.swift`). `GoalPlan.swift` turns it into the exact changes or the reason
it cannot start, `GoalRun.swift` keeps what it changed and gives only that back, `GoalDeadline.swift` works out the battery figure, which
is shown and never sent anywhere. `GoalsModel` applies a plan the way a profile is applied. Fans, GPU memory and app budgets
cannot be part of a goal. Tested with a pretend helper only. Saved in `goals.json`; `goal-on.json` exists while one is on, so that a crash can be put right.

## Replay

`ReplayTimeline`, `ReplayMoment` and `ReplayChange` (core) read the recorded history; `ReplayDesk` holds the cursor and the two pins. No
Replay file names a way to the helper, a setting, the disk or the network, and a test checks that.

## Inside this Mac

`DeviceCapability.swift` answers five questions about each part and never counts a simulated check. `MachineLayout.swift` holds the
schematic computer as numbers; `MachineView` draws it with SceneKit, only when something changes and only while it can be seen. It is a picture of no
particular Mac. The Hardware page says so.

## Compare runs

`RunComparison.swift` reads `perflimiter.comparison.v1` and makes the choice ([docs/compare-runs.md](docs/compare-runs.md)). The cases in
`shared/comparison/v1/` are read by the app's tests and by the website's checks. The other records in `shared/` are examples only.

## After a macOS update

GPU power, GPU memory and fan speed use controls Apple does not document. When Settings → Check passes,
the helper records the macOS build (`LimitConfig.check`, `PersistedState.checkedBuild`). On any other
build it does not write those three until a check passes again (`OSGate`); giving them back is never
held up, energy modes are not held, and a Mac that never passed a check is not held either.

## Did it help?

`TaskTrial` (core) keeps the order, times and energy of one task run three times with the person's
own setting and three times with one limit changed, and words the answer through `Comparison` and
`SpeedKeptFilter`. `TrialModel` and `TrialSwitch` (TrialViews.swift) switch between runs and put the
setting back when the trial ends, stops or the app quits (the restored setting reaches the helper
before the goodbye); what was changed by hand in between stays. A limit that cannot work here is not
offered, and a run whose limit the helper does not report as in force ends the trial.
Energy comes from measured whole-Mac power in the last 15 minutes of history; longer runs, or runs
without readings for 80 % of their time, have none. It has not been tried on real hardware.

"Read a results file…" beside it reads PresentMon frame logs, this project's llm-benchmark.py rows and
Ollama responses (`ResultImport`): numbers and names only, nothing kept. Fixture tests only.

## Profiles

A profile is a name, a CPU and a GPU level and optional conditions (app in front, time window, power
source). `ProfileRules` picks one, `ProfileSession` remembers the person's own setting across switches
and holds back after a choice made by hand (core). `ProfilesModel` applies through the ordinary
sliders, waits while Optimize, a goal, a comparison, a measurement or Sustained performance is on, and "Restore
everything" ends it. A profile chosen by itself leaves the experimental GPU limit alone unless that is
allowed separately. Saved in `profiles.json`; automatic choosing is off after the app starts, after "Restore
everything" and after another person took the screen. Tested with
pretend hands only.

Schedules are a profile's time window. App Intents are not offered: the Shortcuts app only finds them
through metadata that Xcode's `appintentsmetadataprocessor` extracts, and this package is built with
SwiftPM on the Command Line Tools, which do not include it.
