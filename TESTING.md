# Testing

- `./scripts/test.sh`: unit tests (safe). Works with Command Line Tools only. It then runs `WholeAppTests`: the app's own model over a
  pretend helper, with an empty home folder. A plain `swift test` skips those.
- `./scripts/test-measure-overhead.sh`: checks the overhead script against stand-in processes (safe).
- `scripts/measure-app.sh`: what the app itself costs, one version beside another, from private copies that cannot reach the helper
  (read-only, about seven minutes a run). Method and results: `docs/overhead.md`.
- `./scripts/test-bench-rate.sh`: checks how the benchmark reads the output of its load and of `plctl watch` (safe, starts no load).
- `./scripts/test-measure-app.sh`: checks which folders that script may fill and empty (safe, builds and starts nothing).
- `swift build`: debug build. `scripts/build-app.sh`: app bundle (without `--install`).
- `scripts/verify.sh`: LIVE stress test with real limits. Ask the owner first.
- `python3 -B scripts/test-compare-runs.py`: the Compare runs exporter, with a pretend server and a pretend `plctl` (safe).
- `scripts/test-release-notes.sh`: the text for the GitHub release page, from CHANGELOG (safe, publishes nothing).
- `scripts/demo-compare-runs.sh [folder]`: draws the Compare runs page off screen and fails if it would choose something else (safe).
- `scripts/check-secrets.sh`: key shapes and private file names in the tracked files (safe).
- Website: `web/README.md` lists its checks. `web/stage.sh`, `python3 web/check.py` and the `*.test.mjs` files without a browser are quick and safe.
- Releases: version in Resources/Info.plist and `PL.helperVersion`, CHANGELOG, then a vX.Y.Z tag (owner only). See [docs/releasing.md](docs/releasing.md).

All test runs on one Mac share one preferences file. If another run is active, `linkingWhileOptimizeRunsTakesOver`,
`offAndOnAgainAfterOptimizeUsesThePersonsSliders` and a few other WholeApp tests can fail without a fault in the code. Run them again on their own.
A build that says `TestingMacros' not found` only has to be started again; `scripts/test.sh` does that by itself.

What was checked for each feature, and how: [docs/features.md](docs/features.md).

## Failure cases and where they are tested

Mac tests are in `Tests/` and run against pretend hardware. The Windows column names checks in the
Windows repository (`tests/Checks.cs` at commit 4e86b83); those were not run or compiled here.

| Case | Mac tests | Windows checks (by printed name) |
|---|---|---|
| Late callback or old request after Off | `staleCallbackCannotReapplyAfterOff`, `offDuringInFlightChangeLeavesNothingApplied`, `aLatePauseAfterReleaseDoesNothing`, `oldAndForeignRequestsAreIgnored` | none found |
| Forced quit or crash | `crashAtEveryStepRecovers`, `theNewValueIsStillOurs`, `crashAtEveryPoint`, `nobodyCheckingInEndsEverything` | "the restore at ..." (a killed copy, then `--restore`), "limit on again" (the guard killed) |
| Sleep and wake | `sleepLetsEverythingRun`, `sleepWake` (fans), `checksWaitUntilTheWakeHandlerHasRun`. The helper's own sleep handler has no test; a real sleep is untested. | none found |
| Somebody else or something else changes a setting | `manualPowerModeChangeIsNotFought`, `userBrightnessChangeDuringOptimizeIsPreserved`, `somebodyElsesStopIsLeftAlone`, `aChangeByHandWhileARestoreIsPendingIsKept` | none found |
| Partial failure | `oneFailingRestoreDoesNotHoldBackTheOthers`, `journalSaveFailureMeansNoHardwareWrite`, `writeThatDoesNotShowUpIsNotReportedAsApplied`, `aRefusedResumeIsTriedAgain` | "simulated card: a refusal is reported ..." |
| Retry | `failedRestoreIsReportedPendingThenRetried`, `automaticTriesStopAtTheLimit`, `retryByHandTriesAgainAndCanSucceed`, `theNextLaunchTriesAgain` | none found |

"none found" means no check with that subject was found by name, not that the behaviour is wrong.

## New in 2.6.0

| Part | Tests | Never tried |
|---|---|---|
| Ways to stop, what goes back, an Off without an answer | `MacStateTests`, `StopPreviewViewTests`, `WholeAppStopTests` | A real helper that stops answering; `plctl off --preview` against a real helper |
| Goals, battery deadline | `GoalTests`, `GoalsModelTests`, `GoalsViewTests`, `WholeAppTests` | A real battery; a real crash while a goal is on |
| Replay | `ReplayTests`, `ReplayViewTests`, `WholeAppTests` | A mouse and VoiceOver in a real window; frame times in a release build |
| Command K, undo, panel readings | `PaletteTests`, `PaletteWordsTests`, `UndoTrailTests`, `WorkspaceTests`, `WorkspaceAppTests` | VoiceOver speaking |
| Inside this Mac | `DeviceCapabilityTests`, `MachineLayoutTests`, `HardwareExplorerTests` | A real external screen, a desktop Mac, a Mac without fans or without Metal |
| Compare runs | `RunComparisonTests`, `CompareRunsViewTests`, `scripts/test-compare-runs.py` | A real model with the changed benchmark script |

With the real helper, on 26 December 2026 on GitHub's virtual Macs (macOS 15.8 and 26.7): a fresh install, the update from
2.4.2 and 2.5.0 to 2.6.0, going back, and removing worked. The app stayed open for 20 seconds and saved levels were kept. Those Macs have
no fans, no battery and no GPU power control, so no fan, battery or GPU limit was tried. No physical Mac was used.

A CPU limit of 40 % was switched on there too (`plctl set --cpu 40`), with one busy test program of our own for each core. In six runs they
went from 93 to 97 % of the CPU down to 7 to 17 %, and back to 89 to 97 % after `plctl off`; none was left paused. They got less than
40 % because the budget is for the whole Mac: on the machine that was looked at closely, macOS's own work (Spotlight and others) used more
than half of the CPU, and the helper never pauses programs in macOS's folders (`ProcessTable.isSystemPath`, `SystemProgramTests`).
For the same reason a first try with `/usr/bin/yes` showed no effect: use a program outside those folders.

## Battery units against System Information (24 December 2026)

One read-only comparison on a Mac16,5 (M4 Max, macOS 27.3) on mains power, between `system_profiler SPPowerDataType`,
the `AppleSmartBattery` registry entry and `pmset -g batt`. No serial numbers were kept.

| Figure | Registry or power source | System Information | Result |
|---|---|---|---|
| Charge | 80 (of 100) | 80 | same |
| Cycle count | 94 | 94 | same |
| Maximum capacity | 7813 / 8579 mAh, nominal / design = 91 % | 90 % | 1 point apart; the app shows System Information's figure once it has it |
| Adapter | 140 W | 140 W | same |
| Voltage | 12147 (mV) | not listed | unit fits a 3-cell pack |
| Current | 0 mA, not charging | not listed | the sign (charging positive) could not be checked here |

A UPS was not connected. The UPS parsing is tested with made-up power-source descriptions only.

## Displays, calls and long runs

- Two identical displays and HDR headroom loss are tested with pretend devices (`DisplayMatrixTests.swift`);
  no real second display or HDR panel was used.
- Wallpaper: not applicable. PerfLimiter neither reads nor changes the desktop picture.
- Pausing during a call or a file copy, sleep, a lost watchdog and three virtual days of readings are tested with a
  made-up process table and a virtual clock (`CallAndSoakTests.swift`). A real call, a real copy and a real
  multi-day run have not been done.
- Accessibility (keyboard, VoiceOver, reduced motion) and the notch need a person at the screen: open.
