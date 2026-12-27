# Test matrix T01 to T20

Which automated test stands for each case on the release checklist, as of 24 December 2026. "Pretend" means fake adapters, a
made-up process table, a virtual clock or a fake login service: it shows what the code does with those, not what
a Mac does. Run with `scripts/test.sh`. Test files are in `Tests/`.

| Case | What it asks | Automated (pretend) | Still open, needs a person or hardware |
|---|---|---|---|
| T01 | Fresh launch, first-run question skipped: no write, no prompt | `LoginChoiceTests` (skip), `ConsentTests` (nothing allowed on a clean install) | A first start on a Mac that never had PerfLimiter |
| T02 | Open at login: accept, deny, take back | `LoginChoiceTests` | The real System Settings approval |
| T03 | Automatic on adapter, Low Power on battery: each comes back | `RecoveryTests.mixedScopesRestoreSeparately` | |
| T04 | A manual change wins over the original | `RestoreTests` (ManualChoiceWins, workedExample) | Manual Low Power change on hardware |
| T05 | Rapid toggles, double Off, CLI against app | `RecoveryTests` (RandomSequences), `RestoreTests` (OffIsFinal) | No replay that drives `plctl` and the app against each other |
| T06 | Faults and death at each step of a write | `RecoveryTests` (Faults, DeathDuringASecondWrite) | |
| T07 | App quit and killed, helper killed and restarted, expired authorization, uninstall | `LifecycleTests`, `RestartResumeTests`, `UpdateUninstallTests`, `HoldAndRuleTests` (watchdog and recovery), `LiveProcessTests` (own child processes) | Helper killed with `-9`, app and helper both dead, uninstall with a real helper on a physical Mac (removing worked on virtual Macs, 26 December 2026); expired authorization is helper code with no unit test |
| T08 | Not used | – | |
| T09 | Battery bands, dwell, charger chatter | `BatteryTests`, `PolicyRecordTests`, `PauseStateTests` | A real discharge through the bands |
| T10 | Charge reminder | `HistoryTests` (charge reminder) | A real crossing and a real notification |
| T11 | Model match, fanless, desktop, replaced battery | `BatteryTests` (ModelsAndAdvice), `OtherMacsTests` | Any other Mac |
| T12 | Advice cases | `BatteryTests` (adviceHierarchy, goalFixture) | |
| T13 | Memory peaks and swap | `AppResourceTests` (MemoryAlertTests), `SystemMemoryTests` | Behaviour under real memory pressure |
| T14 | Display removed, twin displays, HDR, wallpaper | `RecoveryTests` (absent device), `DisplayMatrixTests`, `BrightnessCeilingTests`; wallpaper not applicable | A second display, an HDR panel losing headroom |
| T15 | Helper refused, capability lost, another controller | `HelperAccessTests`, `RecoveryTests` (unreadable control), `GroupTests` | Another fan or power tool running beside it |
| T16 | Stopped process, reused process number, calls, file operations | `HoldAndRuleTests`, `CallAndSoakTests`, `NeverSlowTests` | A real call and a real copy |
| T17 | Offline, missing sensor | `SingleProbeTests` (hung read), `PowerSourceTests` (missing fields), `FanSafetyTests` | Offline use of the coin-price page |
| T18 | Keyboard, VoiceOver, motion, notch | `AccessibilityTests` (names and words only) | A person with VoiceOver, reduced motion and a notch |
| T19 | Cost when idle, in use and over a long run | `CallAndSoakTests` (history stays bounded); `scripts/measure-overhead.sh --check` sets limits | A measurement: nothing was measured for this table |
| T20 | Upgrade keeps settings, CLI, website, wallets | `UpdateUninstallTests`, `ConsentTests` (in use is not asked again), `LoginChoiceTests` (upgrade) | Upgrading on a physical Mac. On GitHub's virtual Macs the update from 2.4.2 and 2.5.0 to 2.6.0 worked and saved levels were kept (26 December 2026) |

Everything the app does, with the code and the test for each: [features.md](features.md).

Off leaving no unreported change is the subject of `RecoveryTests` and `RestoreTests`. An independent reading on
hardware has to be done by hand.
