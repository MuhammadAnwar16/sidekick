<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Sidekick's icon: a dark Touch Bar with two eyes and a small green light" />
</p>

<h1 align="center">Sidekick</h1>

<p align="center">
  Claude Code and Codex on your MacBook's Touch Bar.<br />
  See what every session is doing, and answer permission requests with a tap.
</p>

<p align="center">
  <a href="https://github.com/anwarshah16/sidekick/actions/workflows/tests.yml"><img alt="Tests on GitHub" src="https://img.shields.io/github/actions/workflow/status/anwarshah16/sidekick/tests.yml?branch=main&amp;label=tests" /></a>
  <a href="https://github.com/anwarshah16/sidekick/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/anwarshah16/sidekick?label=release&amp;color=2b2b2d" /></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-2b2b2d" /></a>
  <img alt="macOS 12 or later" src="https://img.shields.io/badge/macOS-12%2B-2b2b2d" />
  <img alt="Written in Swift" src="https://img.shields.io/badge/Swift-5-2b2b2d" />
  <img alt="No dependencies" src="https://img.shields.io/badge/dependencies-none-2b2b2d" />
</p>

<img width="1004" alt="The Touch Bar at work. Claude Code: ready, editing files, asking to run npm test with Yes and No buttons, then done with tests passed. The Sessions, Slash commands and Stats pages. Then Codex: its pet walks in and waves, works, asks to change a file with Review and No buttons, shows Codex's plan limits, and finishes." src="docs/images/touchbar.gif" />

Sidekick sits on the Touch Bar while you work with a coding agent. It works with Claude Code in Terminal, VS Code and the Claude app, and with Codex in a terminal. On a Mac without a Touch Bar, the same pages appear at the top of the screen.

- **See every session at a glance:** ready, working, waiting for you, or done.
- **Answer permission requests with a tap.** Risky ones open a window that shows everything first.
- **Keep an eye on your plan:** limits, context and today's tokens, for the tool you are using.
- **Stays on your Mac:** no network code, no dependencies, and nothing is approved without your click.

| | Claude Code | Codex |
|---|---|---|
| Status and sessions | Yes | Yes |
| Permission requests on the Touch Bar | Yes | Yes |
| Approval window with warnings | Yes | Yes |
| Plan limits, context and tokens | Yes | Yes |
| Slash commands page | Yes | Yes, its built-in commands |
| Mascot | Sidekick's own | [Your Codex pet](#mascots) |
| Tried in | Terminal, VS Code, the Claude app | Terminal |

> **A personal project, shared as it is.** It has only been used by hand on one Mac: a 13-inch M1 MacBook Pro with macOS 27. GitHub's Macs build it and run its tests on macOS 15 and 26, on Apple silicon and Intel, but they have no Touch Bar. It can answer permission requests for Claude Code and Codex, so look through the code before you rely on it. There is no guarantee, and support may be slow or missing.

**Contents:** [Pages](#the-four-pages) · [Permission requests](#permission-requests) · [Codex](#codex) · [Mascots](#mascots) · [Install](#install) · [Everyday use](#everyday-use) · [Options](#options) · [Update](#update) · [Uninstall](#uninstall) · [Privacy](#privacy-and-security) · [Known limits](#known-limits) · [Roadmap](#roadmap) · [Contributing](#contributing) · [Credits](#credits)

## The four pages

The four buttons on the right switch pages: Sidekick's mark (Status), cards (Sessions), **/** (Slash commands) and bars (Stats).

### Status

What the session is doing right now, in words. The mascot acts it out.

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

In a Codex session the page lists Codex's commands instead, and changes with you when you go from one tool's window to the other's.

<img width="1004" alt="Slash commands page for a Codex session: compact, new, model, status, diff, review" src="docs/images/codex-commands.png" />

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

The window on your screen shows everything that would run, with a warning if it looks risky. Risky requests need two clicks to allow, and so do ones too long to fit in the box: those tell you to scroll first. Sidekick's own headings, such as **New contents:**, are drawn in colour, so text inside a request can't pass itself off as one.

<img width="520" alt="Approval window: the full command, the warning Rewrites or deletes remote git history, and the buttons Open session, Deny with reason, Deny and Allow once" src="docs/images/approval-window.png" />

**Deny with reason…** tells Claude what to do instead. Type the note, or click **Speak** and say it. Speaking only fills in the box: check the words, then send.

<img width="520" alt="Approval window with a note being spoken, and the buttons Back, Stop and Deny and send" src="docs/images/deny-with-note.png" />

Good to know:

- Claude's own prompt stays open too. Whichever you answer first counts.
- Nothing is approved without your click. If Sidekick is closed or fails, Claude's own prompt is used.
- It only allows once, and never adds permanent permissions.
- The warnings catch common cases, not every harmful command. Read it before you allow it.
- A command too long to check says so in its warning, instead of looking safe.
- Questions and plans are left to Claude's own window.

Prefer only Claude's own prompt on screen? Untick **Approvals → Show the approval window** in the menu bar icon. The Touch Bar buttons keep working.

## Codex

Sidekick also follows [Codex](https://github.com/openai/codex) sessions in a terminal. This part is new: it has been used on one Mac, with Codex 0.179 on a free plan.

A Codex session gets the same four states as a Claude one, acted out by your Codex pet.

**Ready**

<img width="1004" alt="Status page for a Codex session: the Codex pet, Ready, waiting for your prompt" src="docs/images/codex-ready.png" />

**Working**

<img width="1004" alt="Status page for a Codex session: the Codex pet at its laptop, a spinner word, editing files, 1 minute 37 seconds" src="docs/images/codex-working.png" />

**Needs you**

<img width="1004" alt="Status page for a Codex session: Change these files? src/parser.swift, with Review and No buttons" src="docs/images/codex-request.png" />

**Done**

<img width="1004" alt="Status page for a Codex session: the Codex pet, Done, all finished" src="docs/images/codex-done.png" />

**Permission requests.** When Codex is about to ask you, the request comes to the Touch Bar too. A change to files always offers **Review**, because the bar has room for the file names but not for what changes in them. The window shows the files and the whole change. Codex's own prompt stays in charge when Sidekick doesn't answer.

<img width="520" alt="Approval window for a Codex session: the two files and the change to them, with the buttons Open session, Deny with reason, Deny and Allow once" src="docs/images/codex-approval-window.png" />

**Sessions from both tools, side by side.** With both at work, Codex's sessions are labelled.

<img width="1004" alt="Sessions page: two Codex sessions, cli finished and api working, and a Claude session, website, idle" src="docs/images/codex-sessions.png" />

**Stats.** Codex's plan and limits, the session's context, and today's tokens, prompts and sessions. They are read from the session files Codex keeps in `~/.codex/sessions`.

<img width="1004" alt="Stats page for a Codex session: Plus plan, 5-hour limit and weekly limit with reset times, and how old those numbers are" src="docs/images/codex-stats.png" />

<img width="1004" alt="Stats page for a Codex session, scrolled: context, tokens today, prompts and sessions" src="docs/images/codex-stats-more.png" />

**The bar follows the window you are in.** In the app running Claude it is about Claude; in the terminal running Codex it is about Codex: the mascot, the status, the Stats page and the number in the menu bar. A session that needs you shows wherever you are.

The installer sets this up when it finds Codex. Codex runs new hooks only after you approve them, so type `/hooks` in Codex once and trust Sidekick's.

## Mascots

A Claude session shows Sidekick's Claude mascot. A Codex session shows a Codex pet: any of the eight that come with Codex, or a custom pet of your own.

<img width="1004" alt="Nine mascots in a row, as Sidekick draws them: Claude, then the Codex pets Codex, Dewey, Fireball, Rocky, Seedy, Stacky, BSOD and Null Signal" src="docs/images/mascots.png" />

| Mascot | Shown for | Where it comes from |
|---|---|---|
| Claude | Claude sessions | Drawn by Sidekick |
| Codex, Dewey, Fireball, Rocky, Seedy, Stacky, BSOD, Null Signal | Codex sessions | Codex's own pet files on your Mac. In Codex, `/pets` fetches a pet the first time you pick it |
| Your custom pets | Codex sessions | `~/.codex/pets` |

**Pick one on the Touch Bar.** On the Stats page, hold the mascot. The numbers make way for every mascot you have; tap one to switch. Swipe or tap **›** for the rest, and tap the mascot again to leave things as they are.

<img width="1004" alt="Stats page with the mascot picker open: Auto, Claude, and the Codex pets Codex, Dewey, Fireball, Rocky, Seedy, Stacky and BSOD, with an arrow for more" src="docs/images/mascot-picker.png" />

- **Auto** gives each session its own tool's mascot: Claude for Claude, a Codex pet for Codex. The outlined pet is the one Codex's sessions get.
- **A pet picked while a Codex pet is on the bar** becomes Codex's pet, and Claude's sessions keep Claude. Picked at any other time, it is shown for every session.
- **Sidekick follows your choice in Codex too.** Pick a pet there with `/pets` and Codex's sessions show that one here a few seconds later. Whichever you picked last counts.
- The same choices are in the menu bar icon under **Display → Mascot**.
- Each pet moves as it does in Codex, with its own frames and timing. It walks in and waves when the bar turns to Codex, takes a few steps now and then while it waits, works, asks, celebrates, and droops when an error stops the session.
- Sidekick ships no pet pictures. The pets are OpenAI's artwork, pictured here as they appear in Sidekick. If Codex has not put any pets on your Mac, Codex sessions show the Claude mascot.

## Install

You need macOS 12 or later, Claude Code or Codex (or both), and Apple's Command Line Tools (`xcode-select --install`).

There is no download yet: Sidekick is built on your Mac from this code, which takes a minute or two.

```bash
git clone --branch v0.1.0 https://github.com/anwarshah16/sidekick.git ~/sidekick
cd ~/sidekick
./install.sh --dry-run   # optional: shows the hooks it would add
./install.sh --login     # builds, tests, installs, and starts now and at every login
```

Then restart any Claude or Codex sessions that were already open.

That installs version 0.1.0, the [latest release](https://github.com/anwarshah16/sidekick/releases/latest). Git will say you are in a "detached HEAD" state, which only means you are on a release and not on a branch. To try the newest changes instead, leave out `--branch v0.1.0`: that code passes the tests but has been used less.

The installer sets up each tool it finds. For Claude Code it adds Sidekick's hooks and status line to `~/.claude/settings.json`, and saves a backup next to it first. For Codex it adds its hooks to `~/.codex/hooks.json`, the same way. Installed the other tool later? Run `./install.sh` again.

Before it changes anything, the installer reads both files. If one of them can't be edited (it isn't valid JSON, say), it stops there and tells you, with nothing changed. It runs as you, never with `sudo`.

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

Sidekick types the command's name and nothing else, and never presses Return. It types nothing while a session in that app is asking for permission, because a prompt there takes single keys as its answer. In an app with several sessions the text goes to the one you have open, so look before you press Return.

## Everyday use

- **Quit:** menu bar icon → **Quit Sidekick**
- **Open it again:** `open ~/Applications/Sidekick.app`
- **Hide or show the bar:** menu bar icon → **Hide Sidekick** or **Show Sidekick**
- **See an animation:** menu bar icon → **Preview animation**

The bar hides itself when neither Claude nor Codex is running, and while you take a screenshot.

## Options

All in the menu bar icon:

| Menu | What you can change |
|---|---|
| **Approvals** | Answer requests here, show the approval window |
| **Display** | Touch Bar or top of screen, keep showing, plan usage in the menu bar, keep plan limits up to date, simpler animation to save battery, which mascot to show |
| **Sounds** | When a session needs you, finishes, or passes 80% and 95% of a plan limit. Quiet at night |
| **Slash commands** | Type them instead of copying |

## Update

Sidekick never updates itself. New versions are listed under [Releases](https://github.com/anwarshah16/sidekick/releases), and the [changelog](CHANGELOG.md) says what changed. The menu bar icon's menu shows the version you have, above **Quit Sidekick**.

To move to a release, name it:

```bash
cd ~/sidekick && git fetch --tags && git checkout v0.1.0 && ./install.sh --login
```

Use `git checkout main && git pull` in place of the checkout to follow the newest changes instead.

macOS treats each new build as a different app, so it may ask for its permissions again. Also run `./install.sh` after updating Claude Code in Terminal.

## Uninstall

```bash
cd ~/sidekick && ./install.sh --uninstall
```

That removes the app, its files, its options, its hooks (Codex's too) and its status line. Your other Claude and Codex settings stay. Two things are left for you to delete if you don't need them: this folder, and the backups the installer made of your settings (named `…before-sidekick-…`, next to the settings themselves).

## Privacy and security

- **No network code.** Sidekick itself never goes online. To keep your plan limits current it runs Claude Code's own `/usage`, which uses no tokens: Claude Code then asks Anthropic for your numbers, as it does when you type `/usage` yourself. Turn that off under **Display**.
- **It only runs your Claude Code.** The program it starts for `/usage` must be owned by you or by the system, and not be one that others can change or that sits in a shared or temporary folder. A program that a project brought along doesn't qualify.
- **Your voice stays on your Mac.** Speech is recognised offline or not at all, and no audio is saved. The microphone turns off when you stop, pause, type, send or go back, and after a minute at most.
- **Private files.** Only your account can open `~/.claude/sidekick`.
- **Codex:** Sidekick reads Codex's session files and pet pictures on your Mac, and from Codex's settings file it uses one thing: the pet you picked. It never opens the file that holds your Codex login, which is why it shows your Codex plan but not your name.
- **Files are checked before they are read.** A session's transcript, a pet's picture and Codex's settings are opened only if they are that kind of file. A link that leads somewhere else, a pipe or a folder in a file's place is refused, and nothing is read without a size limit. That matters most for pet packs and projects you get from other people.
- **No surprises in commands.** Hidden characters are shown as codes such as ⟨U+202E⟩. Text that reads right to left, and web addresses with look-alike letters, get a warning.
- **What it can't do:** protect you from other software already running under your account.

Found a security problem? Please report it privately: see [SECURITY.md](SECURITY.md).

## Known limits

- In VS Code it brings the app forward, not the exact chat.
- For Codex, the Slash commands page lists Codex's built-in commands, not skills or prompts of your own.
- Codex has been used in Terminal. Its desktop app and editor extension were not on the test Mac. The engine both run on (`codex app-server`) was tested: Sidekick follows its sessions the same way, but a permission request from there has not been tried.
- Codex's limits were checked on a free plan. Paid plans are handled as Codex's source code describes them, without a paid account to try them on.
- The spinner word ("Finagling…") is Sidekick's own. Claude doesn't share the one on its screen.
- If Codex keeps its files somewhere other than `~/.codex` (you set `CODEX_HOME`), run the installer from a shell where that is set, so the app learns where to look.
- Spoken notes work in your Mac's language if macOS can recognise it offline, otherwise in US English.

## Roadmap

Plans, not promises:

- A signed download and a Homebrew install, so nobody has to build it.
- More tools after Claude Code and Codex. Antigravity and Cursor are the next two to look at.
- Trying Codex's desktop app and editor extension for real.

Want to help with one of these? See below.

## Contributing

Bug reports, ideas, code and tests on other Macs are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to set up, test and send a change.

```bash
./build.sh test   # builds and runs every test
```

`Tests/shots.py` takes the Touch Bar pictures on this page, using made-up sessions. With `--film` it records the moving one at the top, straight from the Touch Bar.

## Credits

Sidekick is built on two MIT-licensed projects. About two thirds of its code matches theirs:

- **[Touchbar Claude](https://github.com/nokzon/touchbar-claude)** by [Janelle Tan](https://github.com/nokzon): the mascot and its original animations, the session buttons, the session details and the Touch Bar foundation.
- **[Claude Buddy](https://github.com/SyedAliAsghar-512/claude-buddy)** by [Syed Ali Asghar](https://github.com/SyedAliAsghar-512) and contributors, itself built on Touchbar Claude: more animations, the top-of-screen view, the slash commands page, Claude app support and most of the Stats page.

New in Sidekick, by [Anwar Shah](https://anwarshah.com): answering permission requests, the approval window and its warnings, notes and voice when you deny, the compiled helper, the **+N** button, current plan limits, Codex support, the app icon, and the tests.

## License

[MIT](LICENSE). Copyright (c) 2026 Janelle Tan. If you share or build on this, keep that notice.

Not made, endorsed or supported by Anthropic or OpenAI. Claude is Anthropic's name and character. Codex and its pets are OpenAI's.
