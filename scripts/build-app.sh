#!/bin/zsh
# Builds the release Lantern product and assembles .build-pack/app/Lantern.app, signed ad hoc.
# Usage: scripts/build-app.sh [--dmg]     (the only things it ever deletes are the app and the disk image it makes, never while the app runs)
# --dmg: in .build-pack/dmg, and as a disk image in local/for-friends.
set -euo pipefail
cd "${0:A:h}/.."

VERSION=$(<VERSION) STAGE=Alpha
# Counts up with every commit, so macOS never takes an older copy for the newer one.
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
BUNDLE_ID=local.lantern.app
SCRATCH=.build-pack
APP=.build-pack/app/Lantern.app DMG=
[[ ${1:-} == --dmg ]] && APP=.build-pack/dmg/Lantern.app DMG="local/for-friends/Lantern-$VERSION-${STAGE:l}.dmg"

for f in Resources/AppIcon.icns Resources/engine-manifest.json Resources/tools/steam-pin.exe LICENSE THIRD_PARTY.md; do
  [[ -f $f ]] || { echo "error: missing $f" >&2; exit 1; }
done

# Nothing is built from a tree whose third-party files are not the locked ones.
python3 -I scripts/check-sources.py Resources

# The SDK version is passed to the linker by hand, as Highball does: some SwiftPM versions otherwise
# record the deployment target (14.0) as the SDK and macOS 26+ draws the app in its compatibility look.
# -reproducible keeps the time of the build out of the program, so that anyone can rebuild a release and compare (docs/verify.md).
SDK_VERSION=$(xcrun --sdk macosx --show-sdk-version)
taskpolicy -b swift build -c release -j 3 --scratch-path $SCRATCH --product Lantern \
  -Xlinker -reproducible -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$SDK_VERSION"
BIN_DIR=$(swift build -c release --scratch-path $SCRATCH --show-bin-path)

if pgrep -f "^${PWD}/$APP/Contents/MacOS/Lantern" >/dev/null; then echo "error: that build is running; quit it first" >&2; exit 1; fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -X "$BIN_DIR/Lantern" "$APP/Contents/MacOS/Lantern"
# Debug symbols name the folders of the Mac that built it. check-app.sh refuses an app that still does.
strip -S -x "$APP/Contents/MacOS/Lantern"
# No extended attributes or resource forks: codesign rejects them.
ditto --norsrc --noextattr --noqtn Resources "$APP/Contents/Resources"
find "$APP" -name .DS_Store -delete
# Under Resources, not Contents: stray files at the bundle's top level break the signature.
cp -X LICENSE THIRD_PARTY.md "$APP/Contents/Resources/"

# LSApplicationCategoryType games: Lantern itself counts as a game for macOS. The games it starts have a bundle of their own (GameBundle.swift).
# NSMicrophoneUsageDescription / NSLocalNetworkUsageDescription: Wine is a child of this app, so
# macOS attributes its microphone (voice chat) and LAN use (Steam, game discovery) to Lantern, and
# without the text the microphone is denied silently.
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Lantern</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleName</key><string>Lantern</string>
  <key>CFBundleDisplayName</key><string>Lantern</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>LanternStage</key><string>${STAGE}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Copyright 2026 Sipher. Includes HighballKit, Copyright 2026 Gauthier Piarrette and the other authors of Highball. GPL-3.0, no warranty.</string>
  <key>NSMicrophoneUsageDescription</key><string>Windows games use the microphone for voice chat. macOS asks the first time one does.</string>
  <key>NSLocalNetworkUsageDescription</key><string>Steam and some games look for players and devices on your network.</string>
</dict></plist>
PLIST

# Without the hardened runtime, so no entitlements are needed
# (the audio-input entitlement only matters under the hardened runtime). Highball's extra WineLoader
# helper is for arm64 engines only and needs Apple's restricted entitlement with a provisioning
# profile, which this build does not have; Lantern uses the x86_64 engine under Rosetta.
# Resources holds no Mac program (check-sources.py refuses one), so only the app itself is signed and
# every third-party file in it keeps the bytes that dependencies.lock.json names.
codesign --force --sign - "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"
plutil -lint "$APP/Contents/Info.plist"
echo "built $APP ($VERSION, $(du -sh "$APP" | cut -f1 | tr -d ' '))"
[[ -z $DMG ]] || scripts/make-dmg.sh "$APP" "$DMG" "Lantern $STAGE"
