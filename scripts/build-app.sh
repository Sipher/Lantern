#!/bin/zsh
# Builds the release Lantern product and assembles .build-pack/app/Lantern.app, signed by scripts/sign.sh.
# Usage: scripts/build-app.sh [--for-friend]     (the only thing it ever deletes is the app it makes, and never while it runs)
# --for-friend: always ad hoc, in .build-pack/friend, and zipped into local/for-friends.
set -euo pipefail
cd "${0:A:h}/.."

VERSION=$(<VERSION)
BUNDLE_ID=local.lantern.app
SCRATCH=.build-pack
APP=.build-pack/app/Lantern.app AS=()
[[ ${1:-} == --for-friend ]] && APP=.build-pack/friend/Lantern.app AS=(--ad-hoc)

for f in Resources/AppIcon.icns Resources/engine-manifest.json Resources/tools/steam-pin.exe LICENSE THIRD_PARTY.md; do
  [[ -f $f ]] || { echo "error: missing $f" >&2; exit 1; }
done

# Nothing is built from a tree whose third-party files are not the locked ones.
python3 -I scripts/check-sources.py Resources

# The SDK version is passed to the linker by hand, as Highball does: some SwiftPM versions otherwise
# record the deployment target (14.0) as the SDK and macOS 26+ draws the app in its compatibility look.
SDK_VERSION=$(xcrun --sdk macosx --show-sdk-version)
taskpolicy -b swift build -c release -j 3 --scratch-path $SCRATCH --product Lantern \
  -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$SDK_VERSION"
BIN_DIR=$(swift build -c release --scratch-path $SCRATCH --show-bin-path)

if pgrep -f "^${PWD}/$APP/Contents/MacOS/Lantern" >/dev/null; then echo "error: that build is running; quit it first" >&2; exit 1; fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -X "$BIN_DIR/Lantern" "$APP/Contents/MacOS/Lantern"
# No extended attributes or resource forks: codesign rejects them.
ditto --norsrc --noextattr --noqtn Resources "$APP/Contents/Resources"
find "$APP" -name .DS_Store -delete
# Under Resources, not Contents: stray files at the bundle's top level break the signature.
cp -X LICENSE THIRD_PARTY.md "$APP/Contents/Resources/"

# LSApplicationCategoryType games: lets macOS Game Mode apply to the Wine processes the app starts.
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
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>GPL-3.0. Includes HighballKit from Highball.</string>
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
scripts/sign.sh $AS "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"
plutil -lint "$APP/Contents/Info.plist"
echo "built $APP ($VERSION, $(du -sh "$APP" | cut -f1 | tr -d ' '))"
if [[ -n $AS ]]; then
  [[ "$(codesign -dvv "$APP" 2>&1)" == *Signature=adhoc* ]] || { echo "error: a build for someone else must be ad hoc" >&2; exit 1; }
  ZIP="local/for-friends/Lantern-$VERSION.zip"
  mkdir -p "${ZIP:h}"; ditto -c -k --norsrc --keepParent "$APP" "$ZIP"; echo "zipped $ZIP"
fi
