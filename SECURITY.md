# Security

Sidekick can answer permission requests for Claude Code and Codex, so a mistake here matters more than in most small apps. Reports are welcome and taken seriously.

## Report a problem privately

Please don't put the details in a public issue.

1. Open the [Security page](https://github.com/MuhammadAnwar16/sidekick/security) and choose **Report a vulnerability**.
2. Say what you did, what happened, and what you expected. Add your macOS version, and whether it was Claude Code or Codex.
3. Check screenshots and logs for private details first: names, project names, commands and file paths.

If that button isn't there, open an issue that only says you'd like to report a security problem, with no details, and a private way to talk will be arranged.

Sidekick is looked after by one person in their spare time. You will get an answer, and a fix for a real problem comes before any other work on the project. Fixes go into `main` and then into a new release. Only the latest release gets them: older ones are not patched.

## What counts

Anything that breaks one of these promises:

- **Only a person approves.** A request is allowed only by a tap or click on it, once, and never by typing, speech, another program or a file.
- **You see what you approve.** The Touch Bar offers **Yes** only when the whole request fits on its line and nothing about it looks risky. Otherwise it offers **Review**, and the window shows everything.
- **When something fails, Sidekick steps aside.** With no app, no answer or any error, the helper prints nothing and the tool's own prompt decides.
- **No network code.** Sidekick itself never goes online. (It can ask Claude Code to refresh your plan limits, and Claude Code then talks to Anthropic as usual.)
- **Private files stay private.** Its folder is yours alone, and it never opens the file that holds your Codex login.
- **Only its own settings.** The installer adds and removes Sidekick's own entries, and backs up the file first.

Examples: approving without a click, hiding or reordering part of a command in the approval window or on the Touch Bar, making Sidekick run or type something you didn't choose, reading a file it has no business reading, or crashing or stalling it with a file in a project, a transcript or a pet pack.

## What doesn't

- **A risky command without a warning.** The warning list catches common cases and is never complete. That is a normal issue, or a pull request with a test.
- **Software already running as you.** A program under your account can already do what you can, including changing Sidekick's files. Sidekick can't protect you from that, and neither can Claude Code's or Codex's own prompts.
- **What Claude Code or Codex do themselves.** Report those to Anthropic or OpenAI.

## How it is built to hold

- The app and the helper talk over a socket in a folder only you can open, and each checks that the other end is you.
- A request is tied to an id made for it. An answer for another id, or from another program, is ignored.
- Text is shown with hidden characters spelled out, such as ⟨U+202E⟩, and Sidekick's own headings are drawn differently from the request's text.
- Files that sessions, projects and pet packs name are opened only if they are the right kind of file, never through a pipe or a link to something else, and always with a size limit.
- The app is built with the hardened runtime and links no networking code. Test-only switches are compiled out of the real build.
- `./build.sh test` runs the tests for all of this. Please add one with any fix.
