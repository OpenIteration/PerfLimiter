# Releasing, optional signing, and taking a release back

For maintainers. The last section is also for anybody who wants to go back to an earlier version.

## Making a release

1. Set `CFBundleShortVersionString` and raise `CFBundleVersion` in `Resources/Info.plist`, set `PL.helperVersion` in
   `Sources/PerfLimiterShared/Protocol.swift` to the same version, and move the "Unreleased" notes in `CHANGELOG.md` under it.
2. Push a `vX.Y.Z` tag.

The [Release workflow](../.github/workflows/release.yml) then stops at the first thing that fails: the tag must match the
app's version, the secrets check and the unit tests must pass, the bundle must verify, the donation wallets must check out,
and `CHANGELOG.md` must have an entry. Only then does it publish the DMG, the zip, their SHA-256 files, the full programs and the notes.
`scripts/release-notes.sh <version>` prints the notes beforehand.
If a run ends as failed or cancelled after about 15 minutes with no steps at all, look at its annotations. "The job was not
acquired by Runner of type hosted" means that GitHub had no Mac free. Nothing was built or tested; run it again.

After it has finished, `python3 web/release.py` checks what the website now offers (see [web/README.md](../web/README.md)).

### Reading a crash report

The programs in the app carry no names of their own functions. The step "Zip and checksums" packs the full ones, from
`build/symbols`, as `PerfLimiter-X.Y.Z-symbols.zip`, and "Publish" adds it to the release. No other build can stand in for it:
the identifier (UUID) in the crash report must be the one that `dwarfdump --uuid` shows. Then, with the load address and the
address from the report:

```bash
atos -arch arm64 -o symbols/PerfLimiter -l 0x<load address> 0x<address>
```

Test builds from `build.yml` keep theirs for as long as the test disk image, in the artifact that ends in `-symbols`. This has been
tried with a build on one Mac, not yet with a release made on GitHub.

`scripts/check-secrets.sh` looks for well-known key and token shapes and for private file names, in the tracked files and in
the built app. It does not read the git history, and passing it is not proof that nothing is secret. If it finds a real key,
removing the file is not enough: revoke the key.

## Developer ID signing and notarization (optional, off)

Releases are ad-hoc signed and not notarized. The scripts can do both, but this needs a paid Apple Developer Program
membership, which the project does not have. **None of it has been run with a real certificate or sent to Apple**, and
whether every control still works under the hardened runtime is not tested.

In GitHub Actions, set these for the repository:

| Kind | Name | What it holds |
|---|---|---|
| Variable | `PL_SIGN_IDENTITY` | The certificate's name, `Developer ID Application: … (TEAMID)` |
| Variable | `PL_NOTARIZE` | `1` to notarize; needs `PL_SIGN_IDENTITY` |
| Secret | `DEVELOPER_ID_P12_BASE64` | The certificate and its private key, exported as `.p12`, then base64 |
| Secret | `DEVELOPER_ID_P12_PASSWORD` | The password of that export |
| Secret | `NOTARY_APPLE_ID`, `NOTARY_TEAM_ID`, `NOTARY_PASSWORD` | Apple account, team, and an app-specific password |

On your own Mac, with the certificate in your keychain and a profile saved by `xcrun notarytool store-credentials`:

```bash
export PL_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" PL_NOTARIZE=1 PL_NOTARY_PROFILE=your-profile
scripts/build-app.sh
scripts/notarize.sh build/PerfLimiter.app
scripts/make-dmg.sh build/PerfLimiter.app X.Y.Z .
scripts/notarize.sh PerfLimiter-X.Y.Z.dmg
```

With `PL_NOTARIZE=1` the disk image and the release notes leave out the "macOS blocks it the first time" text. The README,
the website, [SECURITY.md](../SECURITY.md) and [reproducibility.md](reproducibility.md) say "not notarized" and still have
to be changed by hand. The helper would still accept its clients by identifier only; requiring the Team ID needs a change to the helper.

## Taking a release back

### Stop offering it

The "latest release" links follow GitHub's newest stable release, and so do the download buttons on the website when GitHub answers. Without
JavaScript, or without an answer, visitors get the files written in the pages and in `site/data/release.json`. Those go on offering the bad
version until you do step 2.

1. Mark the bad release as a pre-release: `gh release edit vX.Y.Z --prerelease`. "Latest" then means the stable release
   before it.
2. Run `python3 web/release.py --record`, which writes that earlier release into the pages and the record. Remove page text that names the
   withdrawn version, because `web/check.py` refuses it. Run `web/stage.sh` and `python3 web/check.py`, commit, and merge. Then open the
   website and one download, once with JavaScript switched off.
3. Say at the top of its notes what is wrong and which version to use. PerfLimiter does not update itself, so people who
   already installed it keep it until they act.
4. Fix forward with a new patch version. Don't move a published tag or replace its files: somebody may have checked their
   checksums.

To undo a website change, see "Publish and undo" in [web/README.md](../web/README.md).

### Go back to an earlier version on a Mac

1. In the app, **Settings ▸ Helper ▸ Uninstall Helper…** (called **Uninstall…** up to 2.5.0). It gives every setting back first; if one cannot be restored, nothing is
   removed.
2. Quit PerfLimiter and delete `/Applications/PerfLimiter.app`.
3. Install the earlier version from [Releases](../../../releases), check its `.sha256`, and open it.
4. For 2.5.0 and earlier, run `xattr -dr com.apple.quarantine /Applications/PerfLimiter.app` once the checksum is right. Their
   installer copies macOS's quarantine mark to the helper, and macOS then answers *Bootstrap failed: 5*. If you see that,
   nothing on the Mac is limited; run the command and install again.
5. Choose **Install Helper…**.

[upgrade.md](upgrade.md) has this as a checklist, with a backup first. Going back from 2.6.0 worked on GitHub's virtual Macs on 26 December 2026; it has not been tried on a physical Mac. Your preferences stay, and an earlier version may not read all of them. Don't go
back before 2.0.0: the older helper keeps no journal of what it changed.
