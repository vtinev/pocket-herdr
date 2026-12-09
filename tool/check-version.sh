#!/usr/bin/env bash
# Fails unless pubspec, app_info.dart and the pocketd workspace agree on one version,
# and, in CI on a v* tag, the tag agrees too. Why: the app asks the machine for exactly
# the pocketd it carries, so a mismatch ships an app that cannot start its helper.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"

pub="$(sed -nE 's/^version:[[:space:]]*([0-9]+\.[0-9]+\.[0-9]+)(\+[0-9]+)?[[:space:]]*$/\1/p' "$root/app/pubspec.yaml" | head -n1)"
app="$(sed -nE "s/^const appVersion = '([0-9]+\.[0-9]+\.[0-9]+)'.*/\1/p" "$root/app/lib/data/app_info.dart" | head -n1)"
crate="$(sed -nE 's/^version[[:space:]]*=[[:space:]]*"([0-9]+\.[0-9]+\.[0-9]+)".*/\1/p' "$root/pocketd/Cargo.toml" | head -n1)"

echo "pubspec=$pub app_info=$app cargo=$crate tag=${GITHUB_REF_NAME:-none}"
[ -n "$pub" ] && [ -n "$app" ] && [ -n "$crate" ] || { echo "could not read a version" >&2; exit 1; }
if [ "$pub" != "$app" ] || [ "$pub" != "$crate" ]; then
  echo "versions differ" >&2
  exit 1
fi
case "${GITHUB_REF_NAME:-}" in
  v*) [ "${GITHUB_REF_NAME#v}" = "$pub" ] || { echo "tag ${GITHUB_REF_NAME} does not match $pub" >&2; exit 1; } ;;
esac
echo ok
