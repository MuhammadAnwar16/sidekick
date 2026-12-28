"""Adds or removes Sidekick's hooks in Claude Code's settings, or with --codex in Codex's hooks file.
Everything else in the file is kept.
usage: settings.py add|remove <settings.json or hooks.json> [--codex] [--dry-run] [--no-interrupt]"""
import json, os, sys, tempfile, time

CODEX = "--codex" in sys.argv
NAME = "Codex hooks" if CODEX else "Claude Code settings"
HELPER = '"$HOME/.claude/sidekick/bin/sidekick-hook"' + (" codex" if CODEX else "")
EVENTS = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "Notification",
          "PermissionRequest", "Stop", "StopFailure", "Interrupt", "SessionEnd"]
if CODEX: EVENTS = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop", "Interrupt", "SessionEnd"]
TOOL_EVENTS = {"PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest"}

def ours(hook): return isinstance(hook, dict) and "/sidekick/bin/sidekick-hook" in str(hook.get("command", ""))

def remove(s):
    hooks = s.get("hooks", {})
    for ev in list(hooks):
        groups, changed = [], False
        for g in hooks[ev]:
            if isinstance(g, dict) and any(ours(h) for h in g.get("hooks", [])):
                changed = True
                g = {**g, "hooks": [h for h in g["hooks"] if not ours(h)]}
                if not g["hooks"]: continue
            groups.append(g)
        if changed:
            if groups: hooks[ev] = groups
            else: del hooks[ev]
    if "hooks" in s and not hooks: del s["hooks"]
    if ours(s.get("statusLine")): del s["statusLine"]

def add(s):
    remove(s)
    hooks = s.setdefault("hooks", {})
    for ev in EVENTS:
        # Claude Code before 2.1.335 shows a warning at every start about an event it doesn't know.
        if ev == "Interrupt" and "--no-interrupt" in sys.argv: continue
        # Codex allows its SessionEnd and Interrupt hooks 3 seconds at most.
        h = {"type": "command", "command": HELPER, "timeout": 600 if ev == "PermissionRequest" else 3 if CODEX and ev in ("SessionEnd", "Interrupt") else 5}
        hooks.setdefault(ev, []).append({"matcher": "*", "hooks": [h]} if ev in TOOL_EVENTS else {"hooks": [h]})
    if CODEX: return
    if "statusLine" not in s: s["statusLine"] = {"type": "command", "command": HELPER + " statusline"}
    else: print("You already have a status line, so it was left alone. 5-hour usage may not show.")

def main():
    action, path = sys.argv[1:3]
    path = os.path.realpath(path)   # a linked settings file stays linked
    old = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
    try: s = json.loads(old) if old.strip() else {}
    except ValueError as e: sys.exit(f"{path} isn't valid JSON ({e}). Nothing was changed.")
    if not isinstance(s, dict) or not isinstance(s.get("hooks", {}), dict): sys.exit(f"{path} has an unexpected layout. Nothing was changed.")
    before = json.dumps(s)
    {"add": add, "remove": remove}[action](s)
    if json.dumps(s) == before: print(NAME + ": nothing to change."); return
    new = json.dumps(s, indent=2, ensure_ascii=False) + "\n"
    if "--dry-run" in sys.argv: print(new); return
    mode = 0o600
    if old:
        mode = os.stat(path).st_mode & 0o777
        n, stamp = 0, time.strftime("%Y%m%d-%H%M%S")
        while True:   # never writes over an earlier backup
            b = f"{path}.before-sidekick-{stamp}" + (f"-{n}" if n else "")
            try: fd = os.open(b, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600); break
            except FileExistsError: n += 1
        with os.fdopen(fd, "w", encoding="utf-8") as f: f.write(old)
        print("Backup:", b)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
    with os.fdopen(fd, "w", encoding="utf-8") as f: f.write(new); f.flush(); os.fsync(f.fileno())
    os.chmod(tmp, mode); os.replace(tmp, path)
    print(NAME + " updated:", path)

main()
