# Changelog

What changed in each release of Sidekick, newest first. Version numbers follow [Semantic Versioning](https://semver.org): while the first number is 0, any release may change how things work.

## 0.1.0 (2026-12-28)

The first release. Sidekick puts Claude Code and Codex on the MacBook's Touch Bar, or at the top of the screen on a Mac without one.

### The four pages

- **Status:** what the session in front is doing: ready, working, waiting for you, or done.
- **Sessions:** a button for every open session. A tap brings its window forward, and holding the mascot shows a session's model, context and limits.
- **Slash commands:** the commands of the tool you are in, yours included for Claude Code. A tap copies one, or types it if you allow that.
- **Stats:** plan limits, context, and today's tokens, prompts and sessions, for the tool you are using.

### Permission requests

- A request shows on the Touch Bar with **Yes** and **No**. Nothing is ever approved without your tap or click, and never permanently.
- A request that is risky, long, or has hidden or misleading text gets **Review** instead of **Yes**. Review opens a window that shows all of it, with a warning that says why.
- In that window a risky request takes two clicks, and **No** can carry a note, typed or spoken, telling the tool what to do instead.
- If Sidekick is closed, busy or unsure, it steps aside and the tool's own prompt asks you as usual.

### Claude Code and Codex

- Claude Code works in Terminal, VS Code and the Claude app.
- Codex works in a terminal: sessions, permission requests, plan limits and its built-in slash commands.
- With both open, the bar follows the tool whose window is in front.

### Mascots

- Claude Code sessions get Sidekick's own mascot. Codex sessions get your Codex pet, the one chosen with `/pets`.
- Hold the mascot on the Stats page to choose another, or pick one under **Display → Mascot** in the menu.

### Built to be trusted

- No network code: no analytics, no update checks, no downloads. Spoken notes are recognised on the Mac.
- No dependencies. It is built on your Mac from the code you can read.
- Files from sessions, projects and pet packs are read with size limits and checked before use.
- The installer changes only Sidekick's own entries in your Claude and Codex settings, after saving a backup, and `./install.sh --uninstall` takes them out again.
- [SECURITY.md](SECURITY.md) lists what Sidekick promises and how to report a problem privately.

### Good to know

- Sidekick has been used by hand on one Mac: a 13-inch M1 MacBook Pro with macOS 27. Its tests also pass on GitHub's Macs with macOS 15 and 26, on Apple silicon and Intel, which have no Touch Bar.
- There is no download yet. You build it with `./install.sh`, which needs Apple's Command Line Tools.
- The README lists the [known limits](README.md#known-limits).
