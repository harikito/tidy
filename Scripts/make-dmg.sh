#!/bin/bash
# Packs an already signed .app into a drag-and-drop .dmg (app + Applications shortcut).
# Usage: Scripts/make-dmg.sh <path-to.app> <output.dmg> [volume-name]
# With `create-dmg` installed (brew install create-dmg) the window gets a background, arrow and icon layout.
# Without it, falls back to plain hdiutil: app + Applications symlink, default Finder layout.
# The app is copied with ditto, so the signature, permissions and symlinks survive; the result is verified.
set -euo pipefail

if [ $# -lt 2 ] || [ $# -gt 3 ]; then
    echo "usage: $0 <path-to.app> <output.dmg> [volume-name]" >&2
    exit 2
fi

cd "$(dirname "$0")/.."
# shellcheck source=lib/move-to-trash.sh
source Scripts/lib/move-to-trash.sh
APP="${1%/}"
DMG="$2"
APP_NAME=$(basename "$APP")
EXE_NAME=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist")
VOLNAME="${3:-${APP_NAME%.app}}"

[ -d "$APP" ] || { echo "error: $APP not found" >&2; exit 1; }
codesign --verify --deep --strict "$APP" || { echo "error: $APP is not validly signed; run finalize_app first" >&2; exit 1; }

WORK=$(mktemp -d -t make-dmg)
SRC="$WORK/src"
mkdir -p "$SRC"
ditto --norsrc --noextattr "$APP" "$SRC/$APP_NAME"

mkdir -p "$(dirname "$DMG")"
trap 'hdiutil detach "$WORK/verify" -quiet 2>/dev/null || true' EXIT

# create-dmg refuses to overwrite; the previous build artifact is regenerated, so move that single file to the Trash.
move_to_trash "$DMG" "disk image"

if command -v create-dmg >/dev/null 2>&1; then
    mkdir -p "$WORK/bg"
    swift Scripts/make-dmg-background.swift "$WORK/bg"
    create-dmg \
        --volname "$VOLNAME" \
        --background "$WORK/bg/background.png" \
        --window-pos 200 120 --window-size 540 380 \
        --icon-size 112 \
        --icon "$APP_NAME" 140 190 \
        --app-drop-link 400 190 \
        --hide-extension "$APP_NAME" \
        --no-internet-enable \
        "$DMG" "$SRC"
else
    echo "note: create-dmg not found, building a plain hdiutil image (no background/arrow)" >&2
    ln -s /Applications "$SRC/Applications"
    hdiutil create -volname "$VOLNAME" -srcfolder "$SRC" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG"
fi

# Verify: the image mounts, the app inside is still validly signed and executable, and the Applications link exists.
hdiutil verify "$DMG" -quiet
mkdir -p "$WORK/verify"
hdiutil attach "$DMG" -readonly -nobrowse -noautoopen -mountpoint "$WORK/verify" -quiet
MOUNTED="$WORK/verify/$APP_NAME"
codesign --verify --deep --strict "$MOUNTED" || { echo "error: signature broken inside dmg" >&2; exit 1; }
[ -x "$MOUNTED/Contents/MacOS/$EXE_NAME" ] || { echo "error: executable bit lost inside dmg" >&2; exit 1; }
[ -L "$WORK/verify/Applications" ] || { echo "error: Applications shortcut missing in dmg" >&2; exit 1; }
hdiutil detach "$WORK/verify" -quiet

echo "DMG: $DMG ($(du -h "$DMG" | cut -f1)), signature and executable bit verified"
