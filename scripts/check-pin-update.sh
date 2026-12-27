#!/bin/zsh
# Does a PIN saved by one build reach the next? Two different small programs around the real FamilyViewPIN.swift, signed like
# the app; a made-up PIN in a temporary folder. Never touches the player's PIN. Opens nothing.
# Usage: scripts/check-pin-update.sh
set -euo pipefail
ROOT="${0:A:h:h}"; TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/main.swift" <<'S'
import Foundation
let store = FilePINStore(file: URL(fileURLWithPath: CommandLine.arguments[2])), made = FamilyViewPIN("4071")!
#if SECOND
let name = "second build"
#else
let name = "first build"
#endif
switch CommandLine.arguments[1] {
case "save": try store.save(made); print("saved by the \(name)")
default: print(store.pin() == made ? "readable" : "not readable")
}
S
swiftc -suppress-warnings "$TMP/main.swift" "$ROOT/Sources/LanternCore/FamilyViewPIN.swift" -o "$TMP/one" & A=$!
swiftc -suppress-warnings -D SECOND "$TMP/main.swift" "$ROOT/Sources/LanternCore/FamilyViewPIN.swift" -o "$TMP/two" & B=$!
wait $A; wait $B
for p in one two; do codesign --force --sign - --identifier local.lantern.app "$TMP/$p"; done
hash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
[[ $(hash "$TMP/one") != $(hash "$TMP/two") ]] || { echo "error: the two builds are the same" >&2; exit 1; }
"$TMP/one" save "$TMP/pin"
echo "by the same build: $("$TMP/one" read "$TMP/pin")"
AFTER=$("$TMP/two" read "$TMP/pin"); echo "by the next build: $AFTER"
[[ $AFTER == readable ]]
