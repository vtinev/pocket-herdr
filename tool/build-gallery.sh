#!/usr/bin/env bash
# Writes app/assets/gallery.json, the phone's offline copy of pocketd's mod gallery
# (pocketd/crates/pocketd/src/gallery.rs). With --check it writes nothing and exits 1
# when the file is out of date.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/app/assets/gallery.json"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
(cd "$root/pocketd" && cargo run -q -p pocketd -- mod gallery-json) >"$tmp"
if [ "${1:-}" = "--check" ]; then
  if ! cmp -s "$tmp" "$out"; then
    echo "app/assets/gallery.json is out of date: run tool/build-gallery.sh" >&2
    exit 1
  fi
  exit 0
fi
cp "$tmp" "$out"
