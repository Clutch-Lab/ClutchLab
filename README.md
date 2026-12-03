# Clutch Lab

**Find any Claude Code session in seconds.** A free, open-source Mac app that puts every Claude Code session on your Mac in one calm list, so you can search them, give them names you'll remember, focus on one project's windows, and bring everything back after a restart.

![Clutch Lab showing every Claude Code session in one list, with favorites, live sessions and projects in the sidebar](docs/screenshot.png)

[Download for Mac](https://clutchlab.io/download/) · [Website](https://clutchlab.io) · [Support the project](https://clutchlab.io/#pricing)

## Why

If you run Claude Code a lot, you end up with dozens of Terminal windows and sessions you can't find again. Clutch Lab reads the session files Claude Code already saves on your Mac and turns them into something you can actually navigate. You don't change how you work, and you don't start from scratch: open it and every session you've ever run is already there.

## What it does

- **Find:** search every conversation, even with typos or "last week", and see the line that matched.
- **Focus:** bring one project's windows to the front and quiet the rest. One click brings everything back.
- **Favorites:** star the sessions that matter right now so they stay on top.
- **Names:** give sessions titles you'll remember. Your folders and files never change.
- **Organize:** sessions grouped by project, the way your folders are.
- **Shortcuts:** your recent sessions in the menu bar, one click away.
- **Context:** each session shows its project, message count and a one-line summary.
- **Restore:** after a restart, put every conversation back in its own Terminal window.
- **Your activity:** prompts per day, busiest hours, and share cards of what you're building.

## Install

- **Download:** [clutchlab.io/download](https://clutchlab.io/download/). Signed and notarized by Apple, with automatic updates.
- **One command** (or ask your AI assistant to run it):
  ```sh
  curl -fsSL https://clutchlab.io/install.sh | sh
  ```
- **Build it yourself:** see below.

Requires macOS 13.3 or later and [Claude Code](https://claude.com/claude-code).

## Privacy

Clutch Lab reads what Claude Code already saved in `~/.claude` and never changes those files. There's no account and no analytics, and Clutch Lab never sends your conversations to us or anyone else. What it does go online for:

- **Updates:** a daily check of clutchlab.io for a new version.
- **Supporter badge** (only if you add a key): a weekly check of the key with Polar, and a daily read of a public list of badge numbers.
- **Catch me up summaries:** written by *your own* Claude Code on your Mac (`claude -p` with Haiku), so that session's recent messages go to Anthropic under your account, the same as when you use Claude Code.

You can read every line of it here.

## Build from source

You need macOS 13.3 or later and Apple's free command-line tools (`xcode-select --install`), or Xcode.

```sh
mac/build.sh --dev    # quick build for your Mac's chip
mac/build.sh          # universal build (Apple Silicon + Intel) into mac/dist/
```

Not technical? Open this folder in Claude Code and say **"Build and install Clutch Lab for me."** It follows [CLAUDE.md](CLAUDE.md) and explains each step.

**Tip:** macOS remembers permissions (like controlling Terminal) per code signature. Add your Apple ID in Xcode → Settings → Accounts and `build.sh` signs with your free Apple Development certificate, so permissions stick between builds.

## Where things are

| Folder | What's in it |
|---|---|
| `native/Sources/` | The engine: reading Claude Code's session files, search, live Terminal windows |
| `mac/Sources/` | The SwiftUI app: list, detail, activity, share cards, settings, welcome |
| `mac/vendor/Sparkle/` | The [Sparkle](https://sparkle-project.org) update framework (MIT) |
| `build_assets/` | The app icon |

`mac/release.sh` makes the signed, notarized download and needs the maker's credentials; you won't need it.

## Contributing

Issues and pull requests are welcome. Bug reports with steps to reproduce help the most. For bigger changes, open an issue first so we can talk it through.

## Support

Clutch Lab is free and independent. If it helps you, you can [become a supporter](https://clutchlab.io/#pricing) and get a supporter badge in the app.

## License

[MIT](LICENSE). The code is yours to use, change and share. The Clutch Lab name and logo aren't part of the license, so if you publish your own version, please give it a different name and icon.
