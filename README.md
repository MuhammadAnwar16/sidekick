# Sidekick

Your own companion for Claude Code on this Mac. It shows what every session is doing on the Touch Bar (or at the top of the screen), and lets you answer permission requests after seeing exactly what would run.

## Install

    ./install.sh --dry-run    # see the settings it would write
    ./install.sh --login      # build, test, install, start now and at login
    ./install.sh --uninstall  # remove everything it added

Restart Claude sessions that were already open. After updating Claude Code in Terminal, run `./install.sh` again.

## What's on it

- **Status**: what Claude is doing, and permission requests with Yes and No. Commands that are risky or too long to show get Review instead of Yes: it points you to the window on your screen.
- **Sessions**: a button per session, the one that needs you first. Tap to jump to it, hold for details. When they don't all fit, tap **+N ›** or swipe.
- **/**: slash commands, your project's and plugins' included. A tap copies the command and brings Claude forward.
- **Stats**: plan usage, context, and today's tokens, prompts and sessions.

The menu bar icon has options for approvals, display, sounds and slash commands.

## How approvals work

Claude Code runs a small helper when it needs permission. The helper asks the app over a private socket, and passes your answer back for that one request. Claude's own prompt stays open the whole time, so you can answer in either place.

- Nothing is ever approved without your click. If the app is closed or fails, only Claude's prompt is used.
- **Deny with reason…** tells Claude what to do instead. Return sends it, Esc goes back. The window only takes the keyboard while that box is open, and typing there can never approve anything.
- **Speak** in that box turns your voice into text (US English, or your Mac's language if it works offline). It's recognised on this Mac and never sent anywhere. It fills in the box, and you send it. The microphone turns off when you click Stop, pause, type, send or go back, and after a minute at most.
- It only allows once. It never adds permanent permissions.
- Risky requests need a second click, and can't be approved from the Touch Bar. The warnings catch common cases, not every harmful command.
- Hidden characters are shown as codes such as ⟨U+202E⟩.
- Questions and plans are left to Claude's own window.

## Privacy and security

- The app has no network code. To keep your plan limits current it runs Claude Code's own `/usage` (no tokens used), at most every 4 minutes while you work or every minute while you look at Stats. Turn that off under Display. There is no automatic update.
- Its files in `~/.claude/sidekick` can only be opened by you.
- macOS asks once whether it may control Terminal, to open the right tab. Accessibility is only needed if you turn on typing of slash commands, and it never presses Return.
- It can't protect you from other software already running under your account.

## Known limits

- If you answer in Claude instead, the request can stay on screen until that command finishes. Clicking it then does nothing.
- In VS Code it brings the app forward, not the exact tab.
- "Tokens today" counts what you and Claude added, not the conversation Claude re-reads on every step. Only this Mac is counted, while the limits cover your whole account.
- Rebuilding changes the app's signature, so macOS may ask for its permissions again, including the microphone.

## Development

`./build.sh test` builds and runs all tests.

## Credits

Built on [Touchbar Claude](https://github.com/nokzon/touchbar-claude) by Janelle Tan (the mascot, animations and session buttons) and [Claude Buddy](https://github.com/SyedAliAsghar-512/claude-buddy) by Syed Ali Asghar and contributors (top-of-screen view, commands and stats). MIT License, see LICENSE. Not made by Anthropic.
