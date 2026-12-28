#!/bin/sh
#   ./install.sh               build, test, connect to Claude Code and start
#   ./install.sh --login       also start when you log in
#   ./install.sh --dry-run     only show the settings it would write
#   ./install.sh --uninstall   remove everything it added
set -e
cd "$(dirname "$0")"
umask 077
SETTINGS="$HOME/.claude/settings.json"; BIN="$HOME/.claude/sidekick/bin"
APP="$HOME/Applications/Sidekick.app"; AGENT="$HOME/Library/LaunchAgents/local.sidekick.app.plist"
# Codex, when you have it: its hooks file gets the same treatment as Claude Code's settings.
CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"; CODEX_HOOKS="$CODEX_DIR/hooks.json"
has_codex() { command -v codex >/dev/null 2>&1 || [ -d "$CODEX_DIR" ]; }
stop() { launchctl bootout "gui/$(id -u)/local.sidekick.app" 2>/dev/null || true; pkill -x Sidekick 2>/dev/null || true; }
NOINT=""
if V="$(claude --version 2>/dev/null)"; then
  python3 -I -c 'import re,sys; m=re.search(r"(\d+)\.(\d+)\.(\d+)",sys.argv[1]); sys.exit(not m or tuple(map(int,m.groups()))<(2,1,335))' "$V" || NOINT=--no-interrupt
fi
case "$1" in
  --dry-run)
    if has_codex; then python3 -I scripts/settings.py add "$CODEX_HOOKS" --codex --dry-run; fi
    exec python3 -I scripts/settings.py add "$SETTINGS" --dry-run $NOINT ;;
  --uninstall)
    python3 -I scripts/settings.py remove "$SETTINGS"   # first, so Claude never calls a helper that's gone
    if [ -f "$CODEX_HOOKS" ]; then python3 -I scripts/settings.py remove "$CODEX_HOOKS" --codex; fi
    stop; rm -f "$AGENT"; rm -rf "$APP" "$HOME/.claude/sidekick"
    echo "Sidekick is removed. This folder is still here."; exit 0 ;;
  ""|--login) ;;
  *) sed -n '2,5p' "$0"; exit 1 ;;
esac
./build.sh test
cdhash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
OLD="$(cdhash "$APP" || true)"
stop
mkdir -p "$BIN" "$HOME/Applications"
cp build/sidekick-hook "$BIN/sidekick-hook.new"; mv -f "$BIN/sidekick-hook.new" "$BIN/sidekick-hook"
rm -rf "$APP"; ditto build/Sidekick.app "$APP"
# macOS ties the permission to type to one exact build. The old entry would still look switched on
# in System Settings but do nothing, so it's cleared and macOS can ask again.
if [ -n "$OLD" ] && [ "$OLD" != "$(cdhash "$APP")" ]; then
  for p in Accessibility PostEvent; do tccutil reset "$p" local.sidekick.app >/dev/null 2>&1 || true; done
  echo "Updated: if you use typed slash commands, allow Sidekick under Accessibility again."
fi
python3 -I scripts/settings.py add "$SETTINGS" $NOINT
if has_codex; then
  CHANGED="$(python3 -I scripts/settings.py add "$CODEX_HOOKS" --codex)"; echo "$CHANGED"
  case "$CHANGED" in *updated*) echo "Codex runs new hooks only after you approve them: in Codex, type /hooks once and trust Sidekick's." ;; esac
fi
if [ "$1" = --login ] || [ -f "$AGENT" ]; then
  mkdir -p "$(dirname "$AGENT")"
  cat > "$AGENT" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.sidekick.app</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/Sidekick</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
P
  launchctl bootstrap "gui/$(id -u)" "$AGENT"
else
  open "$APP"
fi
echo "Sidekick is running. Restart Claude sessions that were already open."
