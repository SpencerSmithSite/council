# Releasing Council

One release covers every platform, under one CalVer version. iPhone, iPad and
Mac are the native app in `apple/`. Android, Windows and Linux are the Flutter
app. The steps below are the ones 2026.12.9 was shipped with.

## 1. Set the version

The version is the release date in your local time, unpadded, plus a build
counter that only ever goes up (`2026.12.9+9`). Set it in both places:

- `pubspec.yaml`: `version: 2026.12.9+9`
- `apple/project.yml`: `MARKETING_VERSION: 2026.12.9` and
  `CURRENT_PROJECT_VERSION: 9`, then `cd apple && xcodegen` and commit the
  regenerated `Council.xcodeproj` (CI fails if it differs from `project.yml`).

Add the release's section to `CHANGELOG.md`, merge it all into `main`, and
build everything from that commit.

Before the iPhone and iPad build, run `gh workflow run apple.yml --ref main`.
Pull requests don't build for iPhone by themselves. Check that the run's commit
(`gh run view <run> --json headSha`) is the one you will archive, and that *Test
on macOS*, *Build for iOS Simulator* and *Build for iOS* all passed. If `main`
has moved on since that commit, push a branch at the commit and use it as the
`--ref`.

## 2. Build

| Platform | Built where | How | Asset |
|---|---|---|---|
| Mac | the Mac | `apple/scripts/release-mac.sh` (see `apple/README.md`): archive, Developer ID export, DMG, notarised and stapled with the `council-notary` keychain profile. It prints the SHA-256, the size and the `macos` entry for `updates.json`. | `Council-macos.dmg` |
| iPhone and iPad | the Mac | In Xcode, archive the `Council` scheme for Any iOS Device, then Distribute App to App Store Connect and TestFlight. A build phase in `project.yml` fixes ONNX Runtime's minimum OS so the upload is accepted. | TestFlight build |
| Android | the Mac | `flutter build apk --release`, signed by `android/key.properties` (git-ignored). Check the certificate matches the one recorded in `TODO.md` with `apksigner verify --print-certs`, then rename `build/app/outputs/flutter-apk/app-release.apk`. | `Council-android.apk` |
| Windows and Linux | GitHub Actions | After the release exists (step 3): `gh workflow run release-desktop.yml -f tag=v2026.12.9`. Add `-f platforms=windows` or `linux` to redo one. It attaches the installers itself. | `Council-windows-setup.exe`, `Council-linux-x86_64.AppImage`, `Council-linux-amd64.deb` |

The Flutter project has no iOS or macOS build: don't run `flutter build ios`
or `flutter build macos`.

## 3. Publish

Every release tells readers what's new in three places, written for them
rather than for developers. Write the notes before you publish:

- **GitHub release:** the release's section of `CHANGELOG.md` as the notes
  (`gh release create … --notes-file`), every platform.
- **TestFlight:** the build's **What to Test** in App Store Connect, from
  `release-notes/<version>-apple.txt` (plain text, iPhone and iPad items
  only, at most 4,000 characters).
- **App Store:** the same text as the version's **What's New** when the
  release is submitted to the App Store.

- Create the GitHub release `v2026.12.9` **as a pre-release**, with the DMG
  and the APK, then run the desktop workflow. App releases must stay
  pre-releases: the repository's "latest" release is the library's content
  packs, which both apps download from.
- Update the website (repository `SpencerSmithSite/spencersmith.site`):
  `public/council/updates.json` (the update feed both apps read: version,
  build, URL, size, SHA-256 per platform, and `minimum_os` where a release
  needs a newer OS than the last one) and `public/council/assets/js/download.js`
  (the download page). Run `npm run check:council` before merging. See
  `docs/council-site.md` in that repository.
- Update the Download table in `README.md` with the new links.
- In App Store Connect, add the TestFlight build to the external testing group.

## Release candidates and new packs

A release that raises the id space (`DatabaseService.idSpace` and
`CorpusConstants.idSpace`) needs packs that every shipping app refuses, so
the packs can't become "latest" until the release itself goes out. Test it
first as a release candidate.

When a work will be reloaded under new ids, preserve the full database
matching the published ID ledger before updating it. After rebuilding tags,
chunks and embeddings, run:

```sh
python3 tools/build_packs.py --write --previous-db /path/to/theology.pre-reload.db.presafe
```

The builder compares works by source URL and matches unique unit text within
the work. Review `assets/unit_id_migrations.json` with the regenerated ledger.
Keep previous transitions in that asset so readers can skip releases. Build
both apps with the new `idSpace` and bundle the map with that release. The app
discards incompatible downloaded packs at the space change. Reinstall a
replacement pack and open an annotated passage during upgrade testing. Check
that unmatched entries are grouped by work in **Notes → Unplaced**. These
maps start with the first release built using this procedure. Recovering
annotations stranded by older releases requires their own published corpus
snapshots.

Then test the release candidate:

1. Publish the packs as a **pre-release** (`corpus-v19`): `manifest.json`
   and every `f-*.db.gz`. A pre-release never becomes "latest", so nobody's
   app sees it.
2. Build the candidate pointed at that release's manifest,
   `https://github.com/SpencerSmithSite/council/releases/download/corpus-v19/manifest.json`:
   - Mac: `COUNCIL_PACKS_MANIFEST=<url> apple/scripts/release-mac.sh`
   - iOS Simulator: `xcodebuild … COUNCIL_PACKS_MANIFEST=<url>`
   - Android: `flutter build apk --release --dart-define=COUNCIL_PACKS_MANIFEST=<url>`
   - Windows and Linux: `gh workflow run release-desktop.yml --ref <branch> -f tag=<rc tag> -f packs_manifest=<url>`
3. Attach the candidate's installers to an app pre-release such as
   `v2026.12.12-rc1`. The site's `updates.json` is not touched, so no one is
   offered it.
4. When it passes, rebuild without `COUNCIL_PACKS_MANIFEST` under the next
   build number, publish as above, and at the same moment mark the packs
   release as the latest (`gh release edit corpus-v19 --prerelease=false
   --latest`).
