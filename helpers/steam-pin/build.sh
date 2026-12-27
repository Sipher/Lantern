#!/bin/zsh
# Builds the PIN helper with the Go compiler already on this Mac: standard library only, nothing is downloaded.
# The compiler has to be the version in dependencies.lock.json, so that anyone gets the same bytes from the same source.
# Usage: build.sh <output.exe>
# Lantern offers a saved PIN only when this program is in Resources/tools/steam-pin.exe.
set -euo pipefail
OUT=${1:?where to write the program}
OUT=${OUT:a}
cd "${0:A:h}"
export GOTOOLCHAIN=local GOPROXY=off GOFLAGS=-mod=readonly
WANT=$(plutil -extract toolchain.go.version raw -o - ../../dependencies.lock.json)
[[ "$(go env GOVERSION)" == "go$WANT" ]] || { echo "error: this is $(go env GOVERSION), the lock wants go$WANT" >&2; exit 1; }
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 taskpolicy -b go build -trimpath -buildvcs=false -ldflags "-s -w" -o "$OUT" .
