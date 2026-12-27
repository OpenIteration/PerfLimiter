# Security policy

PerfLimiter installs a helper that runs as **root**, so security reports matter.

## Reporting a problem

Please do **not** open a public issue. Use GitHub's
[private vulnerability reporting](../../security/advisories/new) for this repository instead.
Include the steps to reproduce and the macOS version. You should get a reply within a week.

## What the helper can do

The helper (`com.perflimiter.helper`, a LaunchDaemon) can only:

- set or remove the GPU power target,
- switch the macOS energy mode (`pmset powermode`: Automatic, Low Power or High Power) for the power adapter and for the
  battery. High Power Mode is used only for Sustained performance (2.2 and later), on Macs that offer it,
- change how much memory the GPU may use (the kernel setting `iogpu.wired_limit_mb`: with Sustained performance since 2.2, as a
  control of its own since 2.3), inside a range worked out from the Mac's memory, and put the earlier value back,
- hold each fan at a fixed speed inside the range the Mac reports, and hand them back to macOS (2.0 and later; since 2.1 also while the CPU and GPU limits are off),
- pause, resume and change the scheduling priority of **non-system processes owned by ordinary users**,
- run `pmset` (to read and set the energy mode) and `powermetrics` (to read power figures), with arguments the helper builds
  itself, and start a second copy of itself as a watchdog,
- stop or restart itself when a client asks, after giving back the limits. With **Resume limits after a normal restart** on,
  a restart brings the CPU and GPU limits back (see the exception below).

**App budgets (2.4.0).** A client can also send a list of at most 16 apps with a CPU budget each. The helper accepts it only from
the person logged in at the screen, looks up every process itself (number, start time, user, bundle identifier), refuses protected
apps, accepts only budgets from 0.1 cores to the size of the Mac, and keeps the list in memory only. The list ends 15 seconds after
the app's last sign of life. This adds no new kind of action: apps are paused and resumed as for the CPU limit. Another program
can't see or replace a list that is in force. The process record (`throttled.json`, mode 600) holds process numbers and start times,
no app names. Names, bundle identifiers and memory alerts stay in the app's own preferences; nothing is sent anywhere.

It runs no commands supplied by the client. Levels, minutes, fan speeds and the GPU memory size are clamped to fixed
ranges, and a fan speed is clamped again to the fan's own minimum and maximum. Every change to a system setting or a fan
is written to a root-only journal (`/Library/Application Support/PerfLimiter/journal.json`, mode 600)
before the hardware is touched, so it can be undone after a crash.

The helper works on a time-limited authorization: the app renews it every few seconds, and `plctl`
asks for a number of minutes. When it runs out, when the app quits or crashes, and on SIGTERM, the
helper stops managing and gives everything back. One exception: with **Resume limits after a normal
restart** on (off by default), a helper stopped by SIGTERM while limits are on releases paused apps,
the GPU power target and the fans, and leaves the energy mode and GPU memory setting in its journal
for the next start to adopt or undo.

### Fan control

A fixed fan speed makes the Mac cool itself less, or more, than macOS would choose, so it has its own rules:

- The speed is written to the system management controller through undocumented keys, and each fan's mode and target are
  read back. All fans are held together or none.
- It starts only when the chip temperature can be read, is below 85 °C, and macOS reports no serious thermal pressure.
- The helper checks every 5 seconds and hands the fans back after two readings of 95 °C or more, on serious thermal
  pressure, or after two checks without a temperature. When every fan is at the top of its range there is no faster
  speed to hand back to, so then only critical thermal pressure or a missing temperature does it.
- The fans also go back before sleep, on **Auto**, **Quit & restore** and `plctl off`, when the authorization runs out and
  when the app quits or crashes. A fixed speed is never started from a stored setting.
- If the helper itself is killed, the fans keep their speed until it starts again (launchd restarts it) and hands them
  back. If it cannot start, restart the Mac (whether a restart alone frees the fans has not been tested).

The temperature rules are tested with a simulated controller, not on a hot chip.

The display brightness ceiling is set by the app as the logged-in user, not by the helper.

## Donations

PerfLimiter never handles money. The Buy me a beer screen shows a wallet address and QR code, and the
supporter pays from their own wallet or exchange. The app never asks for seed phrases, private keys,
passwords or codes, never says a payment succeeded, and sends no data except one price request to
CoinGecko (`api.coingecko.com`, no identifiers) when the crypto page is open. Addresses come only from
`Resources/donate/wallets.json` and are verified as described in the README. If you ever see an
address that differs from that file, please report it privately as above.

## Known limitations

**Ad-hoc signing.** Release builds are ad-hoc signed, because there is no Apple Developer ID. The
helper accepts XPC clients by code-signing identifier (`com.perflimiter.app` or
`com.perflimiter.plctl`), and with ad-hoc signing a local program can sign itself with the same
identifier. Such a program, running as the logged-in user or an administrator, could do
everything in the list above: change the limits, pause that user's apps, hold the fans at any
speed inside their own range (a low speed makes the Mac run hotter until the helper's
temperature rules or macOS step in), or stop the helper. It could not run its own code as root.

Since 2.1.0 the helper also refuses connections from accounts that are neither
the person logged in at the Mac, nor an administrator, nor root.

**The installer runs from the app bundle.** The helper is installed by a script inside
`PerfLimiter.app`, run as root after the administrator password prompt. The app bundle is
writable by administrators, so software already running as an administrator could alter that
script before you type the password. Checking the download's SHA-256 and installing from a
fresh copy limits this.

**No hardened runtime, no notarization.** macOS Gatekeeper cannot vouch for the app, and code can
be injected into the app process by other software running as the same user.

**Updates are manual.** PerfLimiter does not update itself. A `.sha256` file next to a download shows that
the file arrived unchanged, not who built it, and release builds can't be reproduced byte for byte
([docs/reproducibility.md](docs/reproducibility.md)).

**Undocumented interfaces.** The GPU power target, the fan keys of the SMC and the brightness
call are not public Apple interfaces. A macOS update can change or remove them.

### What a Developer ID build would change

With an Apple Developer ID (a paid Apple Developer Program membership, which this project does
not have) a release could:

1. sign the app, `plctl` and the helper with a Developer ID Application certificate and the
   hardened runtime (`codesign --options runtime --timestamp`),
2. make the helper require that Team ID (`anchor apple generic and certificate leaf[subject.OU] = "TEAMID"`)
   instead of a bare identifier, which closes the first limitation,
3. be notarized (`xcrun notarytool submit … --wait`, then `xcrun stapler staple`), so Gatekeeper
   opens it without the "Open Anyway" step,
4. register the helper with `SMAppService` instead of a script, which removes the second limitation.

Steps 1 and 3 are prepared in the build and release scripts as options that are **off by default**, and
have never been run with a real certificate ([docs/releasing.md](docs/releasing.md)). Steps 2 and 4 need
changes to the app and are not done. No release is signed with a Developer ID or notarized.
