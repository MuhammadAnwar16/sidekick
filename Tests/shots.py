"""Takes the README's Touch Bar pictures: python3 Tests/shots.py APP HOOK OUT
With --film after OUT it records the moving picture at the top of the README instead (OUT/touchbar.gif).
Everything in them is made up. Needs a Touch Bar, and the installed Sidekick stopped.
The Codex pictures show a Codex pet only if Codex has put its pets on this Mac (in Codex: /pets)."""
import json, os, shutil, subprocess, sys, tempfile, time
APP, HOOK, OUT = map(os.path.abspath, sys.argv[1:4]); FILM = sys.argv[4:] == ["--film"]
R = tempfile.mkdtemp(prefix="sks", dir="/private/tmp"); H, S = R + "/home", R + "/s"
for d in (H + "/.claude/projects/p", S + "/sessions", S + "/meta", S + "/events"): os.makedirs(d, 0o700)
os.makedirs(OUT, exist_ok=True)
PETS = os.path.expanduser("~/.codex/cache/tui-pets")   # the pets are Codex's own files: borrowed for the pictures, never copied
if os.path.isdir(PETS): os.makedirs(H + "/.codex/cache"); os.symlink(PETS, H + "/.codex/cache/tui-pets")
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
def rollout(sid):
    """A Codex session file, with a plan, two limits and a few prompts."""
    d = H + "/.codex/sessions/" + time.strftime("%Y/%m/%d", time.gmtime(now)); os.makedirs(d, exist_ok=True); p = f"{d}/rollout-{sid}.jsonl"
    rows = [{"timestamp": iso(now - 400), "type": "turn_context", "payload": {"model": "gpt-sample"}}]
    rows += [{"timestamp": iso(now - 390 + i), "type": "event_msg", "payload": {"type": "task_started"}} for i in range(7)]
    rows.append({"timestamp": iso(now - 300), "type": "event_msg", "payload": {"type": "token_count", "info": {"total_token_usage": {"total_tokens": 184000},
                 "last_token_usage": {"total_tokens": 61000}, "model_context_window": 258400}, "rate_limits": {"plan_type": "plus",
                 "primary": {"used_percent": 28, "window_minutes": 300, "resets_at": now + 9000}, "secondary": {"used_percent": 41, "window_minutes": 10080, "resets_at": now + 300000}}}})
    open(p, "w").write("".join(json.dumps(r) + "\n" for r in rows)); return p
def stage(*sessions):
    """(name, state, seconds in it, tool), and "codex" as a fifth for a Codex session"""
    t = int(time.time())
    for name, state, ago, tool, *agent in sessions:
        file, who = (rollout(name), "codex") if agent else (transcript(name), "claude")
        open(f"{S}/meta/{name}", "w").write(f"{file}\n/Users/alex/{name}\ncom.apple.Terminal\n\n{name}\nmain\ndeploy release-notes\ncli\n\n{who}\n")
        # Put in place whole, and the old ones taken away after: the app never looks in and finds no session at all.
        open(f"{S}/sessions/.{name}.new", "w").write(f"{state} {t - ago} {t - ago} {t} {tool}\n"); os.replace(f"{S}/sessions/.{name}.new", f"{S}/sessions/{name}")
    for f in os.listdir(S + "/sessions"):
        if f not in [x[0] for x in sessions]: os.unlink(f"{S}/sessions/{f}")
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
    assert os.path.getsize(f"{OUT}/{name}.png") > 6000, f"{name}: the picture is blank. Is the Touch Bar asleep? Touch it and run this again"
    print(name, "|", state)
def ask(command, sid="website", tool="Bash", codex=False):
    p = subprocess.Popen([HOOK] + ["codex"] * codex, stdin=subprocess.PIPE, stdout=subprocess.PIPE, env={**env, "CLAUDE_CODE_ENTRYPOINT": "cli"})
    p.stdin.write(json.dumps({"hook_event_name": "PermissionRequest", "session_id": sid, "tool_name": tool, "tool_input": {"command": command}, "cwd": "/Users/alex/" + sid}).encode()); p.stdin.close(); return p
PATCH = "*** Begin Patch\n*** Update File: src/parser.swift\n@@\n-    return nil\n+    return try parse(line)\n*** End Patch\n"
def film():
    """One round of the Touch Bar at work, recorded twelve times a second: Claude Code, the four pages, then Codex."""
    import threading
    frames, done = [], threading.Event(); os.makedirs(R + "/frames")
    awake = subprocess.Popen(["caffeinate", "-u", "-t", "90"])     # the Touch Bar goes dark when nobody touches the Mac
    def record():
        while not done.is_set():
            t = time.time(); p = f"{R}/frames/{len(frames):04}.png"
            if subprocess.run(["screencapture", "-x", "-b", p]).returncode == 0: frames.append((p, t))
            time.sleep(max(0, 1 / 12 - (time.time() - t)))
    wait = time.sleep
    stage(("website", "idle", 60, "")); do("page 0"); wait(0.6)
    camera = threading.Thread(target=record); camera.start()
    wait(1.4)                                                                                   # Claude Code, ready
    stage(("website", "working", 95, "Edit")); wait(2.6)                                        # working
    a = ask("npm test"); wait(3.0)                                                              # a request, with Yes and No
    stage(("website", "working", 100, "Bash")); a.kill(); a.wait(); wait(1.8)                   # answered: back to work
    t = int(time.time()); open(f"{S}/events/website", "w").write(f"tests {t}\n")
    open(f"{S}/sessions/website", "w").write(f"done {t} {t - 130} {t} \n"); wait(3.4)           # done, tests passed
    stage(("login", "waiting", 42, "Bash"), ("search", "done", 130, ""), ("billing", "working", 300, "Edit"), ("website", "idle", 900, ""))
    wait(1.2); do("page 1"); wait(1.6); do("page 2"); wait(0.6); do("page 3"); wait(1.0)        # one of four needs you: sessions, then slash commands and stats
    stage(("website", "idle", 60, "")); do("page 0")
    codex = lambda state, ago, tool="": stage(("parser", state, ago, tool, "codex"))
    codex("idle", 60); wait(4.2)                                                                # Codex: its pet walks in and waves
    codex("working", 95, "apply_patch"); wait(2.6)
    a = ask(PATCH, "parser", "apply_patch", codex=True); wait(3.0)                              # a request that needs a look first
    codex("working", 100, "Bash"); a.kill(); a.wait(); wait(0.6); do("page 3"); wait(1.2); do("page 0")     # Codex's own limits
    codex("done", 0); wait(3.2)
    done.set(); camera.join(); awake.kill()
    sizes = [os.path.getsize(p) for p, _ in frames]
    assert min(sizes) > 6000, "a frame is blank. Is the Touch Bar asleep? Touch it and run this again"
    times = [t for _, t in frames] + [frames[-1][1] + 1 / 12]
    open(R + "/frames.txt", "w").write("".join(f"{p}\t{max(2, round((times[i + 1] - times[i]) * 100))}\n" for i, (p, _) in enumerate(frames)))
    subprocess.run(["xcrun", "swiftc", "-O", "-o", R + "/gif", os.path.dirname(os.path.abspath(__file__)) + "/gif.swift"], check=True, env={**os.environ})
    print(len(frames), "pictures |", subprocess.run([R + "/gif", OUT + "/touchbar.gif", R + "/frames.txt"], check=True, capture_output=True, text=True).stdout.strip())
try:
    assert app.stdout.readline().strip() == "READY"
    if FILM: film(); raise SystemExit
    shot("status-ready", "page 0")
    stage(("website", "working", 95, "Edit")); shot("status-working", "page 0")
    a = ask("npm test"); shot("status-yes", "page 0", expect="waiting 0 1"); a.kill(); a.wait()
    a = ask("git push --force origin main"); shot("status-review", "page 0", expect="waiting 0 1"); a.kill(); a.wait()
    stage(("website", "done", 2, "")); shot("status-done", "page 0")
    four = [("login", "waiting", 42, "Bash"), ("search", "done", 130, ""), ("billing", "working", 300, "Edit"), ("website", "idle", 900, "")]
    stage(*four); shot("sessions", "page 1"); shot("session-details", "hold billing")
    stage(*four, *[(n, "working", 60, "Read") for n in ("api-docs", "mobile-app", "data-import", "newsletter")]); do("page 0"); shot("sessions-more", "page 1")
    stage(("website", "working", 95, "Edit")); shot("commands", "page 2"); shot("stats", "page 3"); shot("stats-more", "end")
    codex = lambda state, ago, tool="": stage(("parser", state, ago, tool, "codex"))
    codex("idle", 60); do("look"); do("look"); shot("codex-ready", "page 0")   # after it has walked in and waved
    codex("working", 95, "apply_patch"); shot("codex-working", "page 0"); do("page 3"); shot("codex-stats", "page 3"); shot("codex-stats-more", "end"); shot("codex-commands", "page 2"); do("mascots"); shot("mascot-picker", "mascots")
    a = ask(PATCH, "parser", "apply_patch", codex=True); shot("codex-request", "page 0", expect="waiting 0 1"); a.kill(); a.wait()
    codex("done", 2); shot("codex-done", "page 0")
    stage(("api", "working", 300, "Bash", "codex"), ("cli", "done", 130, "", "codex"), ("website", "idle", 900, "")); do("page 0"); shot("codex-sessions", "page 1")
finally:
    app.stdin.close()
    try: app.wait(5)
    except subprocess.TimeoutExpired: app.kill()
    shutil.rmtree(R)
