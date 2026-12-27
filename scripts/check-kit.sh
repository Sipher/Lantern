#!/bin/zsh
# Checks that Sources/HighballKit is Highball's own code plus the changes listed in docs/KIT_PATCHES.md.
# Fails if a file differs, is missing or is extra without being listed, or is listed for nothing.
# Reads only; needs a local clone of Highball (a bare one will do): the one named, or HIGHBALL_CLONE, or ../Lantern-upstream/highball.git.
# Usage: scripts/check-kit.sh [clone] [commit]
#   At an upgrade, name the new version's commit: what it prints is what has to be looked at again.
set -euo pipefail
ROOT="${0:A:h:h}"
CLONE="${1:-${HIGHBALL_CLONE:-$ROOT/../Lantern-upstream/highball.git}}"
COMMIT="${2:-f08285022b8483184eee567efa4e257805096f82}"   # tag v0.10.32
KIT=Sources/HighballKit
LIST="$ROOT/docs/KIT_PATCHES.md"

git -C "$CLONE" cat-file -e "$COMMIT^{commit}" 2>/dev/null || { echo "FAIL: no commit $COMMIT in $CLONE (name the clone, or set HIGHBALL_CLONE)"; exit 1; }
[[ -d "$ROOT/$KIT" ]] || { echo "FAIL: no $ROOT/$KIT"; exit 1; }

# File names at the start of a table row or list item, under one heading of the list.
listed() { awk -v want="## $1" '/^## /{on=($0==want)} on' "$LIST" | sed -nE 's/^[-|] `([^`]+)`.*/\1/p' | sort -u; }
changed=("${(@f)$(listed 'Changed files')}")
removed=("${(@f)$(listed 'Removed files')}")

typeset -A theirs ours
while IFS=$'\t' read -r meta name; do theirs[${name#$KIT/}]=${meta##* }; done \
  < <(git -C "$CLONE" -c core.quotePath=false ls-tree -r "$COMMIT" -- "$KIT/")
(( ${#theirs} )) || { echo "FAIL: that commit has no $KIT"; exit 1; }
while IFS= read -r file; do ours[${file#$ROOT/$KIT/}]=$(git hash-object --no-filters "$file"); done \
  < <(find "$ROOT/$KIT" ! -type d ! -name .DS_Store)

bad=0 same=0 edited=0 gone=0
fail() { echo "  $*"; bad=$((bad + 1)); }
for name in ${(ok)theirs}; do
  if [[ -z "${ours[$name]:-}" ]]; then
    if (( ${removed[(Ie)$name]} )); then gone=$((gone + 1)); else fail "missing, not listed: $name"; fi
  elif [[ "${ours[$name]}" != "${theirs[$name]}" ]]; then
    if (( ${changed[(Ie)$name]} )); then edited=$((edited + 1)); else fail "differs, not listed: $name"; fi
  else
    same=$((same + 1))
    if (( ${changed[(Ie)$name]} )); then fail "listed as changed, but it is Highball's own: $name"; fi
  fi
done
for name in ${(ok)ours}; do [[ -n "${theirs[$name]:-}" ]] || fail "extra, not Highball's: $name"; done
for name in $removed; do
  [[ -n "$name" ]] || continue
  [[ -n "${theirs[$name]:-}" ]] || fail "listed as removed, but Highball has no such file: $name"
  [[ -z "${ours[$name]:-}" ]] || fail "listed as removed, but it is here: $name"
done
for name in $changed; do [[ -z "$name" || -n "${ours[$name]:-}" ]] || fail "listed as changed, but it is not here: $name"; done

echo "  against ${COMMIT[1,12]}: $same identical, $edited changed as listed, $gone removed as listed, $bad problems"
(( bad == 0 ))
