#!/usr/bin/env bash
# Builds a Developer ID-signed Atoll.app and ships it as a notarized DMG.
#
# 1. Test, then build Release with the hardened runtime.
# 2. Notarize the app and staple its ticket, so the copy people drag to
#    /Applications passes Gatekeeper even offline on first launch.
# 3. Pack it into Atoll.dmg (make-dmg.sh), sign, notarize and staple that.
# Output: dist/Atoll.dmg (the file to publish) and dist/Atoll.dmg.sha256.
#
# One-time setup:
#   1. A "Developer ID Application" certificate in your login keychain.
#   2. A notarytool profile:
#        xcrun notarytool store-credentials atoll-notary \
#          --apple-id <apple-id> --team-id <team-id> --password <app-specific-password>
#
# Usage:
#   ATOLL_TEAM_ID=ABCDE12345 ATOLL_VERSION=1.0.0 scripts/release.sh
#
# ATOLL_VERSION sets CFBundleShortVersionString (default: project.yml).
# ATOLL_BUILD sets CFBundleVersion (default: the number of commits, or 1).
set -euo pipefail

TEAM="${ATOLL_TEAM_ID:?Set ATOLL_TEAM_ID to your Apple Developer team ID}"
IDENTITY="${ATOLL_SIGN_IDENTITY:-Developer ID Application}"
PROFILE="${ATOLL_NOTARY_PROFILE:-atoll-notary}"
BUILD="${ATOLL_BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
VERSION_ARGS=(CURRENT_PROJECT_VERSION="$BUILD")
[ -n "${ATOLL_VERSION:-}" ] && VERSION_ARGS+=(MARKETING_VERSION="$ATOLL_VERSION")

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DERIVED=.build/release
APP="$DERIVED/Build/Products/Release/Atoll.app"
DMG=dist/Atoll.dmg

# Fail before the slow part if signing or notarizing can't work.
IDENTITIES="$(security find-identity -v -p codesigning)"
[[ "$IDENTITIES" == *"Developer ID Application"*"($TEAM)"* ]] \
  || { echo "error: no \"Developer ID Application\" identity for team $TEAM in the keychain" >&2; exit 1; }
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null \
  || { echo "error: notarytool profile \"$PROFILE\" missing or invalid (see setup above)" >&2; exit 1; }

echo "==> testing and building"
xcodegen generate
swift test
rm -rf "$DERIVED" dist
xcodebuild -project Atoll.xcodeproj -scheme Atoll -configuration Release \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$TEAM" \
  "${VERSION_ARGS[@]}" \
  build

codesign --verify --strict --deep "$APP"
# Read the signature once: piping codesign into `grep -q` under pipefail
# fails with SIGPIPE when grep exits early on a match.
SIGNATURE="$(codesign -dvv "$APP" 2>&1)"
[[ "$SIGNATURE" == *"Authority=Developer ID Application"* ]] \
  || { echo "error: $APP is not signed with a Developer ID Application identity" >&2; exit 1; }
[[ "$SIGNATURE" =~ flags=[^[:space:]]*runtime ]] \
  || { echo "error: $APP is not signed with the hardened runtime" >&2; exit 1; }
ENTITLEMENTS="$(codesign -d --entitlements - "$APP" 2>&1)"
[[ "$ENTITLEMENTS" != *get-task-allow* ]] \
  || { echo "error: $APP carries get-task-allow, which notarization rejects" >&2; exit 1; }

echo "==> notarizing the app"
mkdir -p dist
ZIP=dist/Atoll-notarize.zip
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
rm -f "$ZIP"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute -vv "$APP"

echo "==> packing and notarizing the disk image"
ATOLL_SIGN_IDENTITY="$IDENTITY" scripts/make-dmg.sh "$APP" "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature -vv "$DMG"

(cd dist && shasum -a 256 Atoll.dmg > Atoll.dmg.sha256)
VERSION="$(defaults read "$ROOT/$APP/Contents/Info" CFBundleShortVersionString)"
echo "Ready: $DMG (Atoll $VERSION, build $BUILD)"
echo "Publish: gh release create v$VERSION $DMG $DMG.sha256 --title \"Atoll $VERSION\""
echo "Then Homebrew: scripts/update-cask.sh path/to/homebrew-tap"
