#!/bin/sh
set -eu
cd "$(dirname "$0")"
go_bin=${GO_BIN:-go}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir -p bin
for arch in arm64 amd64; do
    CGO_ENABLED=1 MACOSX_DEPLOYMENT_TARGET=13.0 GOOS=darwin GOARCH="$arch" "$go_bin" build -mod=readonly -trimpath -ldflags='-s -w' -o "$tmp/$arch" .
done
/usr/bin/lipo -create "$tmp/arm64" "$tmp/amd64" -output "$tmp/republic-core"
/usr/bin/codesign --force --sign - "$tmp/republic-core"
/usr/bin/install -m 755 "$tmp/republic-core" bin/republic-core
