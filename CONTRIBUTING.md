# Contributing to Sidekick

Thanks for helping! Bug reports, ideas, code, documentation and testing on other Macs are all welcome.

Sidekick is a small project looked after in spare time, so a reply can take a while.

**Contents:** [Ways to help](#ways-to-help) · [Report a bug](#report-a-bug) · [Suggest a feature](#suggest-a-feature) · [Set up](#set-up) · [Find your way around](#find-your-way-around) · [Make a change](#make-a-change) · [Rules that don't bend](#rules-that-dont-bend) · [Test it](#test-it) · [Open a pull request](#open-a-pull-request) · [Using AI](#using-ai) · [Releases](#releases)

## Ways to help

- **Test it on your Mac.** Sidekick has only been tested on a 13-inch M1 MacBook Pro with macOS 27. Reports from Intel Macs, other Touch Bar models, Macs without a Touch Bar and older macOS versions are especially useful, even when everything works. There is a [short form](https://github.com/MuhammadAnwar16/sidekick/issues/new?template=3-tested.yml) for it.
- **Pick an issue.** Look for [good first issue](https://github.com/MuhammadAnwar16/sidekick/labels/good%20first%20issue) or [help wanted](https://github.com/MuhammadAnwar16/sidekick/labels/help%20wanted).
- **Improve the README.** If something confused you, it will confuse someone else.
- **Fix a known limit.** They are listed in the [README](README.md#known-limits).

Small fixes can go straight to a pull request. For anything bigger, [open an issue](https://github.com/MuhammadAnwar16/sidekick/issues/new/choose) first, so you don't spend time on something that won't be merged.

## Report a bug

[Search the issues](https://github.com/MuhammadAnwar16/sidekick/issues?q=is%3Aissue) first. If it's new, open a [bug report](https://github.com/MuhammadAnwar16/sidekick/issues/new?template=1-bug.yml). The form asks for:

- what you did, what you expected and what happened
- your Mac model and macOS version (Apple menu → About This Mac)
- your Claude Code version (`claude --version`), and where you use it: Terminal, VS Code or the Claude app
- your Sidekick version: the line above **Quit Sidekick** in the menu bar icon's menu
- a screenshot, if it's something you can see. **⇧⌘6** saves a picture of the Touch Bar

Check for private details before you post. Screenshots and logs can show your name, project names, commands and file paths.

### Security problems

Please don't describe a security problem in a public issue. That includes any way to approve a request without a click, hide part of a command, or get past a warning you'd expect Sidekick to show.

[SECURITY.md](SECURITY.md) says what counts and what Sidekick promises. Use **Report a vulnerability** on the [Security page](https://github.com/MuhammadAnwar16/sidekick/security). If that button isn't there, open an issue that only says you'd like to report a security problem, with no details, and we'll arrange a private way to talk.

A risky command that simply isn't in the warning list yet can be a normal issue. The list is never complete.

## Suggest a feature

Open a [feature idea](https://github.com/MuhammadAnwar16/sidekick/issues/new?template=2-idea.yml) and start with the problem: what were you doing, and what got in the way? Then describe your idea. A sketch helps, because the Touch Bar is only 30 points tall.

## Set up

You need macOS 12 or later, Claude Code or Codex (or both), and Apple's Command Line Tools (`xcode-select --install`). There are no other dependencies, and no Xcode project.

1. [Fork the repository](https://github.com/MuhammadAnwar16/sidekick/fork).
2. Get your copy and run the tests:

   ```bash
   git clone https://github.com/YOUR-USERNAME/sidekick.git
   cd sidekick
   git remote add upstream https://github.com/MuhammadAnwar16/sidekick.git
   ./build.sh test
   ```

   This takes a minute or two. The tests write only to a temporary folder and change none of your settings. Some of them open the app's pages, which read your own Claude and Codex files the way the app does.

3. To try your build for real:

   ```bash
   ./install.sh --dry-run   # shows the hooks it would add
   ./install.sh             # builds, tests, installs and starts it
   ```

   This stops and replaces any Sidekick you already have, and adds its hooks to `~/.claude/settings.json` (and to `~/.codex/hooks.json` if you have Codex), after saving a backup of each. `./install.sh --uninstall` takes it all out again, except those backups.

macOS treats every build as a different app, so it may ask for its permissions again.

## Find your way around

| Where | What's in it |
|---|---|
| `App/main.swift` | Start-up, the Touch Bar, the Status page and the menu |
| `App/Mascot.swift` | The mascot and its animations |
| `App/CodexPet.swift`, `CodexStats.swift` | Codex's pets, and Codex's plan and token numbers |
| `App/Sessions.swift`, `SessionsPage.swift` | The session buttons and their page |
| `App/Commands.swift` | The slash commands page |
| `App/Stats.swift`, `Details.swift` | Limits, tokens, context and session details |
| `App/Approvals.swift`, `ApprovalPanel.swift` | Permission requests and the approval window |
| `App/Dictation.swift` | Spoken notes |
| `App/Island.swift` | The top-of-screen view for Macs without a Touch Bar |
| `App/Desktop.swift`, `Presence.swift` | Claude app support, and noticing when Claude is running |
| `Helper/main.swift` | `sidekick-hook`, the small program Claude Code runs |
| `Shared/Shared.swift` | Code used by both, including the risk warnings |
| `scripts/settings.py` | Adds and removes the hooks in Claude's and Codex's settings |
| `VERSION`, `CHANGELOG.md` | The version number the build uses, and what changed in each release |
| `App/AppIcon.svg`, `AppIcon-small.svg`, `scripts/icon.sh` | The app icon's drawings, and the script that rebuilds `AppIcon.icns` from them |
| `Tests/` | Unit tests, end-to-end tests and the README pictures |
| `.github/` | The issue and pull request forms, and the tests GitHub runs (`workflows/tests.yml`) |
| `docs/social-preview.html`, `scripts/social.sh` | The picture shown when a link to the repository is shared |

**How a permission request travels:** Claude Code runs `sidekick-hook`, which passes the request to the app through a private socket. The app shows it, you answer, and the helper hands your answer back. If anything goes wrong, the helper prints nothing and Claude's own prompt decides.

## Make a change

```bash
git fetch upstream
git switch -c fix-session-order upstream/main
```

- **One change per pull request.** A fix and a clean-up are two pull requests.
- **Match the code around you.** Short, plain Swift, with comments that explain why.
- **Use plain words on screen.** Short and friendly, with no jargon.
- **Mind the battery.** Sidekick runs all day. Avoid timers and repeated file reads when nothing is changing.
- **Keep macOS 12 working.** Put newer features behind `if #available`.
- **Update the README** when you change what people see or do.
- **Add a line to the changelog** for anything a user would notice, under **Unreleased** at the top of `CHANGELOG.md`. Add that heading if it isn't there.

Write commit messages that say what changes for the user:

```
Sessions: keep the order when two finish together
```

## Rules that don't bend

Sidekick can answer permission requests for Claude Code, so people have to be able to trust it. A pull request that breaks one of these won't be merged:

1. **Only a person approves.** Nothing is allowed without a click or tap, and never permanently.
2. **When in doubt, step aside.** If something fails, print nothing and let Claude's own prompt decide.
3. **Show everything.** If part of a request is cut off or hidden, the Touch Bar offers **Review**, not **Yes**.
4. **No network code.** No analytics, no update checks, no downloads.
5. **Voice stays on the Mac.** Offline recognition only, and no audio is saved.
6. **No new dependencies.** It builds with what comes from Apple.
7. **Leave other settings alone.** Only touch Sidekick's own entries in Claude's settings, and always back up first.
8. **Don't trust files from elsewhere.** Transcripts, session notes, pet packs and project folders can hold anything. Read them with `SK.file`, `SK.text` or `FileTail` (a size limit, and no pipes or folders), check where a path really leads with `SK.resolved`, turn numbers into whole ones with `SK.whole` or `SK.sane`, and pass names through `SK.label` before drawing them.

## Test it

```bash
./build.sh test
```

Every test must pass. GitHub runs the same command on each pull request, on Apple silicon and Intel Macs with macOS 15 and 26. Please run it yourself before each push as well: it is quicker than waiting, and GitHub's Macs have no Touch Bar to try a change on.

| You changed | Also do this |
|---|---|
| Risk warnings | Add a command that should warn **and** a similar one that shouldn't, in `Tests/unit/main.swift` |
| Permission requests, the helper or the settings script | Add a test to `Tests/e2e.py` |
| A bug | Add a test that fails without your fix, if you can |
| Anything visible | Try it on a real Touch Bar or the top-of-screen view, and add before and after pictures |

No Touch Bar? After running the tests, this draws the pages into PNG files:

```bash
PAGES="$(mktemp -d)"     # a new folder of your own, not a fixed name in /tmp
build/t/app --snapshot "$PAGES" && open "$PAGES"
```

The Stats picture uses your own account and numbers, so check it before you share it.

## Open a pull request

```bash
git push -u origin fix-session-order
```

Then open a pull request to `main`. The form asks you to say:

- what it changes and why, with `Fixes #12` if there's an issue
- how you tested it, with your Mac model and macOS version
- what you couldn't test, for example because you don't have a Touch Bar

Before you submit:

- [ ] `./build.sh test` passes
- [ ] It does one thing
- [ ] The README still matches
- [ ] There's nothing private in the code, the pictures or the commits

**What happens next:** a maintainer reads it, may ask questions or suggest changes, and merges it when it's ready. Not everything gets merged, but you'll get a reason. If it goes quiet for two weeks, leave a comment as a reminder.

## Using AI

AI tools are welcome. Much of Sidekick was written with Claude Code. You are still responsible for what you send: read every line, test it on a real Mac, be able to explain it, and say in the pull request that you used AI.

## Releases

Releases are made by the maintainer, from `main`. You don't need to do any of this for a pull request.

1. Put the new number in `VERSION`, and in the two commands in the README that name a release.
2. In `CHANGELOG.md`, turn **Unreleased** into that number and today's date.
3. Run `./build.sh test`. It fails if the app, the changelog and the README don't name the same version.
4. Merge that to `main`, then tag it `v` plus the number (`v0.1.0`) and publish a GitHub release with the changelog's section as its notes.

## Be kind

Be patient, assume good intentions, and discuss the code rather than the person. Comments that insult or harass people will be removed.

## License

By contributing, you agree that your work is shared under the project's [MIT license](LICENSE). Only send code you wrote or are allowed to share. If it comes from another project, say where it's from, check that its license allows it, and keep its notice.

Sidekick builds on [Touchbar Claude](https://github.com/nokzon/touchbar-claude) and [Claude Buddy](https://github.com/SyedAliAsghar-512/claude-buddy). If your fix would help them too, please consider offering it there as well.
