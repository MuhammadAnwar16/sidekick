#!/bin/sh
#   ./install.sh               build, test, connect to Claude Code and Codex (whichever you have) and start
#   ./install.sh --login       also start when you log in
#   ./install.sh --dry-run     only show the settings it would write
#   ./install.sh --uninstall   remove everything it added
set -e
: "${HOME:?HOME is not set}"
# Installed for one person, into their own folders. As root it would land in root's, and leave root-owned files behind.
[ "$(id -u)" != 0 ] || { echo "Run ./install.sh as yourself, without sudo."; exit 1; }
CDPATH= cd -- "$(dirname -- "$0")"
umask 077
SETTINGS="$HOME/.claude/settings.json"; BIN="$HOME/.claude/sidekick/bin"
APP="$HOME/Applications/Sidekick.app"; AGENT="$HOME/Library/LaunchAgents/local.sidekick.app.plist"
# Codex, when you have it: its hooks file gets the same treatment as Claude Code's settings.
CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"; CODEX_HOOKS="$CODEX_DIR/hooks.json"
has_codex() { command -v codex >/dev/null 2>&1 || [ -d "$CODEX_DIR" ]; }
# Claude Code is set up unless this Mac has Codex and no sign of Claude: then its settings are left unmade.
# Asked once, here, because installing creates ~/.claude/sidekick further down.
if command -v claude >/dev/null 2>&1 || [ -e "$SETTINGS" ] || [ -d "$HOME/.claude/projects" ] || [ -d "/Applications/Claude.app" ] || ! has_codex; then CLAUDE=yes; else CLAUDE=""; fi
no_claude() { echo "Claude Code was not found, so only Codex is set up. Run ./install.sh again after installing Claude Code."; }
# Stops every running copy of Sidekick, wherever it was started from: a copy left running would keep the new one
# from starting. A copy is known by its app's own identifier, so another program that happens to be called
# Sidekick is left alone.
stop() {
  launchctl bootout "gui/$(id -u)/local.sidekick.app" 2>/dev/null || true
  for p in $(pgrep -u "$(id -u)" -x Sidekick 2>/dev/null || true); do
    exe="$(lsof -a -p "$p" -d txt -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)"
    case "$exe" in */Contents/MacOS/Sidekick)
      if [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${exe%/MacOS/Sidekick}/Info.plist" 2>/dev/null)" = local.sidekick.app ]; then
        kill "$p" 2>/dev/null || true
      fi ;;
    esac
  done
}
# Both settings files are read through before anything is built, stopped or replaced: one that can't be edited
# stops the install here, with nothing changed.
check() {
  if [ -n "$CLAUDE" ]; then python3 -I scripts/settings.py check "$SETTINGS"; fi
  if has_codex; then python3 -I scripts/settings.py check "$CODEX_HOOKS" --codex; fi
}
NOINT=""
if V="$(claude --version 2>/dev/null)"; then
  python3 -I -c 'import re,sys; m=re.search(r"(\d+)\.(\d+)\.(\d+)",sys.argv[1]); sys.exit(not m or tuple(map(int,m.groups()))<(2,1,335))' "$V" || NOINT=--no-interrupt
fi
case "$1" in
  --dry-run)
    if has_codex; then python3 -I scripts/settings.py add "$CODEX_HOOKS" --codex --dry-run; fi
    if [ -z "$CLAUDE" ]; then no_claude; exit 0; fi
    exec python3 -I scripts/settings.py add "$SETTINGS" --dry-run $NOINT ;;
  --uninstall)
    # Settings first, so Claude never calls a helper that's gone. A file that can't be edited doesn't stop the rest:
    # the app and its files still go, and you are told what is left in that file.
    LEFT=""
    python3 -I scripts/settings.py remove "$SETTINGS" || LEFT="$LEFT $SETTINGS"
    if [ -f "$CODEX_HOOKS" ]; then python3 -I scripts/settings.py remove "$CODEX_HOOKS" --codex || LEFT="$LEFT $CODEX_HOOKS"; fi
    stop; rm -f "$AGENT"; rm -rf "$APP" "$HOME/.claude/sidekick"
    defaults delete local.sidekick.app >/dev/null 2>&1 || true
    echo "Sidekick is removed. This folder is still here, and so are the backups of your settings (…before-sidekick-…)."
    if [ -n "$LEFT" ]; then echo "Could not edit:$LEFT. Take out the entries that mention sidekick-hook by hand."; exit 1; fi
    exit 0 ;;
  ""|--login) ;;
  *) sed -n '2,5p' install.sh; exit 1 ;;
esac
check
./build.sh test
cdhash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
OLD="$(cdhash "$APP" || true)"
stop
mkdir -p "$BIN" "$HOME/Applications"
chmod 700 "$HOME/.claude/sidekick" "$BIN"     # yours alone, also if they were there already
cp build/sidekick-hook "$BIN/sidekick-hook.new"; mv -f "$BIN/sidekick-hook.new" "$BIN/sidekick-hook"
rm -rf "$APP"; ditto build/Sidekick.app "$APP"
# macOS ties the permission to type to one exact build. The old entry would still look switched on
# in System Settings but do nothing, so it's cleared and macOS can ask again.
if [ -n "$OLD" ] && [ "$OLD" != "$(cdhash "$APP")" ]; then
  for p in Accessibility PostEvent; do tccutil reset "$p" local.sidekick.app >/dev/null 2>&1 || true; done
  echo "Updated: if you use typed slash commands, allow Sidekick under Accessibility again."
fi
if [ -n "$CLAUDE" ]; then python3 -I scripts/settings.py add "$SETTINGS" $NOINT; else no_claude; fi
if has_codex; then
  CHANGED="$(python3 -I scripts/settings.py add "$CODEX_HOOKS" --codex)"; echo "$CHANGED"
  case "$CHANGED" in *updated*) echo "Codex runs new hooks only after you approve them: in Codex, type /hooks once and trust Sidekick's." ;; esac
fi
# Codex kept somewhere else than ~/.codex: the app is started without your shell's settings, so it is told here.
if [ -n "$CODEX_HOME" ] && [ "$CODEX_DIR" != "$HOME/.codex" ]; then defaults write local.sidekick.app codexHome -string "$CODEX_DIR"
else defaults delete local.sidekick.app codexHome >/dev/null 2>&1 || true; fi
if [ "$1" = --login ] || [ -f "$AGENT" ]; then
  mkdir -p "$(dirname "$AGENT")"
  # Written by a program that knows the file format, so no character in a folder's name can break it.
  python3 -I -c 'import plistlib, sys
with open(sys.argv[2], "wb") as f: plistlib.dump({"Label": "local.sidekick.app", "ProgramArguments": [sys.argv[1]], "RunAtLoad": True}, f)' \
    "$APP/Contents/MacOS/Sidekick" "$AGENT"
  launchctl bootstrap "gui/$(id -u)" "$AGENT"
else
  open "$APP"
fi
echo "Sidekick $(cat VERSION) is running. Restart Claude and Codex sessions that were already open."
