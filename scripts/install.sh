#!/bin/zsh
# Copies .build-pack/app/Lantern.app to /Applications/Lantern.app. Refuses to replace any app that is not Lantern.
set -euo pipefail
cd "${0:A:h}/.."

ID=local.lantern.app
SRC=.build-pack/app/Lantern.app
DEST=/Applications/Lantern.app
NEW=/Applications/.Lantern.app.new.$$
bundle_id() { /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null || true; }

[[ -d $SRC && "$(bundle_id $SRC)" == $ID ]] || { echo "error: $SRC is missing; run scripts/build-app.sh first" >&2; exit 1; }
codesign --verify --deep --strict "$SRC"

if [[ -e $DEST || -L $DEST ]]; then
  if [[ -L $DEST || "$(bundle_id $DEST)" != $ID ]]; then
    echo "error: $DEST exists and is not Lantern ($ID); leaving it alone" >&2; exit 1
  fi
  if pgrep -f "^$DEST/Contents/MacOS/Lantern" >/dev/null; then
    echo "error: Lantern is running; quit it first" >&2; exit 1
  fi
fi

# Copy beside the destination first, so a failed copy leaves the old install intact.
trap 'rm -rf "$NEW"' EXIT
ditto "$SRC" "$NEW"
codesign --verify --deep --strict "$NEW"
rm -rf "$DEST"
mv "$NEW" "$DEST"
echo "installed $DEST"
