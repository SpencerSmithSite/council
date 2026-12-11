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
