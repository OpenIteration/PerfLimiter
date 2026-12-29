# What the Mac app can do

Every behaviour a person can see, where it is, which code does it and how it was checked. What a control means and where it
stops is in [capabilities.md](capabilities.md); if the two differ, that page is right. Windows has its own app and list.

## How to read the tables

**Works on.** *All* means Apple Silicon with macOS 14 or later. Anything else is named. The only physical Mac
any of it was run on is a MacBook Pro M4 Max (Mac16,5) with macOS 27.3. Other Macs are supported by design and not tried.

**Kept in** names a file, a preference (`com.perflimiter.app`) or a protocol. "–" means nothing is kept. The files are
listed [below](#where-things-are-kept).

**Checked by** names test files (`Tests/`, without `.swift`) and what they can show:

| Word | Meaning |
|---|---|
| unit | A test of the rule, the words or a drawn view |
| simulated | The app's or helper's own code with a pretend device, helper, process list or clock |
| VM | Run in a virtual machine |
| M4 Max | Run on that one Mac, with an **earlier, released version** (up to 2.5.0). None of the changes in 2.6.0 was run there |
| **no test** | Nothing checks it automatically |
| untested | Never tried in any way we can point to |

`WholeAppTests` runs only through `scripts/test.sh`, which the build and release workflows call. A plain `swift test` skips it.

**State** in version 2.6.0. `2.5.0`: as it was in that release. `changed`: was in 2.5.0 and changed since. `new`: not in 2.5.0.

## Menu bar and panel

| What it does | Where | Code | Works on | Kept in | Checked by | State |
|---|---|---|---|---|---|---|
| Icon, or CPU and GPU use, or the limits while they are on; one or two lines | Menu bar; **General → Menu bar shows** | `MenuBarText.swift`, `AppModel.swift` | All | `menuBarStyle` | `MenuBarTextTests` · unit | changed |
| Battery, temperature, fan speed or power beside it | same | `MenuBarText.swift` | What the Mac reports | `menuBarExtras` | `MenuBarTextTests` · unit | new |
| Says Auto, Limited, Sustained or Unknown, and why | Top of the panel | `PanelWords.swift`, `PopoverView.swift` | All | – | `PanelWordsTests`, `HelperReachTests`, `OverviewTests` · unit | changed |
| Graphs of CPU, GPU, Neural Engine and memory; up to three pinned | Panel | `PopoverView.swift`, `PanelChoice.swift` | All | `panelChoice` | `PanelChoiceTests`, `PanelLookTests` · unit | changed |
| Temperature, chip and Mac power, memory, fans, battery | Panel | `Telemetry.swift` | What the Mac reports | – | `ReadingQualityTests`, `SingleProbeTests` · unit, simulated; M4 Max | 2.5.0 |
| What is busy, with one budget to try | Panel, **Apps** | `WhatIsBusy.swift`, `WhatIsBusyViews.swift` | All | `busyExplained` | `WhatIsBusyTests` · unit | new |
| Switches the limits on and off | Panel, **Limit performance**; ⇧⌘L | `Activation.swift`, `Engine.swift` | All | `state.json` | `WholeAppTests`, `ActivationTests` · simulated; M4 Max | changed |
| CPU and GPU sliders, linked if wished, with a preview of what a level asks for | Panel | `PopoverView.swift`, `CPULevel.swift` | GPU: if the driver takes a target | `state.json` | `CPULevelTests`, `WholeAppTests` · unit, simulated | changed |
| Lists what is applied right now, with **Retry restore** | Panel, **What's being applied** | `PopoverView.swift` | All | – | `RetryTests`, `RecoveryTests` · simulated | changed |
| Click a reading to open its control; right-click to move, unpin or hide it | Panel | `PanelReadings.swift`, `PanelReading.swift` | What the Mac reports | `panelChoice` | `WorkspaceTests` · unit, simulated | new |
| What is not given back yet stands above everything, with Retry and the way by hand | Top of the panel | `StopPreviewViews.swift`, `MacState.swift` | All | `journal.json` | `MacStateTests`, `StopPreviewViewTests`, `WholeAppStopTests` · unit, simulated | new |
| Says before you press what each way to stop gives back and what stays | Panel, **What goes back, what stays?**; **General** | `StopPreview.swift`, `StopPreviewViews.swift` | All | – | `MacStateTests`, `WholeAppStopTests` · unit, simulated | new |
| Gives everything back | Panel, **Restore everything**; ⇧⌘R | `Lifecycle.swift`, `Recovery.swift` | All | `journal.json` | `RestoreTests`, `RecoveryTests`, `WholeAppTests`, `WholeAppStopTests` · simulated; M4 Max | changed |
| Gives everything back and quits | Panel, **Quit & restore** | `AppModel.swift` | All | – | No test of quitting itself. M4 Max | 2.5.0 |
| Readings as a honeycomb, star sliders, and a head on most Settings pages (since 2.7.0) | Panel; **Settings**; **General → Honeycomb and star sliders** | `Honeycomb.swift`, `LivelyLook.swift`, `PageHead.swift`, `Feel.swift` | All | `livelyLook` | `StarSliderTests`, `LevelNameTests`, `HoneyPlanTests` · unit, drawn off screen | new |
| The fan's sign turns as fast as the fan is measured to turn; still at zero, a dash without a reading | Panel; **Limits → Fan speed** | `FanRotor.swift` | Macs with fans | – | `FanRotorTests` · unit, simulated | new |
| Keeps its place and size; draws only while it can be seen | – | `PanelFrame.swift`, `PanelFit.swift`, `WindowVisibility.swift` | All | – | `PanelFrameTests`, `VisibilityTests` · unit | changed |
| First run in three steps | Panel | `Onboarding.swift` | All | `didSetupLoginItem` | `OnboardingTests`, `LoginChoiceTests` · unit, simulated | new |

## Limits

| What it does | Where | Code | Works on | Kept in | Checked by | State |
|---|---|---|---|---|---|---|
| Holds CPU time by pausing and resuming busy apps (approximate) | CPU slider; **Limits** | `ProcessLimiter.swift`, `HoldKeeper.swift` | All | `throttled.json` | `HoldAndRuleTests`, `CallAndSoakTests` · simulated; `LiveProcessTests` on own child processes; M4 Max | changed |
| Never pauses apps you name | **Limits → Never pause** | `NeverSlow.swift` | All | `state.json` | `NeverSlowTests` · unit | changed |
| Background priority for busy apps below a CPU level | **Limits** | `ProcessLimiter.swift` | All | `throttled.json` | `CPULevelTests`, `HoldAndRuleTests` · unit, simulated; M4 Max | changed |
| Low Power Mode below a CPU level | **Limits** | `SystemControls.swift`, `PowerModes.swift` | All | `journal.json`; `pmset` | `GroupTests`, `OtherMacsTests`, `CPULevelTests` · unit, simulated; M4 Max | changed |
| Sets the GPU driver's power target | GPU slider | `SystemControls.swift`, `Adapters.swift` | If the driver takes a target | `journal.json` | `CPULevelTests` for the watts, `RecoveryTests` and `GroupUndoTests` for writing and undoing on a pretend control · unit, simulated. The driver itself: M4 Max | changed |
| Measures this Mac's full GPU power, which is 100 % | **Limits → Calibrate** | `AppModel.swift`, `GPUBurner.swift`, `GPUCalibration.swift` | same | `gpuCalibration` | `GPUCalibrationTests`, `GPUMeasurementTests`, `OwnWorkTests` · unit. The measuring: M4 Max | changed |
| Asks once before the first GPU limit, fixed fan speed or own GPU memory size | At the control | `Consent.swift`, `ConsentViews.swift` | All | `consent.v1` | `ConsentTests`, `WholeAppTests` · unit, simulated | new |
| Holds these three back after a macOS update until **Check** passes | – | `OSGate.swift`, `Engine.swift` | All | `state.json` | `OSGateTests` · unit | new |
| Leaves a setting alone once you change it yourself | – | `Coordinator.swift` | All | `journal.json` | `RestoreTests` (`ManualChoiceWins`) · simulated | 2.5.0 |
| Undoes the whole request when one write fails | – | `Coordinator.swift`, `Engine.swift` | All | `journal.json` | `GroupUndoTests`, `FailureCaseTests` · simulated | new |
| One control switched off or reset by itself | **General → What PerfLimiter has changed** | `ControlRowSwitch.swift` | All | `state.json` | `ControlSwitchTests` · simulated | new |
| A goal for one task: its exact changes first, an end time, and only those go back. The battery deadline is a figure to read | **Goals**; panel | `Goals.swift`, `GoalPlan.swift`, `GoalRun.swift`, `GoalDeadline.swift`, `GoalsModel.swift`, `GoalsViews.swift` | All. Deadline: Mac laptops | `goals.json`, `goal-on.json` while one is on | `GoalTests`, `GoalsModelTests`, `GoalsViewTests`, `WholeAppTests` · unit, simulated. A real battery: untested | new |
| Named levels, chosen by hand or by time, app and power source. Choosing by itself is off again after PerfLimiter restarts, after **Restore everything**, and after another person took the screen while a profile or limits were on | **Profiles**; panel | `Profiles.swift`, `ProfilesViews.swift` | All | `profiles.json` | `ProfileTests`, `ProfilesModelTests` · unit, simulated | new |

## Fans

| What it does | Where | Code | Works on | Kept in | Checked by | State |
|---|---|---|---|---|---|---|
| Auto, or one fixed speed: Lowest, Middle, Full or any between | Panel; **Limits → Fan speed** | `FanViews.swift`, `Fan.swift`, `Fans.swift` | Macs with fans | `journal.json`, `fan.lastSpeeds` | `FanTests`, `FanSafetyTests`, `FanLookTests` · simulated, unit; M4 Max (2 fans) | changed |
| One speed per fan; left and right swapped | **More settings** | `FanViews.swift` | Two fans or more | `fan.sidesSwapped` | `FanSafetyTests` for speeds and names · simulated; M4 Max. The swap: **no test** | 2.5.0 |
| Scrolling over the slider changes the speed | same | `FanScroll.swift` | Macs with fans | – | `FanScrollTests` · unit | new |
| Gives the fans back when the chip is hot, its temperature is missing, or before sleep | – | `Engine.swift`, `Fan.swift` | Macs with fans | `journal.json` | `FanSafetyTests`, `FanLetGoTests`, `SleepGateTests` · simulated. On a truly hot chip or in a real sleep: untested | changed |

## AI models

| What it does | Where | Code | Works on | Kept in | Checked by | State |
|---|---|---|---|---|---|---|
| Ceiling for the memory the GPU may use; can be set again whenever PerfLimiter opens | **AI models → GPU memory**; panel | `GPUMemoryControl.swift`, `GPUMemory.swift` | macOS with `iogpu.wired_limit_mb` | `journal.json`, `gpuMemory.*` | `OtherMacsTests`, `AppRulesForTheAppTests` · unit, simulated; M4 Max (48 GB) | changed |
| Names AI apps that were opened too early to see the new size | same | `GPUMemoryControl.swift` | All | – | `OtherMacsTests` for the names · unit. Whether an app was opened too early: **no test** | 2.5.0 |
| Says whether a model likely fits, from its size or its own file | **Does my model fit?** | `ModelFit.swift`, `ModelFiles.swift`, `GGUFHeader.swift` | All | `ai.*` | `ModelFitTests`, `ModelFilesTests`, `GGUFHeaderTests`, `ModelLookTests` · unit | changed |
| Finds the measured setting with the least chip power for a speed | **Compare runs…** ([guide](compare-runs.md)) | `RunComparison.swift`, `CompareRunsViews.swift` | All | – ; reads `perflimiter.comparison.v1` | `RunComparisonTests`, `CompareRunsViewTests` · unit | new |
| Prompt reading and generation side by side at each level | **Compare 30, 50 and 80 %…** | `LocalAI.swift`, `LocalAIViews.swift`, `ResultImport.swift` | All | `local-ai.json` | `LocalAITests`, `LocalAIViewTests`, `ResultImportTests` · unit | new |

## AI Assistant

Not released yet. [The guide](ai-assistant.md) says what was tried with a real model and what was only simulated.

| What it does | Where | Code | Works on | Kept in | Checked by | State |
|---|---|---|---|---|---|---|
| Chat with a model on this Mac that explains and proposes; a card with Apply Changes, Edit, Cancel and Undo | **AI Assistant → Chat**; panel row; ⌘K | `AssistantDesk.swift`, `AssistantHands.swift`, `AssistantAction.swift`, `AssistantViews.swift` | Macs with a DENBOX AI that has the link | In memory only | `AssistantTests`, `AssistantHandsTests`, `AssistantDeskTests` · unit, simulated; `AssistantTrial` · real model, invented Mac | new |
| Choose, download, import, test and remove models | **AI Assistant → Models** | `AssistantPages.swift`, `AssistantLink.swift` | same | DENBOX AI’s model folder | `AssistantLinkTests`, `AssistantDeskTests` · simulated | new |
| What it may propose and see; what it uses; how long a model stays | **AI Assistant → Permissions, Resource usage, Preferences** | `AssistantPages.swift` | same | Settings; the key in `assistant-link` | `AssistantDeskTests` · simulated | new |

## Apps window

| What it does | Where | Code | Works on | Kept in | Checked by | State |
|---|---|---|---|---|---|---|
| Pointing at a running app's sign and name for two seconds opens a small card with its CPU budget, and the GPU limit of the whole Mac if you ask for it. Reset goes back to what was there; Save CPU keeps the budget. Make a profile… writes the levels of now down for that app and puts nothing on | Panel, **Apps**; **All Apps** | `QuickCard.swift`, `QuickCardView.swift`, `AppsModel.swift` | CPU budgets: with the helper. GPU: Macs with a GPU limit | `apps.saved`, only with **Save CPU** | `QuickCardTests` · simulated. In a real window by hand: untested | new |
| Search, filter, sort and pin running apps; CPU, memory and GPU time of each | Panel → **Apps**; ⇧⌘A | `AppsViews.swift`, `AppList.swift`, `ProcessTable.swift` | All. GPU time if the driver reports it | `apps.pinned` | `AppListTests`, `AppResourceTests` · unit; M4 Max | changed |
| The last minute of CPU use in each row | same | `AppList.swift` | All | – | `AppSparkTests`, `RowGraphTests` · unit | new |
| CPU time budget for one app, for a time or until released | same | `AppBudgetPlanner.swift`, `Engine+Apps.swift` | All. Apps of macOS and terminals are protected | `throttled.json` | `AppResourceTests`, `HoldAndRuleTests`, `BudgetEndTests` · simulated; M4 Max on test apps only | changed |
| At most one core, for 15 minutes or an hour; several apps in one step | same | `QuickBudget.swift`, `QuickBudgetViews.swift` | All | – | `QuickBudgetTests` · unit | new |
| Saves a budget and can start it with the app | **Save for later**, **Use at launch** | `AppsModel.swift` | All | `apps.saved` | `AppListTests` covers the draft; starting with the app: **no test** | 2.5.0 |
| Warns when an app uses more memory than you said; snooze | same | `MemoryAlert.swift` | All | `apps.saved`, `apps.warned` | `AppResourceTests` (`MemoryAlertTests`) · unit; M4 Max on a test app. The macOS notification: untested | 2.5.0 |
| Warns when the whole Mac is nearly out of memory | **Now** | `SystemMemory.swift`, `SystemMemoryViews.swift` | All | `systemMemory.*` | `SystemMemoryTests` · unit | new |

## Battery, Optimize and display

| What it does | Where | Code | Works on | Kept in | Checked by | State |
|---|---|---|---|---|---|---|
| Charge, health, cycles, adapter and a connected UPS, each with what it means | **Battery** | `Battery.swift`, `BatteryOptimizeViews.swift`, `ModelReference.swift` | Mac laptops; UPS if macOS reports it | – | `BatteryTests`, `PowerSourceTests` · unit; M4 Max. A real UPS: untested | 2.5.0 |
| Reminder at a charge level you choose; snooze | **Battery**; panel | `ChargeReminder.swift`, `HistoryReminder.swift` | Mac laptops | `chargeReminder*` | `HistoryTests` (`ChargeReminderTests`) · unit. A real crossing: untested | 2.5.0 |
| Explains Apple's own charge limit | **Battery** | `ChargingViews.swift` | Mac laptops | – | `BoostTests` (`ChargingFeatureTexts`) · unit | changed |
| Maximum charge, 20 to 100 % through the free tool `batt`, or 80 to 100 % through shortcuts you make with Apple's action. With `batt`, **Stop charging now** sets the limit to the charge of now, and **Charge again** the one from before; **Charge full once** goes to 100 % one time. One request per press, never by itself | **Battery** | `ChargeLimit.swift`, `ChargeLimitModel.swift` | Mac laptops with `batt`, or with macOS 26.4 or later | `charge.lastAsked`, `charge.stopped` | `ChargeLimitTests` · unit, with a pretend tool. Setting a real battery: untested | new |
| Notes: low, unplugged, falling or paused on the adapter; travel checklist | **Battery** | `PowerAlerts.swift`, `PowerAlertViews.swift` | Mac laptops | `powerAlerts` | `PowerAlertTests` · unit | new |
| Health readings as a chart | **Battery** | `BatteryTrend.swift`, `BatteryTrendViews.swift` | Mac laptops | `battery-days.json` | `BatteryTrendTests` · unit | changed |
| Eases the controls you tick as the battery runs down; Preview first | **Optimize** | `Optimize.swift`, `Policy.swift`, `PolicySettings.swift` | Mac laptops | `optimize.json` | `BatteryTests`, `PolicySettingsTests`, `PolicyRecordTests`, `WholeAppTests` · unit, simulated; M4 Max with a pretend charge level | changed |
| Pause, resume, undo one decision, desk profile, resume after a restart | **Optimize** | `OptimizeEditors.swift`, `Lifecycle.swift` | Mac laptops | `optimize.json` | `PauseStateTests`, `OptimizeDecisionTests`, `SliderMemoryTests` · unit | changed |
| Dims the built-in display to a ceiling, per power source, with a 10 s preview | **General** | `BrightnessCeiling.swift`, `Displays.swift` | Built-in display (experimental) | `brightnessCeiling*`, own `journal.json` | `BrightnessCeilingTests`, `DisplayMatrixTests` · unit; M4 Max | changed |
| Extra brightness on an XDR screen | Panel | `ExtraBrightness.swift`, `BoostRule.swift` | XDR screens | `extraBrightness.originalPercent` | `BoostTests`, `DisplayMatrixTests` · unit; M4 Max before 2.5.0, no light meter | changed |
| Sustained performance: High Power Mode, and if wished full fans and more GPU memory | Panel | `OverclockViews.swift`, `Engine.swift` | High Power Mode where macOS offers it, otherwise Low Power Mode off | `journal.json`, `overclock.*` | `BoostTests`, `WholeAppTests` · unit, simulated; M4 Max before 2.5.0 | changed |
| Keeps the Mac awake for 30 min, 1 h or 4 h | **General** | `KeepAwake.swift`, `KeepAwakeViews.swift` | All | – | `KeepAwakeTests` · unit | new |

## Now, History, Replay and Hardware

The page **Now** was called Monitor up to 2.5.0. **All readings** in the panel opens it.

| What it does | Where | Code | Works on | Kept in | Checked by | State |
|---|---|---|---|---|---|---|
| Live charts, load per core and per kind of core, power, temperature, fans, thermal state | **Now** | `SettingsView.swift`, `ClusterLoad.swift`, `Telemetry.swift` | What the Mac reports | – | `FanScrollTests` (`LoadPerKindOfCore`), `ReadingQualityTests` · unit; M4 Max | changed |
| What the memory is used for, and paging | **Now** | `MemoryCard.swift`, `MemoryRates.swift` | All | – | `MemoryCardTests`, `MemoryRatesTests` · unit | new |
| Thirteen readings as a chart, from 1 minute to 30 days | **History** | `History.swift`, `HistoryViews.swift` | What the Mac reports | `history.jsonl` for 1, 7 or 30 days | `HistoryTests`, `HistoryRangeTests`, `GPUHistoryTests`, `HistoryViewTests` · unit | changed |
| Compare with a frozen chart; list of changes; table | **History** | `HistoryCompare.swift`, `HistoryExtras.swift` | All | `history.jsonl` | `HistoryViewTests`, `HistoryRangeTests` · unit | changed |
| Exports CSV or JSON; deletes the history | **History** | `History.swift` | All | A file you choose: `perflimiter.history` 1 | `HistoryExportTests`, `HistoryTests` · unit | changed |
| **Did it help?** Your own task, three times with and three times without one limit | **History** | `TaskTrial.swift`, `Comparison.swift`, `TrialViews.swift` | All | – | `TaskTrialTests`, `ComparisonTests`, `TrialHandTests`, `TrialLimitsTests` · unit, simulated | new |
| Compare the time or charge of jobs you enter | **Compare jobs…** | `Trials.swift`, `CompareJobsViews.swift` | All | `trials.json` | `TrialTests`, `TrialViewTests` · unit | new |
| The recorded past on one time axis: a cursor, two pins, notes, and the same as a table. It cannot change a setting | **Replay**; ⇧⌘H | `ReplayDesk.swift`, `ReplayLanes.swift`, `ReplayViews.swift`, `ReplayTimeline.swift`, `ReplayMoment.swift` | What the Mac reports | Reads `history.jsonl`; pins are not kept | `ReplayTests`, `ReplayViewTests`, `WholeAppTests` · unit, simulated | new |
| A stretch of time beside the equal one before it | **Replay → What changed?** | `ReplayChange.swift`, `ReplayWords.swift` | same | – | `ReplayTests` · unit | new |
| The parts of this Mac as a list, a table and a 3D schematic, each with five answers | **Hardware → Inside this Mac** | `HardwareExplorer.swift`, `HardwareFacts.swift`, `DeviceCapability.swift`, `MachineLayout.swift`, `MachineScene.swift`, `MachineView.swift` | All. A flat drawing without Metal | `check.record`: the last check here | `DeviceCapabilityTests`, `MachineLayoutTests`, `HardwareExplorerTests` · unit, simulated. A real external screen or a desktop Mac: untested | new |
| Expert Mode: each reading leads to its part, what it is connected to, and what can be set, with a warning, a review and Apply. What nothing can set stands locked with the reason. Off at every start | Panel, last row; **Hardware → Inside this Mac** | `ExpertMap.swift`, `ExpertDesk.swift`, `ExpertViews.swift` | All; only the parts the Mac reports | – | `ExpertModeTests` · unit, simulated. Changes on a real Mac from here: untested | new |
| Every device the Mac reports, and what can be done with it | **Hardware** | `HardwareViews.swift` | All. External GPUs and displays: read-only | – | **no test**. M4 Max, built-in hardware only | changed |

## This Mac, General and the rest

| What it does | Where | Code | Works on | Kept in | Checked by | State |
|---|---|---|---|---|---|---|
| Tries the GPU and CPU limits, energy modes, fans, GPU memory and Extra brightness on this Mac and puts them back; result to copy | **Check** | `DeviceCheck.swift` | All | `state.json`: the macOS build that passed | `CheckPassTests` for the pass rule only. The check itself: M4 Max | changed |
| Shares that result: opens a new GitHub issue in the browser with it filled in; you decide whether to send it | **Check → Share it on GitHub…** | `DeviceCheck.swift` | All | – | **no test** | 2.5.0 |
| Installs, updates and removes the helper | **Helper**; panel | `HelperClient.swift`, `Resources/install-helper.sh`, `Resources/uninstall.sh` | All; asks for an administrator | [Below](#where-things-are-kept) | `InstallScriptTests`, `UpdateUninstallTests`, `HelperAccessTests` · simulated; installing: M4 Max, VM; updating, going back and removing: VM (note 1) | changed |
| Puts off a helper update until the next build of the helper | **Not now** in the panel, on **General** or on **Limits** | `HelperClient.swift`, `AppModel.swift` | All | `helperUpdateLater` | `HelperAccessTests` for when it is offered · unit. That it stays away: **no test** | changed |
| Shows one sample of Apple's `powermetrics` | **Helper → Diagnostics** | `SettingsView.swift`, `main.swift` (helper) | All, with the helper | – | **no test** | 2.5.0 |
| Disable, or uninstall with or without your settings and history | **General** | `RemovalFlow.swift`, `LifecycleViews.swift` | All | – | `RemovalTests` · simulated. Removing the helper itself: VM (note 1). These steps in the app with a real helper: no record of a run | changed |
| Every change that is active, what it was, and how to undo it | **General → How to undo?** | `RecoveryView.swift`, `RestoreHelp.swift` | All | `journal.json` | `RecoveryPlanTests`, `RecoveryViewTests`, `RestoreHelpTests` · unit | new |
| Opens at login, only if you say so | **General**; first run | `LoginItem.swift` | All | macOS login items | `LoginItemTests`, `LoginChoiceTests` · simulated. The real approval: untested | changed |
| Resumes limits after a normal restart | **General** | `RestartResume.swift`, `Engine.swift` | All | `state.json` | `LifecycleTests`, `RestartResumeTests`, `AuthorityTests` · simulated. A real restart: untested | changed |
| Keyboard shortcuts for six actions | **General** | `Shortcuts.swift`, `ShortcutViews.swift` | All | `shortcuts` | `ShortcutTests` · unit | new |
| Text size to 200 %, appearance, depth that follows the pointer | **General** | `TextSize.swift`, `Accessibility.swift`, `Feel.swift` | All | `textSize`, `appearance`, `depthFollowsPointer` | `AccessibilityTests`, `FeelTests`, `LookReviewTests` · unit. A person with VoiceOver: untested | changed |
| Reads less often on battery; charging sound | **General** | `Cadence.swift`, `AppModel.swift` | Mac laptops | `slowOnBattery`, `chargingSound` | `CadenceTests`; when the sound plays: `MenuBarTextTests` · unit. The sound itself: **no test** | new |
| Links to macOS settings, with the everyday power settings shown | **General** | `SystemPages.swift`, `PowerSettings.swift` | All | – | `SystemPageTests`, `PowerSettingsTests` · unit | new |
| What each control reaches, how it works, what it costs and its value now | **How it works** | `ControlCatalog.swift`, `SettingsView.swift` | All | – | `ControlCatalogTests` · unit | changed |
| Links to the website and the source code | **How it works** | `SettingsView.swift` | All | – | **no test** | 2.5.0 |
| Searches settings and controls | Settings list; **How it works** | `SettingsSidebar.swift`, `ControlCatalog.swift` | All | – | `SettingsSidebarTests`, `ControlCatalogTests` · unit | new |
| Finds any page, control, setting or running app and goes there; says what holds it back | ⌘K; **Find anything** | `Palette.swift`, `PaletteItems.swift`, `PaletteViews.swift`, `Workspace.swift` | All | – | `PaletteTests`, `PaletteWordsTests`, `WorkspaceTests`, `WorkspaceAppTests` · unit, simulated | new |
| Undo for PerfLimiter's own settings, not for limits | ⌘Z; Settings list; ⌘K | `UndoTrail.swift`, `SettingsUndo.swift` | All | Until the app quits | `UndoTrailTests`, `WorkspaceAppTests` · unit, simulated | new |
| Buy me a beer: addresses, QR pictures, wallet links; can be hidden | **Support** | `SupportView.swift`, `Donation.swift` | All | `showSupportButton`, `PerfLimiter.priceCache.v1` | `plwallets` checks addresses and pictures in the release build. The page: **no test** | changed |

Note 1: on 25 December 2026 a fresh install of the helper from an app marked as downloaded worked on two GitHub virtual machines
(macOS 15.8.3 and 26.7.3), and `plctl status` answered. They have no GPU power target and no fans, and the script has been
changed since. The released 2.5.0 installed there too, so the failure it had elsewhere ("Bootstrap failed: 5") was not reproduced.
On 26 December 2026, on GitHub's virtual Macs (macOS 15.8 and 26.7) and with the real helper, a fresh install, the update from
2.4.2 and 2.5.0 to 2.6.0, going back, and removing worked. The app stayed open for 20 seconds and saved levels were kept. Those Macs have no
fans, no battery and no GPU power control, so no fan, battery or GPU limit was tried. A CPU limit of 40 % slowed
busy test programs there, and they ran at full speed again after it was switched off.

## Safety nets

Nothing to click; you notice them when something goes wrong.

| What it does | Code | Checked by | State |
|---|---|---|---|
| Writes the original down before touching a setting; restores it after a crash | `Coordinator.swift`, `Recovery.swift` | `RecoveryTests`, `UnreadRestoreTests`, `UrgentGateTests` · simulated; M4 Max for some crashes | changed |
| Gives everything back when the app stops answering or its time is up | `Engine.swift`, `main.swift` (helper) | Expired authorization has no unit test; M4 Max | changed |
| A second copy of the helper resumes paused apps if the first one dies | `main.swift` (helper), `ProcessLimiter.swift` | `HoldAndRuleTests` · simulated; M4 Max | 2.5.0 |
| Four starts in two minutes: everything released, nothing resumed | `Engine.swift` | **no test** of the count itself | 2.5.0 |
| Another person takes the screen: limits go back | `ConsoleOwner.swift`, `ConsoleUser.swift` | `ConsoleOwnerTests`, `AuthorityTests` · simulated. Two real users: untested | new |
| Accepts orders only from the person at the screen, an administrator or root, and only from programs signed with PerfLimiter's name. That name proves little: the releases are signed ad hoc, so another program on the Mac can use it too ([SECURITY.md](../SECURITY.md#known-limitations)) | `main.swift` (helper) | **no test** | 2.5.0 |

## Command line

`plctl` is installed with the helper as `/usr/local/bin/plctl`. It speaks the same protocol as the app (`Protocol.swift`).

| Command | What it does | Checked by | State |
|---|---|---|---|
| `status`, `chip`, `fans`, `battery`, `display` | Reads and prints | `StatusReportTests` for the status words · unit; `status`: M4 Max, VM (note 1) | changed |
| `off --preview` | What `off` would give back and what stays; changes nothing | `MacStateTests` for the list, `CtlArgumentsTests` for the option · unit | new |
| `report --json` | The status for programs: schema `perflimiter.report`, version 1 | `StatusReportTests` · unit | new |
| `watch [seconds] [--helper]` | One line of readings a second | **no test**; used on the M4 Max for the figures in [benchmarks.md](benchmarks.md) | 2.5.0 |
| `set --cpu --gpu …`, `off`, `retry` | Limits on, off, and restoring again | `CtlArgumentsTests`, `RequestReplayTests` · unit, simulated; M4 Max | changed |
| `fan`, `gpu-memory`, `performance` (older name `overclock`) | The three controls of their own | `CtlArgumentsTests` · unit; M4 Max | changed |
| `prefs`, `pm`, `restart`, `shutdown` | Stored choices, one `powermetrics` sample, the helper itself | **no test**, and no record of a run | 2.5.0 |
| `selftest`, `fan-probe` | Checks the restore rules on a pretend control; lists the fan controller's keys. Both change nothing | **no test**; `fan-probe`: M4 Max | 2.5.0 |
| `burn`, `brightness-check`, `fan-lab` | For testing on hardware. **They put load on the Mac, dim the display or move the fans** | **no test**; `fan-lab`: M4 Max | 2.5.0 |

Two more programs are for building and measuring: `plbench` (loads for `scripts/benchmark.sh`; its `compile` and `render` have never been run
for a result) and `plwallets` (checks the donation files).

## Downloads

| What | Made by | Checked by | State |
|---|---|---|---|
| `PerfLimiter-<version>.dmg`: drag to Applications, with a note for when macOS blocks the app | `scripts/make-dmg.sh`, `release.yml` | The release build checks the app's signature before packing and the image after it | 2.5.0 |
| `PerfLimiter-<version>.zip`: the same app | `release.yml` | The signature before packing. The finished file: **no test** | 2.5.0 |
| A `.sha256` file for each. How to update: [upgrade.md](upgrade.md) | `release.yml` | **no test** | 2.5.0 |

## Where things are kept

| Place | What |
|---|---|
| `~/Library/Application Support/PerfLimiter/` | `history.jsonl`, `battery-days.json`, `optimize.json`, `profiles.json`, `goals.json`, `trials.json`, `local-ai.json`, and `journal.json` for the display. While a goal runs, `goal-on.json` says so, so that a crash cannot leave it on. A `goals.json` that could not be read is kept as `goals-damaged.json` |
| Preferences `com.perflimiter.app` | Every choice named above as a word, such as `menuBarStyle` |
| `/Library/Application Support/PerfLimiter/` | The helper's `state.json`, `journal.json`, `throttled.json`. The last two can be read by root only |
| `/Library/PrivilegedHelperTools/com.perflimiter.helper`, `/Library/LaunchDaemons/com.perflimiter.helper.plist`, `/usr/local/bin/plctl` | The helper, its start file and the command line |
| `/Library/Logs/PerfLimiter-helper.log` | The helper's log |

## The largest gaps

- **Nothing new or changed in 2.6.0 has run on a physical Mac**, the changed helper included. On virtual Macs installing, updating, going back
  and removing worked; a CPU limit was switched on, but not against anything it may slow (note 1).
- Never tried on any Mac: sleep with limits on, a restart that resumes limits, giving the fans back on a truly hot chip, a
  second display, an external GPU, two people logged in, and any Mac other than the M4 Max.
- No automatic test: who may give the helper orders, the Hardware page's list, the list of AI apps opened too early, a saved
  budget starting with its app, the swap of left and right fan, the charging sound itself, the count behind the restart
  guard, expired authorization, and `plctl watch`, `prefs`, `pm`, `restart` and `shutdown`.

The cases that need a person or hardware are in [test-matrix.md](test-matrix.md).
