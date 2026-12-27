# Can a PerfLimiter build be reproduced?

**Not the files you download.** A second build of the same source does not give the same DMG or zip. The `.sha256` next to a
download shows that the file arrived unchanged. It does not show that the file was built from the published source.

## What was compared

Three builds with `scripts/build-app.sh` and `scripts/make-dmg.sh`, ad-hoc signed, of the Swift sources at version 2.5.0
(commit `79e4c06`), on one Mac: macOS 27.3, Apple Swift 6.4.2 from the Command Line Tools. Two were built from the same
folder, one after removing the other; the third from a folder with a longer path. This was not done on the GitHub runner that
makes the releases.

| Compared | Same folder, twice | Different folder |
|---|---|---|
| App bundle, every file | Identical | The three programs differ; all other files are identical except the signature's file list |
| Disk image | Differs | Differs |
| Zip of the app | Differs | – |

Why they differ:

- **Folder path.** The programs of 2.5.0 held the full path of the folder they were built in, in their debug symbol entries.
- With the debug symbols removed (`strip -S`, at that time only a test), `plctl` and the app differed only
  in the 16-byte identifier the linker writes (`LC_UUID`). The helper also differed in a few constants that hold the length of a
  source file's path.
- After 2.5.0 `scripts/build-app.sh` removes the symbols from the three programs and keeps the full ones in `build/symbols`;
  a release offers them as `PerfLimiter-<version>-symbols.zip`.
  The comparison above has not been repeated with it.
- **Dates.** A zip records when each file was written: zipping the same bundle twice gave the same zip, zipping an identical
  rebuild did not. Two disk images made from the very same bundle differed.

Since 2.6.0 `scripts/build-app.sh` removes debug and local symbols (`strip -rSTx`) before signing. The comparison has not been
repeated for such builds.

A newer Swift or Xcode on the runner can change the programs too. The release workflow does not pin a version.

## What this means for updates

- PerfLimiter does not update itself. You download a new version and replace the app.
- To check a download: `shasum -a 256 -c PerfLimiter-<version>.dmg.sha256`. The checksum comes from the same place as the
  file, so it protects against a damaged download, not against somebody who can change the release.
- Releases are not signed with a Developer ID and not notarized (see [SECURITY.md](../SECURITY.md)).
- The app offers **Update Helper…** when the helper file in the app differs from the installed one. A rebuild with no change
  to the helper's source can be enough, if it was built elsewhere or with another toolchain.
- If you want to run exactly what you read, build it yourself from the tag.
