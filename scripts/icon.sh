#!/bin/bash
# Rebuilds App/AppIcon.icns from the two drawings next to it.
# AppIcon.svg is the icon; AppIcon-small.svg is a bolder cut for 16 and 32 pixels.
# Needs Google Chrome to turn the drawings into pictures. Run it only after changing a drawing.
set -euo pipefail
cd "$(dirname "$0")/.."

CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
[ -x "$CHROME" ] || { echo "Google Chrome was not found. Set CHROME to its path." >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SET="$TMP/AppIcon.iconset"
mkdir "$SET"

for name in AppIcon AppIcon-small; do
  # A drawing is only a picture: Chrome is kept off the network and without extensions while it renders one.
  "$CHROME" --headless=new --user-data-dir="$TMP/chrome" --window-size=1024,1024 \
    --default-background-color=00000000 --hide-scrollbars \
    --disable-extensions --no-first-run --disable-background-networking --disable-sync --disable-component-update \
    --host-resolver-rules="MAP * ~NOTFOUND" \
    --screenshot="$TMP/$name.png" "file://$PWD/App/$name.svg" >/dev/null 2>&1
  [ -s "$TMP/$name.png" ] || { echo "Could not draw App/$name.svg" >&2; exit 1; }
done

size() { sips -z "$2" "$2" "$TMP/$1.png" --out "$SET/$3" >/dev/null; }
size AppIcon-small 16   icon_16x16.png
size AppIcon-small 32   icon_16x16@2x.png
size AppIcon-small 32   icon_32x32.png
size AppIcon       64   icon_32x32@2x.png
size AppIcon       128  icon_128x128.png
size AppIcon       256  icon_128x128@2x.png
size AppIcon       256  icon_256x256.png
size AppIcon       512  icon_256x256@2x.png
size AppIcon       512  icon_512x512.png
cp "$TMP/AppIcon.png" "$SET/icon_512x512@2x.png"

iconutil -c icns "$SET" -o App/AppIcon.icns
echo "Wrote App/AppIcon.icns"
