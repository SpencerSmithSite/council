# TEMPORARY (issue 330). Each part goes on if another fails.
core=apple/CouncilCore
new=$core/Sources/CouncilCore/UserData/ReadingReminders.swift
git show 7afd9e2:$new > /tmp/old.swift
build() { # code flags
  mkdir -p $1/Probe.app
  cat > $1/Probe.app/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.example.reminderprobe.$1</string>
<key>CFBundleExecutable</key><string>Probe</string>
<key>CFBundleName</key><string>Probe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>26.0</string>
<key>UILaunchScreen</key><dict/>
</dict></plist>
P
  for v in 5 6; do
    xcrun -sdk iphonesimulator swiftc -target arm64-apple-ios26.0-simulator -swift-version $v -enable-bare-slash-regex \
      -package-name probe -parse-as-library $3 -o $1/Probe.app/Probe tools/reminder_probe/Probe.swift $2 \
      $core/Sources/CouncilShared/Plans/ReadingPlans.swift $core/Sources/CouncilShared/Widgets/AppGroup.swift 2>&1 | grep error:
    [ -x $1/Probe.app/Probe ] && break
  done
  codesign -s - --force $1/Probe.app
}
build old /tmp/old.swift "-D OLD"
build new $new ""

rm -rf mini; mkdir -p mini/Sources/CouncilCore mini/Tests/CouncilCoreTests
cp $new $core/Sources/CouncilShared/Plans/ReadingPlans.swift $core/Sources/CouncilShared/Widgets/AppGroup.swift mini/Sources/CouncilCore/
echo 'public struct SectionHeader: Sendable, Hashable { public let id: Int; public let title: String?; public let unitNumber: Int? }' > mini/Sources/CouncilCore/Section.swift
cp $core/Tests/CouncilCoreTests/ReadingReminderTests.swift $core/Tests/CouncilSharedTests/Support.swift mini/Tests/CouncilCoreTests/
cat > mini/Package.swift <<'P'
// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "CouncilCore", platforms: [.macOS(.v26)],
    targets: [.target(name: "CouncilCore"), .testTarget(name: "CouncilCoreTests", dependencies: ["CouncilCore"])],
    swiftLanguageModes: [.v6])
P
( cd mini; f=Sources/CouncilCore/ReadingReminders.swift; cp $f /tmp/new.swift
  t() { swift test 2>&1 | grep -E "error:|✘|Test run" | cut -c1-300; }
  echo "UNIT new code"; t
  sed -i '' 's/if !unreadToday {/if !reminders.contains(where: { $0.identifier == "reading-reminder-2026-12-13" }) {/' $f
  cmp -s $f /tmp/new.swift && echo "UNIT not changed"; echo "UNIT old rule for one already shown"; t
  cp /tmp/new.swift $f; sed -i '' 's/ && !wanted.contains($0)//' $f
  cmp -s $f /tmp/new.swift && echo "UNIT not changed"; echo "UNIT every day taken away first"; t )

id=$(xcrun simctl list devices available | grep -E '^ +iPhone' | head -1 | grep -oE '[0-9A-F-]{36}')
xcrun simctl list devices available | grep -B1 -E "$id"; xcrun simctl list runtimes | grep iOS
xcrun simctl bootstatus "$id" -b
for c in old new; do
  echo "PROBE == $c code"
  xcrun simctl install "$id" $c/Probe.app
  xcrun simctl launch --console-pty "$id" org.example.reminderprobe.$c > $c.txt 2>&1 &
  for i in $(seq 60); do sleep 5; grep -q 'PROBE done' $c.txt && break; done
  cat $c.txt
done
grep -q 'PROBE done' old.txt && grep -q 'PROBE done' new.txt
