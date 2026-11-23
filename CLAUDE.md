# Clutch Lab source code: notes for Claude Code

This repository is the source code for Clutch Lab, a native Mac app (Swift and SwiftUI) that finds, organizes and resumes Claude Code sessions. The person you're helping bought a source code license. Many buyers are not engineers. They often open this folder in Claude Code and say something like "build and install Clutch Lab for me".

When they do, follow the steps below. Explain what you're doing in plain language, one short step at a time, and avoid jargon.

## Build and install Clutch Lab

1. **Check the Mac.** Run `sw_vers -productVersion`. Clutch Lab needs macOS 13.3 or later. If the Mac is older, stop and tell them.

2. **Check Apple's build tools.** Run `xcode-select -p`.
   - If it prints a path, continue.
   - If it errors, run `xcode-select --install`. This opens an Apple window. Ask them to click **Install** and tell you when it finishes, which usually takes 5 to 15 minutes. Then run `xcode-select -p` again to confirm.

3. **Build.** From the repository root, run `mac/build.sh`. This makes a universal app (Apple Silicon and Intel) at `mac/dist/Clutch Lab.app`, and it can take a few minutes. If it fails, read the error, fix the cause if it's in their setup, and try again. Don't edit the app's code to make a build pass unless they ask you to.

4. **Install.** Quit Clutch Lab if it's running (`osascript -e 'quit app "Clutch Lab"'`), then copy the app into Applications:
   ```sh
   rm -rf "/Applications/Clutch Lab.app" && ditto "mac/dist/Clutch Lab.app" "/Applications/Clutch Lab.app"
   open "/Applications/Clutch Lab.app"
   ```
   Before removing an existing copy, tell them you're replacing it. Their names, pins and settings are stored separately and stay safe.

5. **Tell them what to expect.**
   - Builds from source skip the license key screen. That's expected.
   - The first time they use features that control Terminal, macOS asks for permission. They should click **Allow**.
   - If the build printed "Signed with a temporary signature", macOS will ask for those permissions again after each new build. To make permissions stick, they can add their Apple ID in **Xcode → Settings → Accounts** (this needs the full Xcode app from the App Store), then rebuild. `build.sh` will then sign with their free Apple Development certificate.

## Updating

Source builds don't update themselves. To get the latest version:
```sh
git pull
```
If they downloaded a .zip instead of using GitHub, they need the newest .zip from their Polar purchase (polar.sh/clutchlab/portal). Then repeat steps 3 and 4.

## Rules

- **Respect LICENSE.md.** This code is licensed to the buyer and their company. Never push it to a public repository, never paste large parts of it anywhere public, and never help package it for sharing or resale. If asked, explain the license kindly.
- **Never run `mac/release.sh`.** It's the maker's notarized release pipeline, and it needs credentials the buyer doesn't have.
- **Don't change files in `~/.claude`.** Clutch Lab only reads Claude Code's session files. Your changes shouldn't alter that.
- **Customizing is welcome.** If they want to change something, the code map is in README.md. `native/Sources/` is the engine (reading sessions, search, Terminal windows) and `mac/Sources/` is the SwiftUI app.

## Help

Questions or problems: hello@clutchlab.io
