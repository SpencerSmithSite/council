#!/usr/bin/env bash
# Build the native Mac release: archive, Developer ID export, DMG, signed,
# notarised and stapled, then print what updates.json needs.
#
# This replaces the hand re-signing of the Flutter build in the release process
# (`flutter build macos` comes out ad hoc signed, so every framework and then
# the app were re-signed one by one, and the DMG was never notarised). Here
# Xcode signs the whole bundle on export, and nothing is signed twice.
#
#   apple/scripts/release-mac.sh [--skip-notarize] [--keychain-profile NAME]
#
# --skip-notarize (or --dry-run) archives, exports, builds and signs the DMG
# and checks all of it, but submits nothing to Apple's notary service. (Signing
# still asks Apple's timestamp server for a timestamp, and the version check
# reads the live updates.json.) Its DMG is signed but not notarised, so spctl
# rejects it and it must not be published. Without the flag the DMG goes to Apple's notary
# service with `notarytool submit --wait`, using a keychain profile made once by
#
#   xcrun notarytool store-credentials council-notary --apple-id <apple-id> \
#     --team-id Y2Q5JVG8X5          # prompts for an app-specific password
#
# The profile is `council-notary` unless --keychain-profile or
# COUNCIL_NOTARY_PROFILE names another.
#
# The version and build are project.yml's MARKETING_VERSION and
# CURRENT_PROJECT_VERSION: CalVer, the release date unpadded, then a build
# counter that only goes up and is never reset. A notarised run refuses a
# version the live updates.json already offers, because neither app would
# install it. Output goes to apple/.build/release/<version>+<build>/, which is
# gitignored.
#
# A release candidate that needs packs not yet on "latest" sets
# COUNCIL_PACKS_MANIFEST to that pre-release's manifest.json URL; it is passed
# to the archive as a build setting (see PackEndpoints.swift). Never set it for
# a public release. Nothing is uploaded, published or installed: the release, the
# site's updates.json and the download page are still done by hand.
set -euo pipefail

APPLE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="$(cd "$APPLE/.." && pwd)"

readonly TEAM_ID="Y2Q5JVG8X5"
readonly BUNDLE_ID="site.spencersmith.council"
# What MacUpdateInstaller asks of the app it copies out of the image
# (SecurityCodeSigning.requirement in CouncilCore/Updates/MacSupport.swift).
# Checked here too, so a release the installer would refuse never ships.
readonly REQUIREMENT="identifier \"$BUNDLE_ID\" and anchor apple generic and certificate leaf[subject.OU] = \"$TEAM_ID\""
# The asset name every release so far has used, which the download page and
# the update URLs expect.
readonly DMG_NAME="Council-macos.dmg"
# Today's DMGs are signed with this identifier; kept so they stay comparable.
readonly DMG_IDENTIFIER="Council-macos"
readonly MANIFEST_URL="https://www.spencersmith.site/council/updates.json"
readonly RELEASE_BASE="https://github.com/SpencerSmithSite/council/releases/download"

notarize=1
profile="${COUNCIL_NOTARY_PROFILE:-council-notary}"

usage() { sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-notarize|--dry-run) notarize=0 ;;
    --keychain-profile) profile="${2:?--keychain-profile needs a name}"; shift ;;
    --keychain-profile=*) profile="${1#*=}" ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

step() { printf '\n==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# Runs a noisy command into a log file, showing its tail only if it fails.
logged() {
  local log="$1"; shift
  if ! "$@" >"$log" 2>&1; then
    tail -40 "$log" >&2
    die "$1 failed; the full log is $log"
  fi
}

# Exit status 0 when CalVer version $1 build $2 is newer than $3 build $4, in
# AppVersion's order: the dotted parts as integers, then the build.
newer_than() {
  local IFS=.
  local -a a=($1) b=($3)
  local i n=$(( ${#a[@]} > ${#b[@]} ? ${#a[@]} : ${#b[@]} ))
  for (( i = 0; i < n; i++ )); do
    (( ${a[i]:-0} > ${b[i]:-0} )) && return 0
    (( ${a[i]:-0} < ${b[i]:-0} )) && return 1
  done
  (( $2 > $4 ))
}

# ---------------------------------------------------------------------------
step "Checking the version and the signing identity"

setting() {
  sed -n "s/^ *$1: *\"\{0,1\}\([^\"]*\)\"\{0,1\} *$/\1/p" "$APPLE/project.yml" | head -1
}
version="$(setting MARKETING_VERSION)"
build="$(setting CURRENT_PROJECT_VERSION)"

# Unpadded: App Store Connect reads each component as an integer, and a
# padded "2026.08.02" has never been through it.
[[ "$version" =~ ^20[0-9]{2}\.(1[0-2]|[1-9])\.(3[01]|[12][0-9]|[1-9])$ ]] ||
  die "MARKETING_VERSION '$version' in project.yml is not an unpadded CalVer date (YYYY.M.D)."
[[ "$build" =~ ^[1-9][0-9]*$ ]] ||
  die "CURRENT_PROJECT_VERSION '$build' in project.yml is not a positive build number."
echo "Council $version ($build)"

pubspec="$(sed -n 's/^version: *//p' "$REPO/pubspec.yaml" | head -1)"
[[ "$pubspec" == "$version+$build" ]] ||
  warn "pubspec.yaml says $pubspec; project.yml asks to keep the two in step while both apps ship."

# The live manifest is only read. What it says decides whether either app
# would take this build: both offer an update only when it is newer, and
# MacUpdateInstaller refuses a download that isn't.
if live="$(curl -fsS --max-time 15 "$MANIFEST_URL" 2>/dev/null)"; then
  field() { plutil -extract "$1" raw -o - - <<<"$live" 2>/dev/null; }
  live_version="$(field platforms.macos.version || field version || true)"
  live_build="$(field platforms.macos.build || field build || echo 0)"
  # The build counter is shared by every platform, so it has to pass the
  # highest one published anywhere, not only the Mac's. The top of the file
  # speaks for the platforms that have no entry of their own, so each entry
  # counts too.
  top_build=0
  for key in build platforms.{macos,ios,android,windows,linux}.build; do
    published="$(field "$key" || true)"
    [[ "$published" =~ ^[0-9]+$ ]] && (( published > top_build )) && top_build="$published"
  done
  echo "updates.json offers the Mac $live_version ($live_build); highest build published: $top_build"
  stale=""
  newer_than "$version" "$build" "$live_version" "$live_build" ||
    stale="$version ($build) is not newer than the published $live_version ($live_build), so neither app would update to it"
  (( build > top_build )) ||
    stale="${stale:+$stale; }build $build does not pass $top_build, and the counter never goes back"
  if [[ -n "$stale" ]]; then
    (( notarize )) && die "$stale. Bump the version in project.yml."
    warn "$stale. Fine for a dry run; a notarised run refuses it."
  fi
else
  (( notarize )) && die "Could not read $MANIFEST_URL to check the version against."
  warn "Could not read $MANIFEST_URL; the version was not checked against it."
fi

identity="$(security find-identity -v -p codesigning |
  sed -n "s/.*\"\(Developer ID Application: .*($TEAM_ID)\)\"/\1/p" | head -1)"
[[ -n "$identity" ]] ||
  die "No 'Developer ID Application' identity for team $TEAM_ID in the keychain. Install it (Xcode > Settings > Accounts, or the .p12) and run this again."
echo "Signing as $identity"

commit="$(git -C "$REPO" rev-parse --short HEAD)"
if [[ -n "$(git -C "$REPO" status --porcelain -- apple)" ]]; then
  (( notarize )) && die "apple/ has uncommitted changes; a release is built from a commit."
  warn "apple/ has uncommitted changes; this dry run is not a build of $commit."
fi

[[ -s "$REPO/assets/model/model_quantized.onnx" ]] ||
  die "The embedding model is missing. Run tools/fetch_model.sh from the repo root first."

out="$APPLE/.build/release/$version+$build"
rm -rf "$out"
mkdir -p "$out"
archive="$out/Council.xcarchive"
export_dir="$out/export"
dmg="$out/$DMG_NAME"

# ---------------------------------------------------------------------------
step "Archiving the Council scheme (Release)"
logged "$out/archive.log" xcodebuild archive \
  -project "$APPLE/Council.xcodeproj" -scheme Council -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$archive" -derivedDataPath "$APPLE/.build/DerivedData" \
  ${COUNCIL_PACKS_MANIFEST:+"COUNCIL_PACKS_MANIFEST=$COUNCIL_PACKS_MANIFEST"}
echo "$archive"
[[ -z "${COUNCIL_PACKS_MANIFEST:-}" ]] ||
  warn "Packs come from $COUNCIL_PACKS_MANIFEST: a release candidate, not a public release."

# ---------------------------------------------------------------------------
step "Exporting with Developer ID signing"
logged "$out/export.log" xcodebuild -exportArchive \
  -archivePath "$archive" -exportPath "$export_dir" \
  -exportOptionsPlist "$APPLE/scripts/export-options-developer-id.plist"
app="$export_dir/Council.app"
[[ -d "$app" ]] || die "The export produced no Council.app; see $out/export.log"

info="$app/Contents/Info.plist"
built_id="$(plutil -extract CFBundleIdentifier raw -o - "$info")"
built_version="$(plutil -extract CFBundleShortVersionString raw -o - "$info")"
built_build="$(plutil -extract CFBundleVersion raw -o - "$info")"
[[ "$built_id" == "$BUNDLE_ID" ]] || die "The app's bundle id is $built_id, not $BUNDLE_ID."
[[ "$built_version" == "$version" && "$built_build" == "$build" ]] ||
  die "The app says $built_version ($built_build), project.yml $version ($build). Regenerate the project with xcodegen."

# Every nested binary, strictly, and the requirement the installer applies.
codesign --verify --deep --strict --all-architectures -vv "$app"
codesign --verify --deep --strict --test-requirement="=$REQUIREMENT" "$app" ||
  die "The app does not meet the installer's requirement: $REQUIREMENT"
flags="$(codesign -dvv "$app" 2>&1)"
grep -q 'flags=.*(runtime)' <<<"$flags" || die "The app is not signed with the hardened runtime."
grep -q "^Authority=Developer ID Application: .*($TEAM_ID)$" <<<"$flags" ||
  die "The app is not signed with the Developer ID certificate."
grep -q '^Timestamp=' <<<"$flags" || die "The app's signature has no secure timestamp."
grep -q 'get-task-allow' <<<"$(codesign -d --entitlements - "$app" 2>/dev/null)" &&
  die "The app carries get-task-allow, which notarisation refuses."
echo "Hardened runtime, Developer ID, timestamped, team $TEAM_ID"

# ---------------------------------------------------------------------------
step "Building $DMG_NAME"
# The layout every release has had, and the one MacUpdateInstaller expects:
# one volume named Council, the app at its top, and an Applications link for
# dragging (a symlink, which the installer never follows).
stage="$out/dmg-root"
mkdir -p "$stage"
ditto "$app" "$stage/Council.app"
ln -s /Applications "$stage/Applications"
logged "$out/hdiutil.log" hdiutil create -volname Council -srcfolder "$stage" \
  -fs HFS+ -format UDZO -ov "$dmg"
rm -rf "$stage"

# ---------------------------------------------------------------------------
step "Signing the DMG"
codesign --sign "$identity" --timestamp --identifier "$DMG_IDENTIFIER" "$dmg"
codesign --verify --strict -vv "$dmg"

# ---------------------------------------------------------------------------
if (( notarize )); then
  step "Notarising with the '$profile' keychain profile (this waits for Apple)"
  result="$out/notarize.json"
  xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait \
    --output-format json >"$result" || true
  status="$(plutil -extract status raw -o - "$result" 2>/dev/null || echo unknown)"
  id="$(plutil -extract id raw -o - "$result" 2>/dev/null || true)"
  if [[ "$status" != "Accepted" ]]; then
    cat "$result" >&2
    if [[ -n "$id" ]]; then
      xcrun notarytool log "$id" --keychain-profile "$profile" "$out/notarize-log.json" || true
      echo "Apple's log: $out/notarize-log.json" >&2
    fi
    die "Notarisation came back '$status'. If the profile is missing, see the top of this script."
  fi
  echo "Accepted ($id)"

  step "Stapling"
  # The ticket goes on the DMG, the file people download. Stapling only the
  # app inside leaves a fresh download unnotarised as far as Gatekeeper knows.
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
else
  step "Skipping notarisation and stapling (--skip-notarize)"
fi

# ---------------------------------------------------------------------------
step "Checking the DMG as Gatekeeper and both installers will see it"
# spctl's verdict on the image, as Gatekeeper gives it on a download. Without
# notarisation this is "rejected" with "Unnotarized Developer ID", expected
# for a dry run and fatal for a real one.
if spctl -a -vv -t install "$dmg"; then
  gatekeeper="accepted"
else
  gatekeeper="rejected"
  (( notarize )) && die "Gatekeeper rejects the stapled DMG."
fi

# Mounted as MacUpdateInstaller mounts it, then the same checks it makes on
# the one app it finds there.
# Its own new folder, so whatever is mounted there is this run's image.
mount="$(mktemp -d "$out/mnt.XXXXXX")"
# Asked before each eject, so diskutil is never given a folder that is only a
# folder on this Mac's own disk. Mounted, it is on another device than $out;
# a folder that can't be looked up counts as not mounted.
mounted() {
  local here parent
  here="$(stat -f %d "$mount")" && parent="$(stat -f %d "$out")" && [[ "$here" != "$parent" ]]
}
eject_dmg() {
  if mounted; then diskutil eject "$mount" >/dev/null 2>&1 || true; fi
  if mounted; then diskutil eject force "$mount" >/dev/null; fi
}
# Set before the attach, which can mount the image and still fail or be
# interrupted. Left mounted, it would stop the next run clearing $out.
trap 'eject_dmg || true' EXIT
logged "$out/attach.log" diskutil image attach --readOnly --nobrowse --mountPoint "$mount" "$dmg"
found=()
for entry in "$mount"/*.app; do
  [[ -d "$entry" && ! -L "$entry" ]] || continue
  [[ "$(plutil -extract CFBundleIdentifier raw -o - "$entry/Contents/Info.plist" 2>/dev/null)" == "$BUNDLE_ID" ]] &&
    found+=("$entry")
done
(( ${#found[@]} == 1 )) || die "The DMG holds ${#found[@]} apps with bundle id $BUNDLE_ID, not one."
codesign --verify --deep --strict --all-architectures -vv "${found[0]}"
codesign --verify --deep --strict --test-requirement="=$REQUIREMENT" "${found[0]}" ||
  die "The app in the DMG does not meet the installer's requirement."
echo "One $BUNDLE_ID at the top of the image, meeting: $REQUIREMENT"
if (( notarize )); then
  spctl -a -vv -t execute "${found[0]}" || die "Gatekeeper rejects the app in the DMG."
fi
eject_dmg
trap - EXIT
rmdir "$mount" 2>/dev/null || true

# ---------------------------------------------------------------------------
sha256="$(shasum -a 256 "$dmg" | awk '{print $1}')"
bytes="$(stat -f %z "$dmg")"
url="$RELEASE_BASE/v$version/$DMG_NAME"

# The Mac's entry under "platforms". Its own version and build let the Mac
# go out ahead of the other platforms, which the manifest allows; leave the
# top-level ones at the release the other platforms are on until they catch up.
fragment="$out/updates-macos.json"
cat >"$fragment" <<JSON
"macos": {
  "kind": "download",
  "url": "$url",
  "version": "$version",
  "build": $build,
  "bytes": $bytes,
  "sha256": "$sha256"
}
JSON

step "Done: Council $version ($build) from $commit"
cat <<EOF
DMG:        $dmg
SHA-256:    $sha256
Size:       $bytes bytes ($(( bytes / 1024 / 1024 )) MB)
Notarised:  $( (( notarize )) && echo "yes, stapled" || echo "NO (--skip-notarize): do not publish this DMG")
Gatekeeper: $gatekeeper

updates.json, under "platforms" (also in $fragment):
$(cat "$fragment")

Not done here: create the v$version release and upload $DMG_NAME, then
update updates.json and download.js on the site and run
\`npm run check:council\` there.
EOF
