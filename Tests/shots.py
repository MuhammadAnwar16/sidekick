"""Takes the README's Touch Bar pictures: python3 Tests/shots.py APP HOOK OUT
Everything in them is made up. Needs a Touch Bar, and the installed Sidekick stopped."""
import json, os, shutil, subprocess, sys, tempfile, time
APP, HOOK, OUT = map(os.path.abspath, sys.argv[1:4])
R = tempfile.mkdtemp(prefix="sks", dir="/private/tmp"); H, S = R + "/home", R + "/s"
for d in (H + "/.claude/projects/p", S + "/sessions", S + "/meta"): os.makedirs(d, 0o700)
os.makedirs(OUT, exist_ok=True)
now = time.time(); iso = lambda t: time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(t))
json.dump({"oauthAccount": {"accountUuid": "sample", "displayName": "Alex", "organizationType": "claude_max"},
           "cachedUsageUtilization": {"fetchedAtMs": now * 1000, "accountUuid": "sample", "utilization": {
               "five_hour": {"utilization": 34, "resets_at": iso(now + 8000).replace(".000Z", "+00:00")},
               "seven_day": {"utilization": 52, "resets_at": iso(now + 260000).replace(".000Z", "+00:00")}}}}, open(H + "/.claude.json", "w"))
def transcript(sid):
    p = f"{H}/.claude/projects/p/{sid}.jsonl"; rows = []
    for i in range(6):
        rows.append({"type": "user", "uuid": f"{sid}{i}", "sessionId": sid, "timestamp": iso(now - 60), "message": {"role": "user", "content": "hi"}})
        rows.append({"type": "assistant", "sessionId": sid, "effort": "medium", "timestamp": iso(now - 50), "message": {"id": f"{sid}m{i}", "model": "claude-opus-5-5",
                     "usage": {"input_tokens": 900, "output_tokens": 2400, "cache_creation_input_tokens": 21000, "cache_read_input_tokens": 150000}}})
    open(p, "w").write("".join(json.dumps(r) + "\n" for r in rows)); return p
def stage(*sessions):
    """(name, state, seconds in it, tool)"""
    for f in os.listdir(S + "/sessions"): os.unlink(f"{S}/sessions/{f}")
    t = int(time.time())
    for name, state, ago, tool in sessions:
        open(f"{S}/meta/{name}", "w").write(f"{transcript(name)}\n/Users/alex/{name}\ncom.apple.Terminal\n\n{name}\nmain\ndeploy release-notes\ncli\n")
        open(f"{S}/sessions/{name}", "w").write(f"{state} {t - ago} {t - ago} {t} {tool}\n")
env = {"PATH": "/usr/bin:/bin", "HOME": H, "CFFIXED_USER_HOME": H, "CLAUDE_CONFIG_DIR": H, "SK_ROOT": S, "TMPDIR": R, "USER": "alex"}
off = [x for k in ("soundWaiting", "soundDone", "soundUsage", "freshUsage", "approvalWindow", "nightMode", "onlyWithClaude") for x in ("-" + k, "<false/>")]
stage(("website", "idle", 60, ""))
app = subprocess.Popen([APP, "--shots"] + off, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
def do(c): app.stdin.write(c + "\n"); app.stdin.flush(); return app.stdout.readline().strip()
def shot(name, command, full=False, expect=None):
    do("look"); state = do(command)
    assert expect is None or state == expect, f"{name}: {state}, not {expect}"; raw = R + "/raw.png"
    subprocess.run(["screencapture", "-x", "-b", raw], check=True)
    if full: shutil.copy(raw, f"{OUT}/{name}.png")
    else:   # only Sidekick's part of a 13-inch Touch Bar
        subprocess.run(["sips", "-c", "60", "1150", "--cropOffset", "0", "126", raw, "--out", f"{OUT}/{name}.png"], check=True, capture_output=True)
    print(name, "|", state)
def ask(command):
    p = subprocess.Popen([HOOK], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env={**env, "CLAUDE_CODE_ENTRYPOINT": "cli"})
    p.stdin.write(json.dumps({"hook_event_name": "PermissionRequest", "session_id": "website", "tool_name": "Bash", "tool_input": {"command": command}, "cwd": "/Users/alex/website"}).encode()); p.stdin.close(); return p
try:
    assert app.stdout.readline().strip() == "READY"
    shot("status-ready", "page 0")
    stage(("website", "working", 95, "Edit")); shot("status-working", "page 0")
    a = ask("npm test"); shot("status-yes", "page 0", expect="waiting 0 1"); a.kill(); a.wait()
    a = ask("git push --force origin main"); shot("status-review", "page 0", expect="waiting 0 1"); a.kill(); a.wait()
    stage(("website", "done", 2, "")); shot("status-done", "page 0")
    four = [("login", "waiting", 42, "Bash"), ("search", "done", 130, ""), ("billing", "working", 300, "Edit"), ("website", "idle", 900, "")]
    stage(*four); shot("sessions", "page 1"); shot("touchbar", "page 1", full=True); shot("session-details", "hold billing")
    stage(*four, *[(n, "working", 60, "Read") for n in ("api-docs", "mobile-app", "data-import", "newsletter")]); do("page 0"); shot("sessions-more", "page 1")
    stage(("website", "working", 95, "Edit")); shot("commands", "page 2"); shot("stats", "page 3"); shot("stats-more", "end")
finally:
    app.stdin.close()
    try: app.wait(5)
    except subprocess.TimeoutExpired: app.kill()
    shutil.rmtree(R)
