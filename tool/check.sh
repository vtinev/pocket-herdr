#!/usr/bin/env bash
# Runs every check CI runs. --quick skips clippy. FLUTTER overrides the flutter binary.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
flutter_bin="${FLUTTER:-flutter}"
quick=0
[ "${1:-}" = "--quick" ] && quick=1

cd "$root/pocketd"
cargo fmt --check
[ "$quick" = 1 ] || cargo clippy --all-targets -- -D warnings
cargo test
"$root/tool/build-gallery.sh" --check

cd "$root/app"
"$flutter_bin" pub get
"$flutter_bin" analyze
"$flutter_bin" test
