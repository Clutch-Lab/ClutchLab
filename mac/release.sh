#!/bin/zsh
# Makes the file people download: builds Clutch Lab, signs it with Developer ID, packs it in a
# disk image, has Apple notarize it, and staples the ticket so it opens without warnings, even offline.
# Needs: a "Developer ID Application" certificate in the keychain, and notary credentials saved once with
#   xcrun notarytool store-credentials clutchlab-notary --apple-id <apple id> --team-id <team id>
# Usage: mac/release.sh   →  mac/dist/Clutch-Lab-<version>.dmg
set -e
HERE="${0:A:h}"; cd "$HERE"
PROFILE="${NOTARY_PROFILE:-clutchlab-notary}"
security find-identity -v -p codesigning | grep -q "Developer ID Application" || { echo "No Developer ID Application certificate in the keychain"; exit 1; }

RELEASE=1 ./build.sh
APP="dist/Clutch Lab.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')
codesign --verify --strict --deep "$APP"
codesign -d --entitlements - "$APP" 2>/dev/null | grep -q apple-events || { echo "Missing Apple Events entitlement"; exit 1; }

# notarize the app itself first and staple it, so it also opens offline once copied to Applications
echo "Notarizing the app (usually a few minutes)…"
ZIP=$(mktemp -d)/app.zip; ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"; rm -f "$ZIP"

# disk image: the app plus a shortcut to Applications, so people can drag it across
DMG="dist/Clutch-Lab-$VERSION.dmg"; STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Clutch Lab" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

echo "Notarizing the disk image…"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
spctl -a -t open --context context:primary-signature -v "$DMG"

# publish the update feed: Sparkle in installed copies reads site/appcast.xml and downloads from site/updates/
SITE="${HERE:h}/site"; mkdir -p "$SITE/updates"
cp "$DMG" "$SITE/updates/"
"$HERE/vendor/Sparkle/bin/generate_appcast" --account clutchlab \
  --download-url-prefix "https://clutchlab.io/updates/" -o "$SITE/appcast.xml" "$SITE/updates"
echo "Ready: mac/$DMG"
echo "Update feed written to site/appcast.xml. Push the site to publish the update."
