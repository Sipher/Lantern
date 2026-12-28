#!/bin/zsh
# Packs a built app into a disk image: the app, a link to Applications and what to do when macOS blocks it.
# Usage: scripts/make-dmg.sh <Lantern.app> <out.dmg> <volume name>     (build-app.sh --dmg calls it; opens no window)
set -euo pipefail
cd "${0:A:h}/.."
APP="$1" OUT="$2" NAME="$3"
TMP=$(mktemp -d)
trap 'hdiutil detach -quiet "$TMP/mnt" 2>/dev/null || true; rm -rf "$TMP"' EXIT

mkdir "$TMP/root" "$TMP/mnt"
ditto "$APP" "$TMP/root/Lantern.app"
ln -s /Applications "$TMP/root/Applications"
cp scripts/dmg-readme.txt "$TMP/root/Read me first.txt"
python3 -I scripts/dmg-layout.py "$TMP/root/.DS_Store"

hdiutil create -quiet -fs HFS+ -format UDZO -imagekey zlib-level=9 -volname "$NAME" -srcfolder "$TMP/root" "$TMP/new.dmg"

# What is in the image is what was built. Only then does it replace an older one.
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$TMP/mnt" "$TMP/new.dmg"
codesign --verify --deep --strict "$TMP/mnt/Lantern.app"
diff -r "$APP" "$TMP/mnt/Lantern.app"
[[ "$(readlink "$TMP/mnt/Applications")" == /Applications && -s "$TMP/mnt/Read me first.txt" ]]
cmp "$TMP/root/.DS_Store" "$TMP/mnt/.DS_Store"
hdiutil detach -quiet "$TMP/mnt"
mkdir -p "${OUT:h}"; mv -f "$TMP/new.dmg" "$OUT"
echo "packed $OUT ($(du -h "$OUT" | cut -f1 | tr -d ' '), sha256 $(shasum -a 256 "$OUT" | cut -d' ' -f1))"
