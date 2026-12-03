#!/bin/zsh
# Builds the truly native SwiftUI "Clutch Lab.app" (Intel + Apple Silicon) into mac/dist/
# Usage: mac/build.sh [--run]
set -e
HERE="${0:A:h}"
ROOT="${HERE:h}"
cd "$HERE"
# Built in build/ and swapped into dist/ only at the end, so a copy that's running is never left without its files
# (macOS then can't verify it, and blocks it from controlling Terminal until it's reopened).
FINAL="dist/Clutch Lab.app"
APP="build/stage/Clutch Lab.app"
VERSION="${VERSION:-1.0.4}"
MIN_OS="13.3"
ENGINE=("$ROOT/native/Sources/Core.swift" "$ROOT/native/Sources/Views.swift" "$ROOT/native/Sources/Search.swift" "$ROOT/native/Sources/Live.swift")

if [ "$RELEASE" = "1" ] && grep -q '"POLAR_ORG_ID"' Sources/License.swift; then echo "Set Polar.organizationID in Sources/License.swift before a release build"; exit 1; fi
# (No cleanup of the old "CLUTCH LAB.app" name here: Mac file names ignore case, so it would delete the current app.)
rm -rf build; mkdir -p build dist "$APP/Contents/MacOS" "$APP/Contents/Resources"
SDK=$(xcrun --sdk macosx --show-sdk-path)
# --dev: this Mac's chip only (still optimized: unoptimized Swift is far too slow for big transcripts)
ARCHS=(x86_64 arm64); OPT=-O
# Everyday builds skip the license screen. release.sh sets RELEASE=1 for the real, licensed build.
FLAGS=(-D CLUTCH_DEV)
if [ "$RELEASE" = "1" ]; then
  FLAGS=()
fi
# SYNC_LAB=1: a test build that shows Settings › Sync without the hidden switch (never for real releases).
if [ -n "$SYNC_LAB" ]; then FLAGS+=(-D CLUTCH_SYNC_LAB); fi
if [ "$1" = "--dev" ]; then ARCHS=($(uname -m)); fi
for arch in "${ARCHS[@]}"; do
  xcrun swiftc $OPT "${FLAGS[@]}" -parse-as-library -sdk "$SDK" -target "$arch-apple-macos$MIN_OS" \
    -framework SwiftUI -framework AppKit -framework Charts \
    -F "$HERE/vendor/Sparkle" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    "${ENGINE[@]}" Sources/*.swift -o "build/clutch-$arch"
done
lipo -create build/clutch-*(N) -output "$APP/Contents/MacOS/Clutch Lab"
# Dev builds and test installers (TEST_BUILD=1) get the black icon, so they're never mistaken for the real app.
ICON="icon.icns"; if [ "$1" = "--dev" ] || [ -n "$TEST_BUILD" ]; then ICON="icon-test.icns"; fi
[ -f "$ROOT/build_assets/$ICON" ] || ICON="icon.icns"   # the test icon isn't in the public repo
cp "$ROOT/build_assets/$ICON" "$APP/Contents/Resources/AppIcon.icns"
mkdir -p "$APP/Contents/Frameworks" && ditto "$HERE/vendor/Sparkle/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Clutch Lab</string>
  <key>CFBundleDisplayName</key><string>Clutch Lab</string>
  <key>CFBundleExecutable</key><string>Clutch Lab</string>
  <key>CFBundleIdentifier</key><string>app.clutchlab.mac</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>${BUILD:-$VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_OS</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>© 2026 Support Chops LLC</string>
  <key>SUFeedURL</key><string>${FEED_URL:-https://clutchlab.io/appcast.xml}</string>
  <key>SUPublicEDKey</key><string>5HUx0YMsMJPb6wAcqv/JOaQ7/ev4tr4wvTd7kDDOBCM=</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUScheduledCheckInterval</key><integer>86400</integer>
  <key>NSAppleEventsUsageDescription</key><string>Clutch Lab opens your Claude sessions in Terminal and takes you to the right window.</string>
</dict></plist>
PLIST

# A signature that stays the same between builds is what makes macOS remember permissions
# (Terminal, Documents). Developer ID for real releases; a free "Apple Development" one (Xcode →
# Settings → Accounts → add your Apple ID) for everyday builds; a throwaway one only as a last resort.
IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')
DEV_ID=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
# Sparkle's helpers are signed inside-out first, with the same identity as the app
sign_sparkle() {
  local F="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
  codesign --force "$@" "$F/XPCServices/Installer.xpc"
  codesign --force "$@" --preserve-metadata=entitlements "$F/XPCServices/Downloader.xpc"
  codesign --force "$@" "$F/Autoupdate"
  codesign --force "$@" "$F/Updater.app"
  codesign --force "$@" "$APP/Contents/Frameworks/Sparkle.framework"
}
if [ -n "$IDENTITY" ]; then sign_sparkle --options runtime --timestamp --sign "$IDENTITY"
  codesign --force --options runtime --timestamp --entitlements "$HERE/ClutchLab.entitlements" --sign "$IDENTITY" "$APP"
elif [ -n "$DEV_ID" ]; then sign_sparkle --sign "$DEV_ID"; codesign --force --sign "$DEV_ID" "$APP"; echo "Signed with $DEV_ID (permissions will stick between builds)"
else sign_sparkle --sign -; codesign --force --sign - "$APP"; echo "Signed with a temporary signature: macOS will ask for permissions again after each build"; fi
lipo -archs "$APP/Contents/MacOS/Clutch Lab" | sed 's/^/Architectures: /'
RUN=""; if [ "$1" = "--run" ] || [ "$1" = "--dev" ]; then RUN=1; fi
if [ -n "$RUN" ]; then
  # only this build's own copy: never the installed app in /Applications
  pkill -f "$PWD/$FINAL/Contents/MacOS" 2>/dev/null || true
  sleep 1
fi
rm -rf "$FINAL"; mv "$APP" "$FINAL"; APP="$FINAL"
echo "Built mac/$APP"
if [ -n "$RUN" ]; then
  open "$APP"
fi
