
---
## Install

**Easiest:** download **`PerfLimiter-VERSION.dmg`**, open it, and drag PerfLimiter into Applications.

<!-- unnotarized:start -->
PerfLimiter isn't notarized by Apple, so macOS blocks it the first time. Open it once, click **Done**,
then go to **System Settings → Privacy & Security** and click **Open Anyway**. Or run:

```bash
xattr -dr com.apple.quarantine /Applications/PerfLimiter.app
```

<!-- unnotarized:end -->
Then click the gauge icon in the menu bar → **Install Helper…** (one administrator password).

The `.zip` contains the same app. Check a download with `shasum -a 256 -c <file>.sha256`.
You don't need `PerfLimiter-VERSION-symbols.zip`; it is for reading crash reports.

---

PerfLimiter is free and open source. If it helps you, you can
[buy the developer a beer](https://openiteration.github.io/PerfLimiter/#support). It is optional and unlocks nothing.
