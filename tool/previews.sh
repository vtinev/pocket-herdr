#!/usr/bin/env bash
# Renders the README images: phone screens from the real widgets with demo data
# (app/test/previews/screens_preview.dart), then the banners in tool/previews/*.html.
# Needs Flutter and a Chrome or Chromium (CHROME=/path/to/chrome).
set -euo pipefail
cd "$(dirname "$0")/.."
flutter="${FLUTTER:-flutter}"
chrome="${CHROME:-$(command -v chromium || command -v google-chrome || ls -d ~/.cache/ms-playwright/chromium_headless_shell-*/*/chrome-headless-shell 2>/dev/null | tail -1)}"
[ -x "$chrome" ] || { echo "set CHROME to a Chrome or Chromium binary" >&2; exit 1; }
(cd app && "$flutter" test test/previews/screens_preview.dart --update-goldens)
for page in hero themes mods widgets notes; do
  "$chrome" --headless --disable-gpu --hide-scrollbars --allow-file-access-from-files \
    --force-device-scale-factor=1 --window-size=2540,1520 --virtual-time-budget=3000 \
    --screenshot="$PWD/docs/images/pocketdevdesk-$page.png" "file://$PWD/tool/previews/$page.html" 2>/dev/null
done
ls -la docs/images/*.png
