#!/bin/bash
# Rebuilds docs/images/social-preview.png, the picture shown when a link to the repository is shared.
# It is drawn from docs/social-preview.html. Needs Google Chrome. Run it only after changing that page,
# the icon, or the README picture it shows; then upload the result under the repository's
# Settings → General → Social preview. GitHub has no other way to set it.
set -euo pipefail
cd "$(dirname "$0")/.."

CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
[ -x "$CHROME" ] || { echo "Google Chrome was not found. Set CHROME to its path." >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# The page is only a picture: Chrome is kept off the network and without extensions while it renders it.
"$CHROME" --headless=new --user-data-dir="$TMP/chrome" --window-size=1280,640 --force-device-scale-factor=1 \
  --hide-scrollbars \
  --disable-extensions --no-first-run --disable-background-networking --disable-sync --disable-component-update \
  --host-resolver-rules="MAP * ~NOTFOUND" \
  --screenshot="$TMP/social.png" "file://$PWD/docs/social-preview.html" >/dev/null 2>&1
[ -s "$TMP/social.png" ] || { echo "Could not draw docs/social-preview.html" >&2; exit 1; }

SIZE="$(sips -g pixelWidth -g pixelHeight "$TMP/social.png" | awk '/pixel/ { printf "%s ", $2 }')"
[ "$SIZE" = "1280 640 " ] || { echo "The picture came out as $SIZE, not 1280 by 640." >&2; exit 1; }

cp "$TMP/social.png" docs/images/social-preview.png
echo "Wrote docs/images/social-preview.png"
