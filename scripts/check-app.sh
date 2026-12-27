#!/bin/zsh
# Headless checks of a built bundle. Opens nothing.
# Usage: scripts/check-app.sh [path/to/Lantern.app]
set -uo pipefail
ROOT="${0:A:h:h}"
APP="${1:-$ROOT/.build-pack/app/Lantern.app}"
APP="${APP:A}"
RES="$APP/Contents/Resources"
PLIST="$APP/Contents/Info.plist"
[[ -d $APP ]] || { echo "FAIL: no bundle at $APP (run scripts/build-app.sh)"; exit 1; }
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT

fail() { echo "  $*"; rc=1; }
key() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null; }

check_signature() {
  rc=0
  codesign --verify --deep --strict "$APP" 2>&1 || fail "app signature does not verify"
  return $rc
}
check_plist() {
  rc=0
  plutil -lint -s "$PLIST" || fail "Info.plist does not lint"
  local k want
  for k want in CFBundleIdentifier local.lantern.app CFBundleShortVersionString "$(<"$ROOT/VERSION")" LSMinimumSystemVersion 14.0 \
      LSApplicationCategoryType public.app-category.games NSHighResolutionCapable true CFBundleExecutable Lantern \
      CFBundleIconFile AppIcon; do
    [[ "$(key $k)" == "$want" ]] || fail "$k is '$(key $k)', expected '$want'"
  done
  for k in NSMicrophoneUsageDescription NSLocalNetworkUsageDescription; do
    [[ -n "$(key $k)" ]] || fail "$k missing"
  done
  [[ -x "$APP/Contents/MacOS/Lantern" ]] || fail "main executable missing"
  return $rc
}
check_resources() {
  rc=0
  local f
  for f in AppIcon.icns engine-manifest.json steam.json counter-strike-2.json \
      db-games/counter-strike-2.json db-games/deadlock.json d3dmetal-license.txt LICENSE THIRD_PARTY.md \
      tools/steam-pin.exe; do
    [[ -s "$RES/$f" ]] || fail "missing $f"
  done
  # Everything in the source Resources folder must have made it into the bundle.
  if [[ -d $ROOT/Resources ]]; then
    for f in "$ROOT"/Resources/**/*(.N); do
      [[ -e "$RES/${f#$ROOT/Resources/}" ]] || fail "not copied: ${f#$ROOT/Resources/}"
    done
  fi
  for f in "$RES"/**/*(N); do
    [[ "$f" == "$RES/tools/steam-pin.exe" ]] && continue   # ours: helpers/steam-pin
    case "${f:t}" in *.exe|Assets.car|*[Hh]ighball*) fail "should not be bundled: ${f#$RES/}" ;; esac
  done
  return $rc
}
check_json() {
  rc=0
  local f n=0
  for f in "$RES"/**/*.json(N); do
    jq -e . "$f" >/dev/null 2>&1 || fail "invalid JSON: ${f#$RES/}"
    (( n++ ))
  done
  (( n > 0 )) || fail "no JSON files"
  echo "  $n JSON files"
  return $rc
}
check_paths() {
  rc=0
  local hits
  hits=$(grep -rlI -e "$ROOT" -e '/private/tmp/claude' -e '/scratchpad/' -e '\.build-' "$RES" 2>/dev/null)
  [[ -z $hits ]] || fail "build-machine paths in: $hits"
  [[ -z "$(find "$APP" -type l)" ]] || fail "bundle contains symlinks"
  return $rc
}
# Every third-party file in the app, byte for byte against dependencies.lock.json.
check_sources() { python3 -I "$ROOT/scripts/check-sources.py" "$RES"; }
check_icon() {
  rc=0
  local set="$TMP/AppIcon.iconset" points scale file px got
  iconutil -c iconset "$RES/AppIcon.icns" -o "$set" || { fail "icns does not unpack"; return 1; }
  for points in 16 32 128 256 512; do
    for scale in 1 2; do
      file="$set/icon_${points}x${points}.png"; (( scale == 2 )) && file="$set/icon_${points}x${points}@2x.png"
      px=$(( points * scale ))
      got=$(sips -g pixelWidth -g pixelHeight "$file" 2>/dev/null | awk '/pixel/{printf "%s ", $2}')
      [[ "$got" == "$px $px " ]] || fail "icon ${points}@${scale}x: got '${got:-nothing}', expected $px"
    done
  done
  return $rc
}

checks=(signature plist resources json paths sources icon)
pids=()
for c in $checks; do
  check_$c >"$TMP/$c.log" 2>&1 &
  pids+=("$!")
done
status_all=0
i=0
for c in $checks; do
  (( i++ ))
  if wait "${pids[i]}"; then echo "PASS $c"; else echo "FAIL $c"; status_all=1; fi
  cat "$TMP/$c.log"
done
echo "checked $APP in ${SECONDS}s: $([[ $status_all == 0 ]] && echo all passed || echo FAILED)"
exit $status_all
