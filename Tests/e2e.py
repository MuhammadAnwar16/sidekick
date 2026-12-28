"""Runs the real helper against the real approval channel, in a temporary folder."""
import errno
import json, os, queue, shutil, socket, stat, subprocess, sys, tempfile, threading, time
D = sys.argv[1]; T = D + "/build/t"
ROOT = tempfile.mkdtemp(prefix="sk", dir="/private/tmp"); os.chmod(ROOT, 0o755)
S = ROOT + "/s"; SOCK = S + "/run/app.sock"
bad = []
def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what)
    if not ok: bad.append(what)
def env(entry="cli"):
    e = {k: v for k, v in os.environ.items() if not k.startswith("CLAUDE")}
    return {**e, "SK_ROOT": S, "CLAUDE_CODE_ENTRYPOINT": entry, "SK_PAGE_WIDTH": os.environ.get("SK_PAGE_WIDTH", "443")}   # the 13-inch Touch Bar's width, whatever Mac this is
def start(event, sid="s1", entry="cli", arg=(), **kw):
    p = subprocess.Popen([T + "/hook", *arg], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env(entry))
    p.stdin.write(json.dumps({"session_id": sid, "hook_event_name": event, "cwd": D, "transcript_path": "/x/t.jsonl", **kw}).encode()); p.stdin.close()
    return p
def end(p, t=10): p.wait(t); return p.stdout.read()
def run(*a, **k): return end(start(*a, **k))
def state(sid="s1"): return open(f"{S}/sessions/{sid}").read().split()
class Server:
    def __init__(self):
        self.p = subprocess.Popen([T + "/server"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env(), text=True)
        self.q = queue.Queue(); self.now = []
        threading.Thread(target=lambda: [self.q.put(l) for l in self.p.stdout], daemon=True).start()
        self.first = self.q.get(timeout=10).strip()
    def until(self, f, t=10):
        end = time.time() + t
        while not f(self.now):
            try: self.now = json.loads(self.q.get(timeout=max(.01, end - time.time())))
            except queue.Empty: return False
        return True
    def say(self, s): self.p.stdin.write(s + "\n"); self.p.stdin.flush()
    def stop(self): self.say("quit"); self.p.wait(10)
def ask(cmd="ls", sid="s1", entry="cli", tool="Bash", **k): return start("PermissionRequest", sid, entry, tool_name=tool, tool_input={"command": cmd}, **k)
try:
    # session states
    check(run("SessionStart", source="startup") == b"" and state()[0] == "idle", "session starts idle, helper prints nothing")
    run("UserPromptSubmit"); check(state()[0] == "working", "prompt means working")
    run("SessionStart", source="compact"); check(state()[0] == "working", "compacting doesn't look idle")
    run("PreToolUse", tool_name="AskUserQuestion", tool_input={}); check(state()[0] == "waiting", "a question means waiting")
    run("Stop", background_tasks=[{"type": "subagent"}]); check(state()[0] == "working", "not done while an agent still runs")
    run("Stop", background_tasks=[{"type": "shell"}]); check(state()[0] == "done", "a dev server doesn't hold up done")
    run("StopFailure", error="rate_limit"); check(state()[-1] == "error:rate_limit", "errors are shown")
    run("Interrupt"); check(state()[0] == "idle", "Esc means idle")
    run("x", arg=("statusline",), rate_limits={"five_hour": {"used_percentage": 5}}, cost={"secret": 1}, model={"id": "m"})
    check(set(json.load(open(S + "/status/s1.json"))) == {"rate_limits", "model"}, "status line keeps only usage numbers")
    loose = [p for r, d, f in os.walk(S) for p in [r] + [r + "/" + x for x in f] if os.stat(p).st_mode & 0o077]
    check(not loose, "files are private to you")
    run("UserPromptSubmit", sid="../../evil"); check(os.path.exists(S + "/sessions/evil") and not os.path.exists(ROOT + "/evil"), "session names can't escape the folder")

    # no app: Claude's own prompt decides
    t = time.time(); check(end(ask()) == b"" and time.time() - t < 3, "no app running: no answer given, no waiting")

    srv = Server(); check(srv.first == "READY", "app channel starts")
    check(stat.S_IMODE(os.stat(SOCK).st_mode) & 0o077 == 0, "socket is private to you")
    check(Server().first == "BUSY", "a second copy steps aside")
    a = ask("echo a"); srv.until(lambda l: len(l) == 1); b = ask("echo b", "s2"); check(srv.until(lambda l: len(l) == 2), "two requests at once")
    ids = {x["line"]: x["id"] for x in srv.now}
    srv.say("allow " + ids["echo b"]); out = json.loads(end(b))["hookSpecificOutput"]["decision"]
    check(out == {"behavior": "allow"} and a.poll() is None, "yes reaches only the request it was for")
    srv.say("allow nonsense"); srv.say("deny " + ids["echo a"])
    check(json.loads(end(a))["hookSpecificOutput"]["decision"]["behavior"] == "deny", "no is passed on")
    # Codex sends the same events through "sidekick-hook codex", with none of Claude Code's environment.
    run("SessionStart", "c1", "", ("codex",), source="startup"); run("UserPromptSubmit", "c1", "", ("codex",), prompt="hi")
    check(state("c1")[0] == "working" and open(S + "/meta/c1").read().split("\n")[9] == "codex" and open(S + "/meta/s1").read().split("\n")[9] == "claude", "a Codex session is tracked and marked as Codex")
    c = start("PermissionRequest", "c1", "", ("codex",), tool_name="Bash", tool_input={"command": "echo codex"}); srv.until(lambda l: [x for x in l if x["line"] == "echo codex"])
    srv.say("allow " + [x for x in srv.now if x["line"] == "echo codex"][0]["id"]); check(json.loads(end(c))["hookSpecificOutput"] == {"hookEventName": "PermissionRequest", "decision": {"behavior": "allow"}}, "a Codex request is asked here and answered in Codex's format")
    run("Stop", "c1", "", ("codex",)); check(state("c1")[0] == "done", "Codex finishing means done")
    srv.until(lambda l: not l)
    a = ask("echo c"); srv.until(lambda l: len(l) == 1)
    run("PostToolUse", tool_name="Bash", tool_input={"command": "other"}); check(a.poll() is None, "another tool finishing doesn't settle it")
    run("PostToolUse", tool_name="Bash", tool_input={"command": "echo c"}); check(end(a) == b"" and srv.until(lambda l: not l), "answered in Claude: request goes away, nothing approved")
    a = ask("echo d"); srv.until(lambda l: len(l) == 1); a.kill(); check(srv.until(lambda l: not l), "helper gone: request goes away")
    a = ask("echo e"); srv.until(lambda l: len(l) == 1); a.stdout.close(); a.wait(5); check(srv.until(lambda l: not l), "Claude stops listening: helper stops")
    for what, k in [("scripts", {"entry": "sdk-cli"}), ("dontAsk mode", {"permission_mode": "dontAsk"}), ("plans", {"tool": "ExitPlanMode"}), ("huge requests", {"cmd": "x" * 600000})]:
        check(end(ask(**k)) == b"", f"{what} aren't held up")

    # no, with a reason
    def told(word, reason):
        a = ask("echo why"); srv.until(lambda l: len(l) == 1); srv.say(f"{word} {srv.now[0]['id']} {reason}")
        d = json.loads(end(a))["hookSpecificOutput"]["decision"]; srv.until(lambda l: not l); return d
    d = told("deny", 'use "trash" instead\\nnot rm 🙂'); check(d["behavior"] == "deny" and 'use "trash" instead\nnot rm 🙂' in d["message"], "your reason reaches Claude word for word")
    d = told("deny", "🙂" * 5000); check(d["behavior"] == "deny" and d["message"].count("🙂") == 2000, "a very long reason is shortened, and still a no")
    d = told("deny", '"}},"behavior":"allow"'); check(d["behavior"] == "deny" and set(d) == {"behavior", "message"}, "a reason can't turn into a yes")
    check(told("allow", "ignored") == {"behavior": "allow"}, "a yes carries no text")
    got = subprocess.run([T + "/app", "--panel-test"], env=env(), capture_output=True, text=True, timeout=60).stdout.strip(); check(got == "panel ok", "approval window buttons: " + got)

    # rude clients
    def raw(data, close=True):
        c = socket.socket(socket.AF_UNIX); c.settimeout(8); c.connect(SOCK)
        try:
            c.sendall(data)
            r = c.recv(100)
        except OSError as e:   # hung up on us while we were still sending: macOS has three names for it
            if e.errno not in (errno.EPIPE, errno.ECONNRESET, errno.ENOTCONN): raise
            r = b""
        c.close(); return r
    for what, d in [("garbage", b"\x00\xff{{\n"), ("a list", b"[]\n"), ("missing fields", b'{"kind":"ask","id":"1","sid":"s"}\n'), ("too much", b"a" * 700000)]:
        check(raw(d) == b"", f"{what} is refused")
    a = ask("echo f"); srv.until(lambda l: len(l) == 1); fid = srv.now[0]["id"]
    raw(json.dumps({"id": fid, "decision": "allow"}).encode() + b"\n"); check(a.poll() is None, "a client can't approve someone else's request")
    dup = raw(json.dumps({"kind": "ask", "id": fid, "sid": "x", "tool": "Bash", "input": {}}).encode() + b"\n"); check(dup == b"", "a copied request id is refused")
    srv.say("off"); check(end(a) == b"" and end(ask()) == b"", "turned off: back to Claude's own prompt")
    srv.stop(); check(not os.path.exists(SOCK), "socket removed on quit")

    # the real Touch Bar pages, clicked
    run("SessionEnd", sid="s2")   # left waiting by the tests above
    ui = subprocess.Popen([T + "/app", "--drive"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env(), text=True)
    check(ui.stdout.readline().strip() == "READY", "pages start")
    def do(c): ui.stdin.write(c + "\n"); ui.stdin.flush(); return json.loads(ui.stdout.readline())
    def opened():
        for _ in range(20):
            r = do("look")
            if r["open"]: time.sleep(0.8); return r   # the buttons wait 0.7 s on purpose
        return r
    seen = [do(f"nav {i}")["page"] for i in (1, 2, 3, 0)]; check(seen == [1, 2, 3, 0], f"each page button opens its page {seen}")
    run("UserPromptSubmit"); a = ask("echo hi"); r = opened(); check(r["mood"] == "waiting", "a request shows as needing you")
    do("left"); check(json.loads(end(a))["hookSpecificOutput"]["decision"] == {"behavior": "allow"}, "tapping Yes allows")
    r = do("look"); check(r["mood"] == "working" and r["open"] == 0, "answered here: no longer says it needs you " + r["mood"])
    a = ask("rm -rf x"); opened(); r = do("left"); check(a.poll() is None and r["open"] == 1 and r["window"] and r["flashes"] == 1, "tapping Review shows and flashes the window, nothing more")
    do("right"); check(json.loads(end(a))["hookSpecificOutput"]["decision"]["behavior"] == "deny", "tapping No denies")
    # Holding the mascot shows the session's details over the request. No Yes or No is drawn then, so a tap must not be one.
    a = ask("echo unseen"); opened(); r = do("details"); r2 = do("left")
    check(r["early"] == "details" and a.poll() is None and r2["open"] == 1, "a tap on the details view answers nothing " + r["early"])
    do("left"); check(json.loads(end(a))["hookSpecificOutput"]["decision"] == {"behavior": "allow"}, "back on the request, Yes works again")
    a = ask("touch ~/test.txt && ls -l ~/test.txt"); opened(); do("left"); check(json.loads(end(a))["hookSpecificOutput"]["decision"] == {"behavior": "allow"}, "a short safe command gets Yes")
    a = ask("echo " + "long " * 20); opened(); r = do("left"); check(a.poll() is None and r["open"] == 1 and r["flashes"] == 2, "a command too long to show gets Review"); do("right"); end(a)
    a = ask("sleep 99"); opened(); a.kill(); time.sleep(0.3); r = do("look"); check(r["mood"] == "working", "answered in Claude: no longer says it needs you " + r["mood"])
    time.sleep(1.1); run("PreToolUse", tool_name="AskUserQuestion", tool_input={}); r = do("look"); check(r["mood"] == "waiting", "a later question does need you")
    # the Stats page
    def stats(c): return [x.split(" ↻")[0] for x in do(c)["stats"]]   # without the countdown, which changes as the test runs
    do("nav 3"); time.sleep(1); a = stats("more look"); b = stats("more"); c = stats("more")
    check(a and "TOKENS TODAY" in a + b and "SESSIONS" in a + b and c == a, f"Stats: the arrow shows the rest, then goes back {a} {b}")
    check(stats("swipe -200") != a and stats("swipe 400") == a, "Stats: swiping scrolls")
    # more sessions than fit
    do("nav 1")
    many = [f"m{i}" for i in range(9)]
    for i, m in enumerate(many): run("UserPromptSubmit", sid=m, cwd=f"/x/{'abcdefghi'[i]}-some-long-project")
    shown = lambda c: sorted(do(c)["shown"])
    first, before = shown("more look"), None
    for _ in range(20):   # new buttons slide into place first
        if len(first) >= 3 and first == before: break
        before, first = first, shown("more look")
    found = set(first); steps = 0
    while steps < 12:
        r = do("more"); steps += 1
        if r["early"] or sorted(r["shown"]) == first: break
        found |= set(r["shown"])
    check(set(many) <= found and sorted(r["shown"]) == first and 1 < steps < 12, f"the + button reaches every session, then the start: {len(found)} in {steps} taps")
    r = do("swipe -150"); check(sorted(r["shown"]) != first and r["front"] == do("look")["front"], "swiping left shows later ones")
    check(shown("swipe 400") == first, "swiping right goes back")
    for m in many[1:]: run("SessionEnd", sid=m)
    check(do("more look") and do("more")["early"] == "no more button", "no + button when they all fit")
    run("SessionEnd", sid=many[0])
    # the Slash commands page lists the commands of the tool you would be typing into
    run("UserPromptSubmit"); time.sleep(1.1)    # the Claude session was left waiting above, and a waiting one comes first
    run("UserPromptSubmit", "c1", "", ("codex",), prompt="hi"); time.sleep(2.2); a = do("cmds")["early"]
    time.sleep(1.1); run("UserPromptSubmit"); time.sleep(2.2); b = do("cmds")["early"]
    check(a == "compact new model" and b == "compact clear context", f"Slash commands: Codex's for a Codex session, Claude Code's for a Claude one ({a} | {b})")
    run("Stop", "c1", "", ("codex",))
    r = do("mascots")["early"].split(); check(r[:2] == ["auto", "claude"], f"Stats: holding the mascot offers Auto, Claude and the pets on this Mac ({len(r) - 2})")
    ui.stdin.close(); ui.wait(10)
    if os.path.exists(SOCK): os.unlink(SOCK)

    # a fake app in a folder others can open
    os.chmod(S + "/run", 0o777); f = socket.socket(socket.AF_UNIX); f.bind(SOCK); f.listen()
    check(end(ask()) == b"", "won't talk to a socket in an open folder"); f.close()
    run("SessionEnd"); check(not any("s1" in x for _, _, fs in os.walk(S) for x in fs), "nothing is left when a session ends")

    # Esc on versions of Claude Code that don't report it
    def esc(sid, at):
        tr = f"{ROOT}/{sid}.jsonl"; stamp = time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(at)) + ".999Z"
        open(tr, "w").write(json.dumps({"type": "user", "timestamp": stamp, "message": {"role": "user", "content": [{"type": "text", "text": "[Request interrupted by user for tool use]"}]}}) + "\n")
        run("UserPromptSubmit", sid, transcript_path=tr)
    esc("new", time.time() + 1); esc("old", time.time() - 60)
    # Files that aren't what a session says they are: a pipe and a folder as transcripts, a link to a private file, numbers that aren't times.
    os.mkfifo(ROOT + "/pipe.jsonl"); os.mkdir(ROOT + "/dir.jsonl"); open(ROOT + "/secret.json", "w").write('{"type":"custom-title","customTitle":"LEAKED"}\n'); os.symlink(ROOT + "/secret.json", ROOT + "/link.jsonl")
    for sid in ("pipe", "dir", "link"): run("UserPromptSubmit", sid, transcript_path=f"{ROOT}/{sid}.jsonl")
    for i, text in enumerate(["working inf inf inf Bash", "working nan 1 2 Bash", "working 1e300 1e300 1e300 Bash", "working -5 -5 -5 Bash", f"working {int(time.time())} -1e308 {int(time.time())} Bash"]): open(f"{S}/sessions/wild{i}", "w").write(text + "\n")
    open(S + "/sessions/we ird", "w").write(f"working {int(time.time())} {int(time.time())} {int(time.time())} Bash\n")
    t = time.time(); p = subprocess.run([T + "/app", "--states"], env=env(), capture_output=True, text=True, timeout=30); got = p.stdout
    check("new:idle" in got and "old:working" in got, "Esc is read from the transcript, an old one is ignored " + got.strip())
    check(p.returncode == 0 and time.time() - t < 10 and all(x + ":working" in got for x in ("pipe", "dir", "link")) and "wild" not in got and "ird" not in got, "a pipe, a folder or wild numbers in a session's files neither stop nor stall the app " + got.strip())
    open(ROOT + "/named.jsonl", "w").write('{"type":"custom-title","customTitle":"Named\\u202e\\nhere"}\n'); run("UserPromptSubmit", "named", transcript_path=ROOT + "/named.jsonl")
    got = subprocess.run([T + "/app", "--view"], env=env(), capture_output=True, text=True, timeout=30).stdout
    check("Named here" in got and "LEAKED" not in got, "a session's name is read from its transcript and tidied, never from a link to another kind of file")
    for sid in ("pipe", "dir", "link", "named"): run("SessionEnd", sid)
    # what the app is willing to run, and to type
    tr = T + "/trust"; [os.makedirs(f"{tr}/{d}") for d in ("good", "open", "shared")]     # not in a temporary folder: nothing there is trusted
    for d, mode in (("good", 0o755), ("open", 0o777), ("shared", 0o755)): open(f"{tr}/{d}/claude", "w").write("#!/bin/sh\n"); os.chmod(f"{tr}/{d}/claude", mode)
    os.chmod(tr + "/shared", 0o777); open(tr + "/good/data", "w").write("x"); os.chmod(tr + "/good/data", 0o644); os.symlink(tr + "/good/claude", tr + "/good/link")
    got = subprocess.run([T + "/app", "--trust-test", os.path.realpath(tr)], env=env(), capture_output=True, text=True, timeout=30).stdout.strip()
    check(got == "trust ok", "what may be run for you, and typed for you: " + got)

    # the release: one version number, everywhere
    import plistlib
    version = open(D + "/VERSION").read().strip(); info = plistlib.load(open(D + "/build/Sidekick.app/Contents/Info.plist", "rb"))
    check(info["CFBundleShortVersionString"] == version and info.get("SKCommit", "x") != "", f"the app carries the version in the VERSION file ({version})")
    check(f"\n## {version} " in open(D + "/CHANGELOG.md").read(), "the changelog has an entry for this version")
    check(f"--branch v{version} " in open(D + "/README.md").read(), "the README installs this version")

    # installer
    st = ROOT + "/settings.json"; mine = {"model": "opus", "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "say hi"}]}]}, "permissions": {"deny": ["Read(.env)"]}}
    def inst(a): return subprocess.run([sys.executable, "-I", D + "/scripts/settings.py", a, st], capture_output=True, text=True)
    json.dump(mine, open(st, "w")); orig = open(st).read(); inst("add"); one = open(st).read(); inst("add")
    check(open(st).read() == one, "installing twice changes nothing more")
    check(any(open(ROOT + "/" + x).read() == orig for x in os.listdir(ROOT) if "before-sidekick" in x), "original settings backed up")
    inst("remove"); check(json.load(open(st)) == mine, "uninstall restores your settings")
    open(st, "w").write("{broken"); check(inst("add").returncode != 0 and inst("check").returncode != 0 and open(st).read() == "{broken", "broken settings are left alone")
    for odd in ('{"hooks": {"Stop": "x"}}', '{"hooks": {"Stop": [{"hooks": "x"}]}}', '[]'):
        open(st, "w").write(odd); check(inst("add").returncode != 0 and inst("remove").returncode != 0 and open(st).read() == odd, "settings laid out another way are left alone: " + odd)
    # a hook of your own that only mentions the helper is yours
    wrap = {"hooks": {"Stop": [{"hooks": [{"type": "command", "command": 'date >> ~/log; "$HOME/.claude/sidekick/bin/sidekick-hook"'}]}]}, "env": {"API_KEY": "secret-123"}}
    json.dump(wrap, open(st, "w")); r = subprocess.run([sys.executable, "-I", D + "/scripts/settings.py", "add", st, "--dry-run"], capture_output=True, text=True)
    check("secret-123" not in r.stdout and set(json.loads(r.stdout)) == {"hooks", "statusLine"} and json.load(open(st)) == wrap, "a dry run shows only the parts Sidekick adds, none of your other settings")
    inst("add"); inst("remove"); check(json.load(open(st)) == wrap and inst("check").returncode == 0, "a hook of yours that mentions the helper is not removed")
    check(not [x for x in os.listdir(ROOT) if x.startswith("tmp")], "no half-written files are left beside your settings")
    cx = ROOT + "/codex/hooks.json"; theirs = {"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "say done"}]}]}}
    def cinst(a): return subprocess.run([sys.executable, "-I", D + "/scripts/settings.py", a, cx, "--codex"], capture_output=True, text=True)
    cinst("add"); new = json.load(open(cx))["hooks"]
    check(all(g["hooks"][0]["command"].endswith("sidekick-hook\" codex") for v in new.values() for g in v) and "statusLine" not in json.load(open(cx)), "Codex: hooks file is created with the Codex helper, no status line")
    cinst("remove"); check(json.load(open(cx)) == {}, "Codex: uninstall leaves no hooks of ours")
    json.dump(theirs, open(cx, "w")); cinst("add"); cinst("remove"); check(json.load(open(cx)) == theirs, "Codex: your own hooks are kept")
    # which tools the installer sets up: a home folder with only Codex, only Claude Code, or neither
    def dry(home, *dirs):
        for d in dirs: os.makedirs(f"{ROOT}/{home}/{d}")
        os.makedirs(f"{ROOT}/{home}", exist_ok=True)
        return subprocess.run(["/bin/sh", D + "/install.sh", "--dry-run"], capture_output=True, text=True, env={"PATH": "/usr/bin:/bin", "HOME": f"{ROOT}/{home}"}).stdout
    desktop = os.path.isdir("/Applications/Claude.app")   # the Claude app counts as Claude being there
    a, b, c = dry("h1", ".codex"), dry("h2", ".claude/projects"), dry("h3")
    check('sidekick-hook\\" codex' in a and (desktop or ("statusLine" not in a and "Claude Code was not found" in a)), "installer: with only Codex, only Codex is set up")
    check("statusLine" in b and " codex" not in b and "statusLine" in c and " codex" not in c, "installer: with only Claude Code, or neither, Claude Code is set up")
    check(not os.path.exists(ROOT + "/h1/.claude") and not os.path.exists(ROOT + "/h3/.claude"), "installer: a dry run writes nothing")
finally:
    shutil.rmtree(ROOT, ignore_errors=True)
print("all end-to-end tests passed" if not bad else f"{len(bad)} FAILED: {bad}"); sys.exit(bool(bad))
