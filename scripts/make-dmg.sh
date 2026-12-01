#!/bin/bash
# Packs Atoll.app into a compressed disk image: the app, a shortcut to
# /Applications to drag it onto, and the Atoll icon on the volume. The
# window opens laid out like other Mac installers: icon view, no toolbar,
# Atoll on the left, an arrow (Atoll/Resources/DmgBackground.svg),
# Applications on the right.
#
#   scripts/make-dmg.sh [path/to/Atoll.app] [OUT.dmg]
#
# ATOLL_SIGN_IDENTITY signs the image too (needed before notarizing it).
# Finder writes the window layout, so the first run asks to let your
# terminal control Finder (System Settings › Privacy & Security ›
# Automation).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-$ROOT/.build/release/Build/Products/Release/Atoll.app}"
DMG="${2:-$ROOT/dist/Atoll.dmg}"
VOLUME="Atoll"

[ -d "$APP" ] || { echo "error: no app at $APP (build Release first)" >&2; exit 1; }
mkdir -p "$(dirname "$DMG")"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/atoll-dmg.XXXXXX")"
MOUNT=""
cleanup() {
  [ -n "$MOUNT" ] && [ -d "$MOUNT" ] && hdiutil detach "$MOUNT" -quiet -force 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT

# Stage, then make a writable image a little larger than the app.
STAGE="$WORK/stage"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Atoll.app"
ln -s /Applications "$STAGE/Applications"
SIZE_MB=$(( $(du -sm "$STAGE" | cut -f1) + 20 ))
hdiutil create -quiet -volname "$VOLUME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -size "${SIZE_MB}m" "$WORK/rw.dmg"

# Window background: 1x and 2x renders in one TIFF, so it is sharp on
# Retina screens.
swiftc -O "$ROOT/tools/svg2png.swift" -o "$WORK/svg2png"
"$WORK/svg2png" "$ROOT/Atoll/Resources/DmgBackground.svg" "$WORK/bg.png" 600x400
"$WORK/svg2png" "$ROOT/Atoll/Resources/DmgBackground.svg" "$WORK/bg@2x.png" 1200x800
tiffutil -cathidpicheck "$WORK/bg.png" "$WORK/bg@2x.png" -out "$WORK/background.tiff" 2>/dev/null

# Finder only scripts volumes it can see, so attach under /Volumes (no
# -nobrowse). Refuse to run if another "Atoll" volume would be confused
# with this one.
if [ -e "/Volumes/$VOLUME" ]; then
  echo "error: /Volumes/$VOLUME is already mounted; eject it first" >&2
  exit 1
fi
MOUNT="/Volumes/$VOLUME"
hdiutil attach -quiet -noautoopen -mountpoint "$MOUNT" "$WORK/rw.dmg"

# Volume icon: .VolumeIcon.icns at the root plus the custom-icon flag.
cp "$APP/Contents/Resources/AppIcon.icns" "$MOUNT/.VolumeIcon.icns"
SetFile -c icnC "$MOUNT/.VolumeIcon.icns"
SetFile -a C "$MOUNT"
mkdir "$MOUNT/.background"
cp "$WORK/background.tiff" "$MOUNT/.background/background.tiff"

# Bounds are the window frame; the extra 28 pt is the title bar, leaving a
# 600×400 content area that matches the background. Finder only saves icon
# view options (size, arrangement, background) to .DS_Store after the view
# changes on a window it has opened before, hence the open, close and hop
# through list view.
osascript <<OSA
tell application "Finder"
  tell disk "$VOLUME"
    open
    set current view of container window to icon view
    close
    delay 1
    open
    set current view of container window to list view
    delay 1
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set pathbar visible of container window to false
    set the bounds of container window to {200, 120, 800, 548}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 128
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Atoll.app" of container window to {150, 180}
    set position of item "Applications" of container window to {450, 180}
    update without registering applications
    delay 2
    close
  end tell
end tell
OSA

# Finder writes .DS_Store lazily; wait until it holds the background.
for _ in $(seq 1 20); do
  grep -q background.tiff "$MOUNT/.DS_Store" 2>/dev/null && break
  sleep 0.5
done
grep -q background.tiff "$MOUNT/.DS_Store" 2>/dev/null \
  || { echo "error: Finder did not save the window layout" >&2; exit 1; }
rm -rf "$MOUNT/.fseventsd" "$MOUNT/.Trashes"
sync
hdiutil detach -quiet "$MOUNT"
MOUNT=""

rm -f "$DMG"
hdiutil convert -quiet "$WORK/rw.dmg" -format ULFO -o "$DMG"

IDENTITY="${ATOLL_SIGN_IDENTITY:-}"
if [ -n "$IDENTITY" ] && [ "$IDENTITY" != "-" ]; then
  codesign --force --sign "$IDENTITY" --timestamp "$DMG"
  codesign --verify --strict "$DMG"
fi
hdiutil verify -quiet "$DMG"
echo "dmg: $DMG ($(du -h "$DMG" | cut -f1))"
