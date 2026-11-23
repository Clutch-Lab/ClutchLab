# Clutch Lab for Mac: source code

Thanks for buying the source code license. This is the code behind [Clutch Lab](https://clutchlab.io), the native Mac app for finding, focusing and resuming your Claude Code sessions.

**Please read [LICENSE.md](LICENSE.md).** In short: read it, change it and build it for yourself or your company, and don't share or resell it.

## Not technical? Let Claude Code do it

Open this folder in Claude Code and say:

> Build and install Clutch Lab for me.

It follows the steps in [CLAUDE.md](CLAUDE.md): checks your Mac, installs Apple's free build tools if needed, builds the app and puts it in your Applications folder. It explains each step as it goes.

## Build it

You need a Mac with macOS 13.3 or later and Apple's free Xcode, or just its command-line tools (`xcode-select --install`).

```sh
mac/build.sh --dev    # quick build for your Mac's chip, then opens it
mac/build.sh          # universal build (Apple Silicon + Intel) into mac/dist/
```

Your own builds skip the license-key screen.

**Tip:** macOS remembers permissions (Terminal control, folders) per signature. If you add your Apple ID in Xcode → Settings → Accounts, `build.sh` signs with your free "Apple Development" certificate, and permissions stick between builds.

## Where things are

| Folder | What's in it |
|---|---|
| `native/Sources/` | The engine: reading Claude Code's session files, search, and live Terminal windows |
| `mac/Sources/` | The SwiftUI app: list, detail, activity, share cards, settings, welcome, license |
| `mac/vendor/Sparkle/` | The Sparkle update framework (MIT) |
| `build_assets/` | The app icon |

`mac/release.sh` is what we use to make the signed, notarized download. You won't need it for your own builds.

## Updates

Pull this repository whenever you like. New versions land here when they ship.

Questions or ideas: hello@clutchlab.io
