# Sidekick

A little Claude on your MacBook's Touch Bar. It shows what every Claude Code session is doing, and lets you answer permission requests with a tap.

<img width="1004" alt="The whole Touch Bar: Sidekick's mascot, four session buttons and four page buttons, next to the usual brightness and volume controls" src="docs/images/touchbar.png" />

It works with Claude Code in Terminal, VS Code and the Claude app. On a Mac without a Touch Bar, the same pages appear at the top of the screen.

> **A personal project, shared as it is.** It has only been tested on one Mac: a 13-inch M1 MacBook Pro with macOS 27. It can answer permission requests for Claude Code, so look through the code before you rely on it. There is no guarantee, and support may be slow or missing.

**Contents:** [Pages](#the-four-pages) · [Permission requests](#permission-requests) · [Install](#install) · [Everyday use](#everyday-use) · [Options](#options) · [Update](#update) · [Uninstall](#uninstall) · [Privacy](#privacy-and-security) · [Known limits](#known-limits) · [Contributing](#contributing)

## The four pages

The four buttons on the right switch pages: the mascot (Status), cards (Sessions), **/** (Slash commands) and bars (Stats).

### Status

What Claude is doing right now, in words. The mascot acts it out.

**Ready**

<img width="1004" alt="Status page: Ready, waiting for your prompt" src="docs/images/status-ready.png" />

**Working**

<img width="1004" alt="Status page: a spinner word, editing files, 1 minute 37 seconds" src="docs/images/status-working.png" />

**Needs you**

<img width="1004" alt="Status page: Run this command? npm test, with Yes and No buttons" src="docs/images/status-yes.png" />

**Done**

<img width="1004" alt="Status page: Done, all finished, with confetti" src="docs/images/status-done.png" />

Tap the page to jump to the session. Hold it to see the model, context and plan limits.

### Sessions

One button per session, with the one that needs you first.

<img width="1004" alt="Sessions page: login is asking for permission, search has finished, billing is working, website is idle" src="docs/images/sessions.png" />

| Button | Means |
|---|---|
| Orange, **?** | Asking for permission, and for how long |
| Green, **✓** | Finished. It turns grey once you've tapped it |
| Spinner | Working |
| Grey ring | Idle |

- **Tap** a button to jump to that session: its Terminal tab or its chat in the Claude app. For VS Code and other apps, the app comes to the front.
- **Hold** a button to see its details.

<img width="1004" alt="Details of the billing session: model and effort, context used, 5-hour limit" src="docs/images/session-details.png" />

When they don't all fit, tap **+N ›** or swipe to see the rest.

<img width="1004" alt="Sessions page with more sessions than fit, and a button showing how many are hidden" src="docs/images/sessions-more.png" />

### Slash commands

<img width="1004" alt="Slash commands page: compact, clear, context, usage, model, rewind" src="docs/images/commands.png" />

Claude Code's own commands, plus the ones from your project, your `~/.claude` folder and your plugins. A tap brings Claude to the front and copies the command, so you can paste it with **⌘V**. Sidekick can also [type it for you](#typing-slash-commands). Either way, you press Return.

### Stats

<img width="1004" alt="Stats page: account, 5-hour limit and weekly limit with reset times, context" src="docs/images/stats.png" />

Tap **›** or swipe for the rest.

<img width="1004" alt="Stats page, scrolled: context, tokens today, prompts and sessions" src="docs/images/stats-more.png" />

| Number | What it covers |
|---|---|
| 5 hours, week | Your whole Claude account, with the time until each limit resets |
| Context | How full the current session is |
| Tokens today | New text on this Mac, not the conversation Claude re-reads at every step |
| Prompts, sessions | This Mac, since midnight |

## Permission requests

Short commands with no known risk can be answered right on the Touch Bar:

| Button | What it does |
|---|---|
| **Yes** | Allows this one request |
| **Review** | Appears instead of Yes when a command is risky or too long to show. Opens the window below |
| **No** | Denies it |

<img width="1004" alt="Status page: git push --force origin main, with Review and No buttons" src="docs/images/status-review.png" />

The window on your screen shows everything that would run, with a warning if it looks risky. Risky requests need two clicks to allow.

<img width="520" alt="Approval window: the full command, the warning Rewrites or deletes remote git history, and the buttons Open session, Deny with reason, Deny and Allow once" src="docs/images/approval-window.png" />

**Deny with reason…** tells Claude what to do instead. Type the note, or click **Speak** and say it. Speaking only fills in the box: check the words, then send.

<img width="520" alt="Approval window with a note being spoken, and the buttons Back, Stop and Deny and send" src="docs/images/deny-with-note.png" />

Good to know:

- Claude's own prompt stays open too. Whichever you answer first counts.
- Nothing is approved without your click. If Sidekick is closed or fails, Claude's own prompt is used.
- It only allows once, and never adds permanent permissions.
- The warnings catch common cases, not every harmful command. Read it before you allow it.
- Questions and plans are left to Claude's own window.

Prefer only Claude's own prompt on screen? Untick **Approvals → Show the approval window** in the menu bar icon. The Touch Bar buttons keep working.

## Install

You need macOS 12 or later, Claude Code, and Apple's Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/MuhammadAnwar16/sidekick.git ~/sidekick
cd ~/sidekick
./install.sh --dry-run   # optional: shows the settings it would write
./install.sh --login     # builds, tests, installs, and starts now and at every login
```

Then restart any Claude sessions that were already open.

The installer adds Sidekick's hooks and status line to `~/.claude/settings.json`, and saves a backup next to it first.

### What macOS may ask

| Permission | Needed for |
|---|---|
| Control Terminal | Opening the right Terminal tab |
| Accessibility | Typing slash commands, if you turn that on |
| Microphone and speech recognition | Speaking a note |

You can say no to any of them. The rest keeps working.

### Typing slash commands

1. In the menu bar icon, tick **Slash commands → Type them for me**.
2. Allow Sidekick in **System Settings → Privacy & Security → Accessibility**.
3. If it still copies instead of typing, quit Sidekick and open it again.

## Everyday use

- **Quit:** menu bar icon → **Quit Sidekick**
- **Open it again:** `open ~/Applications/Sidekick.app`
- **Hide or show the bar:** menu bar icon → **Hide Sidekick** or **Show Sidekick**
- **See an animation:** menu bar icon → **Preview animation**

The bar hides itself when Claude isn't running, and while you take a screenshot.

## Options

All in the menu bar icon:

| Menu | What you can change |
|---|---|
| **Approvals** | Answer requests here, show the approval window |
| **Display** | Touch Bar or top of screen, keep showing, 5-hour usage in the menu bar, keep plan limits up to date, simpler animation to save battery |
| **Sounds** | When Claude needs you, finishes, or passes 80% and 95% of the 5-hour limit. Quiet at night |
| **Slash commands** | Type them instead of copying |

## Update

Sidekick never updates itself. To get the latest version:

```bash
cd ~/sidekick && git pull && ./install.sh --login
```

macOS treats each new build as a different app, so it may ask for its permissions again. Also run `./install.sh` after updating Claude Code in Terminal.

## Uninstall

```bash
cd ~/sidekick && ./install.sh --uninstall
```

That removes the app, its files, its hooks and its status line. Your other Claude settings stay. The folder stays too, so delete it yourself if you don't need it.

## Privacy and security

- **No network code.** To keep your plan limits current, Sidekick runs Claude Code's own `/usage`, which uses no tokens. Turn that off under **Display**.
- **Your voice stays on your Mac.** Speech is recognised offline or not at all, and no audio is saved. The microphone turns off when you stop, pause, type, send or go back, and after a minute at most.
- **Private files.** Only your account can open `~/.claude/sidekick`.
- **No surprises in commands.** Hidden characters are shown as codes such as ⟨U+202E⟩.
- **What it can't do:** protect you from other software already running under your account.

## Known limits

- In VS Code it brings the app forward, not the exact chat.
- The spinner word ("Finagling…") is Sidekick's own. Claude doesn't share the one on its screen.
- Spoken notes work in your Mac's language if macOS can recognise it offline, otherwise in US English.

## Contributing

Bug reports, ideas, code and tests on other Macs are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to set up, test and send a change.

```bash
./build.sh test   # builds and runs every test
```

`Tests/shots.py` takes the Touch Bar pictures on this page, using made-up sessions.

## Credits

Sidekick is built on two MIT-licensed projects. About two thirds of its code matches theirs:

- **[Touchbar Claude](https://github.com/nokzon/touchbar-claude)** by [Janelle Tan](https://github.com/nokzon): the mascot and its original animations, the session buttons, the session details and the Touch Bar foundation.
- **[Claude Buddy](https://github.com/SyedAliAsghar-512/claude-buddy)** by [Syed Ali Asghar](https://github.com/SyedAliAsghar-512) and contributors, itself built on Touchbar Claude: more animations, the top-of-screen view, the slash commands page, Claude app support, most of the Stats page and the app icon.

New in Sidekick: answering permission requests, the approval window and its warnings, notes and voice when you deny, the compiled helper, the **+N** button, current plan limits, and the tests.

## License

[MIT](LICENSE). Copyright (c) 2026 Janelle Tan. If you share or build on this, keep that notice.

Not made, endorsed or supported by Anthropic. Claude is Anthropic's name and character.
