#!/usr/bin/env bash
# Renders every README and launch image: phone screens from the real widgets with demo
# data (app/test/previews/screens_preview.dart into docs/images/screens/, then
# launch_preview.dart into docs/images/launch/screens/), then the pages in
# tool/launch/*.html into docs/images/launch/. --pages skips the screens.
# Needs Flutter and a Chrome or Chromium (CHROME=/path).
set -euo pipefail
cd "$(dirname "$0")/.."
flutter="${FLUTTER:-flutter}"
chrome="${CHROME:-$(command -v chromium || command -v google-chrome || ls -d ~/.cache/ms-playwright/chromium_headless_shell-*/*/chrome-headless-shell 2>/dev/null | tail -1)}"
[ -x "$chrome" ] || { echo "set CHROME to a Chrome or Chromium binary" >&2; exit 1; }
if [ "${1:-}" != "--pages" ]; then
  # In order: the launch screens read docs/images/screens/home-dark.png.
  (cd app && "$flutter" test test/previews/screens_preview.dart --update-goldens)
  (cd app && "$flutter" test test/previews/launch_preview.dart --update-goldens)
fi
render() { # page, width, height
  "$chrome" --headless --disable-gpu --hide-scrollbars --allow-file-access-from-files \
    --force-device-scale-factor=1 --window-size="$2,$3" --virtual-time-budget=3000 \
    --screenshot="$PWD/docs/images/launch/$1.png" "file://$PWD/tool/launch/$1.html" 2>/dev/null
}
for page in tool/launch/[0-9]*.html; do render "$(basename "$page" .html)" 2540 1520; done
render thumb 512 512
ls -la docs/images/launch/*.png
