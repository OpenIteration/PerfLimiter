# What PerfLimiter itself costs

Measured on 26 December 2026 with `scripts/measure-app.sh`: release 2.5.0, this version before the fixes named below
(commit `6226e25`) and after them. Each figure is the median of five runs, with the lowest and highest in brackets.

**In short:** closed, the app now does a small part of the work that 2.5.0 did. Shown, it costs more than 2.5.0:

- **An open panel** holds about 40 % more memory (71 against 51 MB), takes about half as long again to appear the first time (164
  against 107 ms) and works about as much as before, or up to a tenth more.
- **An open History page** works about 40 % more and holds about half as much memory again (96 against 63 MB).
- **Opening a page of Settings** takes one and a half to three and a half times as long, and after 100 openings the app holds 174 MB instead of 114.

## The look of 2.7.0

Measured on 28 December 2026 with the same script, on the same Mac (macOS 27.3.1): the app with the honeycomb and star sliders against the same sources without
them. Two runs each, so take these as a rough guide.

| Figure | Without | With |
|---|---:|---:|
| Closed: millions of instructions per minute | 50 (50 to 50) | 53 (50 to 57) |
| Panel shown: millions of instructions per minute | 12,302 (12,236 to 12,369) | 14,657 (13,256 to 16,059) |
| Panel shown: CPU, ms per minute | 2,576 (2,279 to 2,874) | 3,085 (2,995 to 3,175) |
| Panel shown: wake-ups per minute | 210 (207 to 213) | 385 (290 to 480) |
| Panel shown: memory, MB | 71 (71 to 72) | 66 (64 to 68) |
| Panel, later, ms | 110 (109 to 110) | 101 (101 to 102) |
| Memory after 100 openings, MB | 156 (156 to 157) | 163 (162 to 163) |

An open panel does about a fifth more work, which is about 5 % of one core in all. Closed, the look costs almost nothing. Opening a page of Settings
takes about a fifth to a half longer than without the look: Limits 197 instead of 159 ms, Now 172 instead of 124 ms.

## Method

```sh
scripts/measure-app.sh prepare .build-250 v2.5.0       # a private copy of a tag
scripts/measure-app.sh prepare .build-after            # and of the working tree
scripts/measure-app.sh run 5 <raw folder> .build-250 .build-after
scripts/measure-app.sh report <raw folder> build-250 build-after
```

`prepare` takes a new or an empty folder, or one that it filled before: that one it empties first. It refuses any other.

- Both versions are release builds from their own sources, with the same measuring code (`scripts/measure/MeasureApp.swift`)
  added in a private copy. The app that is shipped does not contain it.
- The copy cannot reach the installed helper: its name is replaced and every call ends in a stand-in. It changes no limit, has
  an empty home folder with a made-up week of history, registers nothing at login and shows no menu-bar item.
- The real model and the real views run. The windows stand outside every screen and count as visible while they are "open".
- The versions take turns, and every other round runs in the opposite order. A run takes about seven minutes. An idle stretch
  is 60 seconds after 8 seconds of rest.
- CPU time, instructions, wake-ups and memory (`phys_footprint`, what Activity Monitor calls Memory) come from
  `proc_pid_rusage`; the main thread's time from its own CPU clock.
- Mac16,5 (M4 Max, 48 GB), macOS 27.3, on the power adapter. The Mac was in use: other builds and tests, Spotlight and the
  installed PerfLimiter ran beside it. The load average before a run was mostly 1 to 5, once 13 and once 45. **So compare instructions
  rather than milliseconds.** Their spread is much smaller here; the same work took more than twice the CPU time in some runs.
- After the second round there was a pause of about half an hour, for an attempt that was taken back (see Memory after use). The unfinished third
  round was dropped and rounds three to five were run after it, from the same sources.

## Results

### Size

| Figure | 2.5.0 | Before the fixes | After |
|---|---:|---:|---:|
| App program, KB | 7,769 | 19,941 | 7,339 |
| Helper program, KB | 3,016 | 6,166 | 2,754 |
| App bundle, KB | 18,192 | 36,829 | 17,644 |
| Bundle as a zip, KB | 8,309 | 13,278 | 10,405 |

The programs were twice as large as in 2.5.0. About two thirds of that was symbols: the names of every function. `scripts/build-app.sh` now
removes them before signing and leaves the full programs in `build/symbols`, to read a crash report with; a release
offers them as a file of their own (see [releasing.md](releasing.md)). The zip is still larger
than in 2.5.0, by the new code and pictures.

### Start

| Figure | 2.5.0 | Before the fixes | After |
|---|---:|---:|---:|
| Start to model ready, ms | 334 (305 to 447) | 365 (345 to 475) | 352 (334 to 503) |
| Start to first reading, ms | 1,202 (1,186 to 1,286) | 30,396 (30,376 to 30,516) | 1,219 (1,200 to 1,353) |
| Memory, MB | 34 | 38 | 38 |
| Threads | 5 | 4 | 4 |
| Open files | 3 | 3 | 3 |
| Mach ports | 165 (158 to 165) | 165 (158 to 165) | 160 (158 to 167) |

The first reading came after half a minute: a slower pace for a closed app was set before the first reading had been taken.
Now that pace starts with the first reading.

### Doing nothing, for 60 seconds

| Figure | 2.5.0 | Before the fixes | After |
|---|---:|---:|---:|
| Closed: CPU, ms per minute | 524 (281 to 719) | 15.2 (12.6 to 40) | 15.4 (13.8 to 41) |
| Closed: millions of instructions per minute | 1,212 (1,206 to 1,239) | 52 (51 to 71) | 53 (53 to 59) |
| Closed, history recording every 5 s: CPU, ms per minute | 636 (314 to 700) | 91 (85 to 169) | 115 (66 to 177) |
| Closed, history recording every 5 s: millions of instructions per minute | 1,239 (1,217 to 1,265) | 289 (280 to 313) | 285 (279 to 288) |
| Panel shown: CPU, ms per minute | 2,416 (1,324 to 2,592) | 1,903 (1,588 to 2,923) | 1,581 (1,408 to 2,639) |
| Panel shown: millions of instructions per minute | 10,331 (9,781 to 11,068) | 11,517 (10,406 to 12,585) | 11,382 (10,444 to 11,890) |
| History shown: CPU, ms per minute | 1,598 (1,228 to 1,830) | 2,349 (2,014 to 3,150) | 1,492 (1,248 to 2,398) |
| History shown: millions of instructions per minute | 6,181 (6,072 to 6,225) | 14,082 (13,653 to 14,286) | 8,587 (8,509 to 8,662) |
| Replay shown: CPU, ms per minute | – | 2,490 (1,743 to 3,190) | 1,358 (1,334 to 2,592) |
| Replay shown: millions of instructions per minute | – | 13,548 (13,386 to 13,751) | 10,756 (10,638 to 11,105) |
| Closed: readings per minute | 60 (60 to 61) | 1.9 | 1.9 (1.9 to 2.0) |
| Closed: of those asked from the helper | 60 | 0 | 0 |
| Closed: wake-ups per minute | 63 (60 to 69) | 19.4 (18.4 to 21) | 21 (19.1 to 22) |

2.5.0 took a reading every second with everything closed and asked the helper for it, which kept `powermetrics` running. Now a
closed app reads every 30 seconds, or every 5 while the menu bar shows a reading or something is held, and does not ask the helper. That
saving in the helper comes on top and is not in the table.

### One reading

| Figure | 2.5.0 | Before the fixes | After |
|---|---:|---:|---:|
| Main thread, nothing shown, ms | 9.9 (5.0 to 11.4) | 2.5 (1.0 to 3.7) | 1.0 (0.9 to 3.6) |
| Main thread, panel shown, ms | 21 (21 to 23) | 10.5 (10.0 to 13.8) | 10.6 (6.8 to 13.3) |
| All threads, nothing shown, ms | 10.2 (5.1 to 11.9) | 11.8 (5.9 to 14.5) | 5.7 (5.3 to 14.3) |
| All threads, panel shown, ms | 39 (37 to 42) | 28 (23 to 42) | 26 (16.8 to 41) |

### Drawing

| Figure | 2.5.0 | Before the fixes | After |
|---|---:|---:|---:|
| Panel, first time, ms | 107 (107 to 150) | 183 (175 to 218) | 164 (160 to 186) |
| Panel, later, ms | 85 (71 to 90) | 111 (102 to 113) | 90 (87 to 106) |

| Page | 2.5.0, ms | Before, ms | After, ms | Views in 2.5.0 | Views now |
|---|---:|---:|---:|---:|---:|
| General | 54 (37 to 58) | 184 (182 to 191) | 189 (185 to 192) | 93 | 883 |
| Limits | 50 (46 to 58) | 167 (160 to 177) | 176 (168 to 191) | 156 | 491 |
| Profiles | – | 110 (101 to 111) | 112 (100 to 115) | – | 361 |
| Goals | – | 105 (103 to 107) | 106 (95 to 108) | – | 376 |
| AI models | 47 (40 to 60) | 131 (129 to 131) | 130 (128 to 135) | 140 | 428 |
| Optimize | 56 (46 to 59) | 188 (183 to 200) | 192 (182 to 204) | 90 | 456 |
| Battery | 50 (43 to 60) | 137 (135 to 144) | 138 (134 to 153) | 134 | 488 |
| History | 61 (48 to 65) | 125 (123 to 131) | 126 (122 to 140) | 124 | 434 |
| Replay | – | 148 (146 to 169) | 149 (146 to 167) | – | 519 |
| Hardware | 55 (53 to 62) | 174 (170 to 189) | 180 (172 to 184) | 140 | 456 |
| Now | 61 (46 to 65) | 113 (108 to 133) | 110 (109 to 116) | 111 | 438 |
| Check | 44 (37 to 47) | 84 (81 to 94) | 76 (74 to 87) | 31 | 251 |
| Helper | 44 (40 to 56) | 88 (86 to 98) | 81 (71 to 91) | 59 | 283 |
| How it works | 47 (40 to 58) | 112 (109 to 114) | 108 (92 to 115) | 74 | 358 |
| Support | 47 (36 to 52) | 80 (78 to 90) | 72 (61 to 82) | 50 | 264 |

From choosing a page to the finished picture, the page drawn before. "Views" is the number of AppKit views in the window.

The time follows from what is on the pages. There are two to nine times as many views as in 2.5.0. Leaving out the scaled
fonts or the marks that show a search result made no measurable difference. It is spent once for each click, not while a page is open.

Dragging the cursor in Replay redraws in: 15 minutes 10.2 ms (p95 12.7) · 24 hours 10.9 ms (p95 12.6) · 7 days 12.3 ms (p95 14.6) · 30 days 9.9 ms (p95 13.6). One frame at 60 Hz is 16.7 ms.

### Memory

| Figure | 2.5.0 | Before the fixes | After |
|---|---:|---:|---:|
| Highest so far, after the panel was shown, MB | 66 (65 to 78) | 381 (380 to 381) | 105 (105 to 108) |
| With the panel open for a minute, MB | 51 (49 to 53) | 107 (77 to 109) | 71 (68 to 72) |
| After 20 openings, MB | 113 (107 to 120) | 138 (134 to 165) | 147 (131 to 156) |
| After 60, MB | 113 (108 to 121) | 144 (143 to 170) | 140 (138 to 151) |
| After 100, MB | 114 (108 to 121) | 179 (177 to 202) | 174 (161 to 188) |
| After 100: in use on the heap, MB | 31 | 75 (75 to 76) | 74 (74 to 75) |
| Highest in the whole run, MB | 296 (289 to 300) | 466 (463 to 494) | 324 (319 to 336) |
| After 100: threads | 6 | 6 (6 to 8) | 6 (5 to 6) |
| After 100: open files | 15 | 17 | 16 |
| After 100: Mach ports | 209 | 237 (231 to 244) | 239 (233 to 239) |

One opening is the panel or a page of Settings shown, drawn and closed; the pages take turns.

### Measured again after the last change

After these runs the picture of the card's shadow was changed once more: cleaner corners, and its own size for a card lower than 40
points. 2.5.0 and that version then took turns three times, with a load average of 1.5 to 4.1 before a run. The tables above are from the version before it.
Program 7,355 KB, bundle 17,660 KB, zip 10,405 KB.

| Figure | 2.5.0 | With the last change |
|---|---:|---:|
| Start to first reading, ms | 1,218 (1,197 to 1,219) | 1,207 (1,197 to 1,574) |
| Closed: millions of instructions per minute | 1,238 (1,225 to 1,265) | 56 (53 to 57) |
| Panel shown: millions of instructions per minute | 11,243 (11,016 to 12,240) | 11,613 (11,439 to 11,975) |
| Panel, first time, ms | 112 (109 to 144) | 163 (162 to 215) |
| Panel, later, ms | 91 (90 to 101) | 104 (89 to 107) |
| Highest memory after the panel was shown, MB | 68 (65 to 75) | 105 (105 to 106) |
| With the panel open for a minute, MB | 50 (49 to 51) | 69 (68 to 71) |
| History shown: millions of instructions per minute | 6,209 (6,173 to 6,304) | 8,835 (8,582 to 8,970) |
| Memory after 100 openings, MB | 109 (109 to 115) | 165 (135 to 168) |

## What was found and changed

| Found | Changed |
|---|---|
| The first reading came after 30 seconds | `Cadence.change`: no new pace before the first reading |
| The first card on screen took about 260 MB of graphics memory for some seconds. SwiftUI draws a shadow inside a fill with Metal, as it does a `Canvas` | `PlateShadow`: a small picture, painted once. The result of a trial no longer uses a `Canvas` either |
| The list of pages was worked out again with every reading | `SidebarColumn` compares its page and its search first |
| The open History page asked the disk for its size and copied all kept minutes with every reading | `HistoryStorageSection`, and `HistoryStore.view` looks at them in place |
| Symbols in the shipped programs | Removed in `scripts/build-app.sh` |

`OverheadTests` and `CadenceTests` hold these in place.

## What still costs more than in 2.5.0

- **The open History page.** It has about three times the views. It costs 39 % more instructions and holds 96 MB (90 to 102) against 63
  (63 to 66), only while it is open. Its first opening takes 182 ms against 95.
- **The open panel.** After a minute it holds 71 MB (68 to 72) against 51 (49 to 53), and the highest until then is 105 MB against 66. Its first
  drawing takes 164 ms (160 to 186) against 107 (107 to 150). These ranges do not touch. In instructions it is about a tenth more; there the
  ranges overlap. The cause of the memory was not looked for further.
- **The start**, a little: 9 % more instructions until the first reading, and 38 MB instead of 34, also while closed.
- **The zip**, by a quarter: 10.4 against 8.3 MB.
- **Memory after use.** The largest single part is the picture of the computer on the Hardware page. Its scene is released, but macOS
  keeps the pictures of the last two scenes. Sharing one set between the scenes was tried: the heap got smaller and the memory of the
  app about 35 MB larger, three times out of three, so it was taken back. In one separate run of 500
  openings the memory stayed between 131 and 169 MB and ended at 137 MB; it did not keep growing.
- **Drawing a page**, as above.

## Limits of these figures

- The helper and `powermetrics` were not measured. The stand-in answers at once and takes no reading, so the app takes it itself,
  in both versions.
- Not included: the menu-bar item, the window server, and the graphics processor's time and power. No battery drain was measured.
- Windows outside the screen are drawn when asked, not at the pace of a display. Moving, scrolling and the effects that follow the pointer
  are not covered.
- The history is made up: one week, one reading a minute. Thirty real days are more. "30 days" in Replay had a week to draw.
- "Start" begins with the process and has no Dock or login work in it. The files were already in memory.
- Five runs, and three after the last change, on one Mac. Where the ranges in brackets touch, take the versions as equal.
- `scripts/measure-overhead.sh` measures the installed app with its real helper instead. It was not run here.
