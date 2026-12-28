#!/bin/sh
# Builds build/Sidekick.app and the hook helper. Downloads nothing. "./build.sh test" also runs every test.
set -e
cd "$(dirname "$0")"
OUT=build; APP="$OUT/Sidekick.app"
TARGET="$(uname -m)-apple-macos12.0"   # named explicitly, or the tools may build for a newer macOS than this Mac runs
rm -rf "$OUT"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
sc() { xcrun swiftc -swift-version 5 -target "$TARGET" "$@"; }
PIDS=""
sc -O -o "$OUT/sidekick-hook" Shared/*.swift Helper/main.swift & PIDS="$PIDS $!"
sc -O -o "$APP/Contents/MacOS/Sidekick" Shared/*.swift App/*.swift -framework Cocoa & PIDS="$PIDS $!"
if [ "$1" = test ]; then
  mkdir -p "$OUT/t"
  sc -D SK_TESTING -o "$OUT/t/hook" Shared/*.swift Helper/main.swift & PIDS="$PIDS $!"
  sc -D SK_TESTING -o "$OUT/t/unit" Shared/*.swift Tests/unit/main.swift & PIDS="$PIDS $!"
  sc -D SK_TESTING -o "$OUT/t/server" Shared/*.swift App/Approvals.swift Tests/server/main.swift & PIDS="$PIDS $!"
  sc -D SK_TESTING -o "$OUT/t/app" Shared/*.swift App/*.swift Tests/Snapshot.swift -framework Cocoa & PIDS="$PIDS $!"
fi
FAILED=0; for p in $PIDS; do wait "$p" || FAILED=1; done
[ "$FAILED" = 0 ] || { echo "Build failed."; exit 1; }
cp App/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Sidekick</string>
  <key>CFBundleIdentifier</key><string>local.sidekick.app</string>
  <key>CFBundleExecutable</key><string>Sidekick</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>NSAppleEventsUsageDescription</key><string>To bring the Terminal tab of a Claude session to the front when you tap it.</string>
  <key>NSMicrophoneUsageDescription</key><string>To let you speak a note when you deny a request. Only while you have Speak turned on.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>To turn your spoken note into text. It happens on this Mac; nothing is sent to Apple.</string>
</dict></plist>
P
# The version comes from the VERSION file. A build that isn't exactly that release also notes its commit,
# so the menu can show which code is running and a bug report can name it.
VERSION="$(cat VERSION)"
case "$VERSION" in ''|*[!0-9.]*) echo "VERSION must be a number like 0.1.0."; exit 1 ;; esac
COMMIT=""
if [ "$(git rev-parse --show-toplevel 2>/dev/null)" = "$PWD" ]; then
  [ "$(git describe --tags --exact-match HEAD 2>/dev/null)" = "v$VERSION" ] || COMMIT="$(git rev-parse --short HEAD 2>/dev/null || true)"
  [ -z "$(git status --porcelain 2>/dev/null)" ] || COMMIT="${COMMIT:+$COMMIT+}changes"
fi
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $VERSION" -c "Add :CFBundleVersion string $VERSION" "$APP/Contents/Info.plist"
[ -z "$COMMIT" ] || /usr/libexec/PlistBuddy -c "Add :SKCommit string $COMMIT" "$APP/Contents/Info.plist"
cat > "$OUT/entitlements.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.automation.apple-events</key><true/><key>com.apple.security.device.audio-input</key><true/></dict></plist>
P
# Hardened runtime: other programs can't load their code into the app.
codesign --force --options runtime --sign - "$OUT/sidekick-hook"
codesign --force --options runtime --entitlements "$OUT/entitlements.plist" --sign - "$APP"
echo "Built $APP"
if [ "$1" = test ]; then "$OUT/t/unit"; python3 -I Tests/e2e.py "$PWD"; fi
