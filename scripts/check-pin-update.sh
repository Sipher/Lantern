#!/bin/zsh
# Does a PIN saved by one build reach the next? Two different small programs around the real FamilyViewPIN.swift, signed like
# the app; a made-up PIN under a name of its own, removed afterwards. Never touches the player's PIN. Opens nothing.
# Usage: scripts/check-pin-update.sh [--ad-hoc]
set -euo pipefail
ROOT="${0:A:h:h}"; TMP=$(mktemp -d); SERVICE="local.lantern.test.$(uuidgen)"
trap '"$TMP/one" remove $SERVICE >/dev/null 2>&1 || true; "$TMP/two" remove $SERVICE >/dev/null 2>&1 || true; rm -rf "$TMP"' EXIT
cat > "$TMP/main.swift" <<'S'
import Foundation
let store = KeychainPINStore(service: CommandLine.arguments[2]), made = FamilyViewPIN("4071")!
#if SECOND
let name = "second build"
#else
let name = "first build"
#endif
switch CommandLine.arguments[1] {
case "save": try store.save(made); print("saved by the \(name)")
case "read": print(store.pin() == made ? "readable" : "not readable")
default: try store.remove()
}
S
swiftc -suppress-warnings "$TMP/main.swift" "$ROOT/Sources/LanternCore/FamilyViewPIN.swift" -o "$TMP/one" & A=$!
swiftc -suppress-warnings -D SECOND "$TMP/main.swift" "$ROOT/Sources/LanternCore/FamilyViewPIN.swift" -o "$TMP/two" & B=$!
wait $A; wait $B
for p in one two; do "$ROOT/scripts/sign.sh" $@ "$TMP/$p" local.lantern.test.pin; done
hash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
[[ $(hash "$TMP/one") != $(hash "$TMP/two") ]] || { echo "error: the two builds are the same" >&2; exit 1; }
"$TMP/one" save $SERVICE
echo "by the same build: $("$TMP/one" read $SERVICE)"
AFTER=$("$TMP/two" read $SERVICE); echo "by the next build: $AFTER"
[[ $AFTER == readable ]]
