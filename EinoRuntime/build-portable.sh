#!/bin/sh
set -eu
cd "$(dirname "$0")"
go_bin=${GO_BIN:-go}
out=${1:-dist}
mkdir -p "$out"
for platform in linux windows; do
    suffix=
    if [ "$platform" = windows ]; then suffix=.exe; fi
    for arch in amd64 arm64; do
        CGO_ENABLED=0 GOOS="$platform" GOARCH="$arch" "$go_bin" build -mod=readonly -trimpath \
            -ldflags='-s -w' -o "$out/republic-$platform-$arch$suffix" .
    done
done
