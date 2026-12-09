#!/usr/bin/env bash
# Cross-builds pocketd for the machines the app installs it on (static musl, x86_64 and
# aarch64 Linux) and puts the binaries in app/assets/pocketd/ for the APK to carry.
# Needs: cargo-zigbuild, ziglang, and the two musl rust targets (docs/DEVELOPMENT.md).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/app/assets/pocketd"
mkdir -p "$out"

cd "$root/pocketd"
cargo zigbuild --release -p pocketd \
  --target x86_64-unknown-linux-musl \
  --target aarch64-unknown-linux-musl

cp target/x86_64-unknown-linux-musl/release/pocketd "$out/pocketd-x86_64-linux"
cp target/aarch64-unknown-linux-musl/release/pocketd "$out/pocketd-aarch64-linux"
(cd "$out" && sha256sum pocketd-x86_64-linux pocketd-aarch64-linux > SHA256SUMS)
echo "built:"
ls -l "$out"
