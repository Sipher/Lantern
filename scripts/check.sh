#!/bin/zsh
# Every check before a commit, all at once. Opens nothing, changes nothing outside .build-core.
# Usage: scripts/check.sh
set -uo pipefail
cd "${0:A:h:h}"
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT

check_private() {   # what git would commit: this Mac's folders, the committer's own address, keys
  local own hits; own=$(git config --global user.email || true)
  hits=$(git grep -nIF --cached -e "$HOME/" ${own:+-e "$own"} || true)
  hits+=$(git grep -nIE --cached -e 'gh[pousr]_[A-Za-z0-9]{30}' -e 'github_pat_[A-Za-z0-9_]{30}' -e 'BEGIN [A-Z ]*PRIVATE KEY-' || true)
  hits+=$(git ls-files local | sed 's/$/: the \/local folder is never committed/')
  [[ -z $hits ]] || { echo "$hits" | cut -c1-160; return 1; }
}
check_author() {
  local mail; mail=$(git config user.email)
  [[ $mail == *@users.noreply.github.com ]] || { echo "  commits here use GitHub's noreply address: git config user.email <id>+<name>@users.noreply.github.com"; return 1; }
}
check_sources() { python3 -I scripts/check-sources.py Resources; }
check_refusals() { python3 -I scripts/check-sources-test.py | tail -1; }
check_changelog() {   # this version is in both changelogs, and their bullets are the same
  local v; v=$(<VERSION)
  grep -qxF "## $v" CHANGELOG.md || { echo "  CHANGELOG.md has no entry for $v"; return 1; }
  grep -qF "<h2 id=\"$v\">" site/changelog.html || { echo "  site/changelog.html has no entry for $v"; return 1; }
  diff <(sed -n 's/^- //p' CHANGELOG.md) <(sed -n 's/^ *<li>\(.*\)<\/li>$/\1/p' site/changelog.html)
}
check_helper() {   # steam-pin.exe is what its source gives. Only the locked Go makes the same bytes
  local want have; want=go$(plutil -extract toolchain.go.version raw -o - dependencies.lock.json)
  have=$(GOTOOLCHAIN=local go env GOVERSION 2>/dev/null)
  [[ $have == $want ]] || { echo "  steam-pin.exe was not rebuilt: that needs $want, and this Mac has ${have:-no Go}"; return 3; }
  helpers/steam-pin/build.sh "$TMP/steam-pin.exe" || return 1
  cmp "$TMP/steam-pin.exe" Resources/tools/steam-pin.exe && echo "  steam-pin.exe rebuilt with $want: the same bytes"
}
check_kit() { scripts/check-kit.sh; }
check_tests() {
  swift build --build-tests -j 6 --scratch-path .build-core 2>&1 | grep -E 'error:|warning: unre|Compiling|Build complete' | tail -15
  (( pipestatus[1] == 0 )) || return 1
  swift test --skip-build --scratch-path .build-core 2>&1 | grep -E 'error:|Executed' | tail -1
  (( pipestatus[1] == 0 )) || return 1
  .build-core/debug/Lantern --check 2>&1 | tail -1
  return $pipestatus[1]
}

checks=(private author sources refusals changelog helper kit tests) pids=() skipped=() all=0 i=0
for c in $checks; do check_$c >"$TMP/$c" 2>&1 & pids+=($!); done
for c in $checks; do
  (( i++ ))
  wait $pids[i]
  case $c:$? in
    *:0) echo "PASS $c" ;;
    helper:3) echo "SKIPPED $c"; skipped+=($c) ;;
    *) echo "FAIL $c"; all=1 ;;
  esac
  cat "$TMP/$c"
done
echo "$([[ $all == 0 ]] && echo 'all passed' || echo FAILED)${skipped:+, skipped: $skipped} in ${SECONDS}s"
exit $all
