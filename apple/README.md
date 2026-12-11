# Council for Apple platforms

The native SwiftUI app for iPhone, iPad and Mac. Decisions, layout and phases
are in [PLAN.md](PLAN.md).

- `Council/`: the app target (one multiplatform target: iOS, iPadOS, macOS)
- `CouncilCore/`: local Swift package with no UI, where the shared logic lives
- `project.yml`: XcodeGen spec for `Council.xcodeproj`

## project.yml is the source of truth

`Council.xcodeproj` is generated from `project.yml` by
[XcodeGen](https://github.com/yonaskolb/XcodeGen). It's committed so you can
open it in Xcode without installing anything. Don't change project settings in
Xcode's editor, though: the next regeneration overwrites them. Change
`project.yml` and regenerate:

```sh
brew install xcodegen   # once
cd apple && xcodegen
```

Regenerate after editing `project.yml` and after adding, moving or deleting
files under `Council/`. Commit the regenerated project with the change.
`Council/Info.plist` is also generated, from the `info:` block in `project.yml`.

The version is CalVer, as in `pubspec.yaml`: `MARKETING_VERSION` is the
release date and `CURRENT_PROJECT_VERSION` is a build counter that only goes
up. Both are in `project.yml`.

## Build and test

The app bundles three files from the Flutter app's `assets/`: the seed
corpus `theology.db.gz`, and the embedding model's `model/vocab.txt` and
`model/model_quantized.onnx`. The model is gitignored for its size, so fetch
it once before building:

```sh
bash tools/fetch_model.sh
```

Without it the build stops at the "Check embedding model" phase with a
message saying so. That's deliberate: the app would otherwise build, run and
silently search by keywords only.

From the repo root:

```sh
# CouncilCore unit tests (Swift Testing)
(cd apple/CouncilCore && swift test)

# App, iOS Simulator
xcodebuild -project apple/Council.xcodeproj -scheme Council \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath apple/.build/DerivedData build CODE_SIGNING_ALLOWED=NO

# App, Mac
xcodebuild -project apple/Council.xcodeproj -scheme Council \
  -destination 'platform=macOS' \
  -derivedDataPath apple/.build/DerivedData build CODE_SIGNING_ALLOWED=NO

# CouncilCore tests through the app scheme (what CI can run)
xcodebuild -project apple/Council.xcodeproj -scheme Council \
  -destination 'platform=macOS' \
  -derivedDataPath apple/.build/DerivedData test CODE_SIGNING_ALLOWED=NO
```

`-derivedDataPath apple/.build/DerivedData` keeps build output inside the
git-ignored `apple/.build/`. Leave it off to use Xcode's usual DerivedData.

## Signing

Team `Y2Q5JVG8X5`, automatic signing, bundle ID `site.spencersmith.council`,
the same as the Flutter app, so this ships as an update to it. The Mac build
uses the hardened runtime and no App Sandbox, because it ships as a notarised
Developer ID DMG and not through the Mac App Store.

## Mac release

`scripts/release-mac.sh` builds the Mac DMG. It replaced the hand-done macOS
step of the old release process, where the ad hoc signed `flutter build macos`
output was re-signed framework by framework and the DMG went out without
notarisation. The whole release, every platform, is in `../RELEASING.md`. It:

1. archives the `Council` scheme in Release (`apple/.build/DerivedData`);
2. exports it with Developer ID signing (`scripts/export-options-developer-id.plist`:
   manual signing against the Developer ID Application certificate in the
   login keychain, so it needs no Apple ID in Xcode), and checks that the
   app has the hardened runtime, a timestamp and no `get-task-allow`;
3. builds `Council-macos.dmg` as every release has been laid out: a UDZO
   image, volume "Council", `Council.app` and an `Applications` link;
4. signs the DMG (`--identifier Council-macos`);
5. notarises it with `xcrun notarytool submit --wait`;
6. staples the DMG, then checks it with `stapler validate` and
   `spctl -a -vv -t install`;
7. mounts the DMG the way `MacUpdateInstaller` does, finds the one app with
   our bundle id, and checks it with `codesign --verify --deep --strict` and
   the installer's own requirement (`identifier "site.spencersmith.council"
   and anchor apple generic and certificate leaf[subject.OU] = "Y2Q5JVG8X5"`);
8. prints the SHA-256, the size and the `macos` entry for `updates.json`.

The version and build come from `project.yml`. The script refuses a
notarised run when the version isn't an unpadded CalVer date, when
`apple/` has uncommitted changes, or when the live `updates.json` already
offers this version or build, because neither app would update to it.
Output goes to the gitignored `apple/.build/release/<version>+<build>/`.

Notarising needs a keychain profile, made once:

```sh
xcrun notarytool store-credentials council-notary \
  --apple-id <apple-id> --team-id Y2Q5JVG8X5   # prompts for an app-specific password
```

Then, from the repo root:

```sh
apple/scripts/release-mac.sh --skip-notarize   # dry run: everything but Apple's notary service
apple/scripts/release-mac.sh                   # the release (profile `council-notary`)
apple/scripts/release-mac.sh --keychain-profile other   # or COUNCIL_NOTARY_PROFILE=other
```

A dry run's DMG is signed but not notarised: spctl rejects it, and it must
not be published. The script uploads nothing. Creating the GitHub release,
uploading the DMG, and updating `updates.json` and `download.js` on the
site (then `npm run check:council` there) are still done by hand.
