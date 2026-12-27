#!/bin/zsh
# Signs a program or an app. Usage: scripts/sign.sh [--ad-hoc] <path> [identifier]
# local/signing (ignored by git) may hold the SHA-1 of an Apple Development certificate. With it every build has the same
# owner, so the Keychain gives a saved PIN to the next version too. The certificate, which can name its owner's email
# address, goes into the app: a build for someone else is made with --ad-hoc. Without the file, everything is ad hoc.
set -euo pipefail
FILE="${0:A:h:h}/local/signing"
ADHOC=0; [[ ${1:-} == --ad-hoc ]] && { ADHOC=1; shift }
TARGET=$1; ID=(); [[ -n ${2:-} ]] && ID=(--identifier "$2")
if [[ $ADHOC == 1 || ! -f $FILE ]]; then codesign --force --sign - "${ID[@]}" "$TARGET"; echo "signed ad hoc"; exit; fi

CERT=$(tr -d '[:space:]' < "$FILE")
[[ $CERT =~ '^[0-9A-Fa-f]{40}$' ]] || { echo "error: local/signing must hold a certificate's SHA-1 (security find-identity -v -p codesigning)" >&2; exit 1; }
codesign --force --timestamp=none --sign "$CERT" "${ID[@]}" "$TARGET"
info() { codesign -dvv "$TARGET" 2>&1 | sed -n "s/^$1=//p"; }
TEAM=$(info TeamIdentifier); NAME=$(info Identifier)
[[ $TEAM =~ '^[A-Z0-9]{10}$' ]] || { echo "error: that certificate belongs to no Apple team" >&2; exit 1; }
# Who the app is: its name and the team, not this one certificate, which ends after a year.
codesign --force --timestamp=none --sign "$CERT" "${ID[@]}" \
  -r="designated => identifier \"$NAME\" and anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\"" "$TARGET"
echo "signed by an Apple team"
