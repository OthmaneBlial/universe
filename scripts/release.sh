#!/bin/sh
# Build the release archives that install.sh and the Homebrew formula expect, in artifacts/release.
set -eu
cd "$(dirname "$0")/.."
out=artifacts/release
mkdir -p "$out"
for target in macos-arm64:aarch64-macos.13.0 linux-arm64:aarch64-linux-musl linux-x86_64:x86_64-linux-musl; do
  name=universe-${target%%:*}
  zig build -Doptimize=ReleaseSafe -Dtarget="${target#*:}" -Dstrip --prefix "$out/$name"
  cp "$out/$name/bin/universe" README.md LICENSE THIRD_PARTY_NOTICES.md "$out/$name/"
  tar --no-xattrs --no-mac-metadata -czf "$out/$name.tar.gz" -C "$out/$name" universe README.md LICENSE THIRD_PARTY_NOTICES.md
done
cd "$out"
shasum -a 256 universe-*.tar.gz | tee SHA256SUMS
