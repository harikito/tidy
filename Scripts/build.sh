#!/bin/bash
# xcodegen generate -> xcodebuild Release -> ad-hoc codesign -> .app in ./build -> build/Tidy-v<version>.zip
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck source=lib/finalize-app.sh
source Scripts/lib/finalize-app.sh

# Fall back to a user-level Xcode if xcode-select points at Command Line Tools.
if ! xcodebuild -version >/dev/null 2>&1; then
    for candidate in /Applications/Xcode.app "$HOME/Applications/Xcode.app"; do
        if [ -d "$candidate" ]; then
            export DEVELOPER_DIR="$candidate/Contents/Developer"
            break
        fi
    done
fi

xcodegen generate

DERIVED="build/DerivedData"
xcodebuild -project App.xcodeproj -scheme App -configuration Release \
    -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO build

PRODUCTS="$DERIVED/Build/Products/Release"
APP_SRC=$(find "$PRODUCTS" -maxdepth 1 -name '*.app' -print -quit)
if [ -z "$APP_SRC" ]; then
    echo "error: built .app not found in $PRODUCTS" >&2
    exit 1
fi

APP_DST="build/$(basename "$APP_SRC")"
# Only ever replaces the copy this script made inside ./build. The old copy goes to the macOS Trash via Finder,
# never deleted outright; the path is passed to AppleScript as an argument, never spliced into the script text.
if [ -e "$APP_DST" ] || [ -L "$APP_DST" ]; then
    if ! osascript - "$PWD/$APP_DST" >/dev/null <<'APPLESCRIPT'
on run argv
    set oldApp to POSIX file (item 1 of argv) as alias
    tell application "Finder" to delete oldApp
end run
APPLESCRIPT
    then
        echo "error: could not move the old build $APP_DST to the Trash; delete it yourself in Finder, then run again" >&2
        exit 1
    fi
    if [ -e "$APP_DST" ] || [ -L "$APP_DST" ]; then
        echo "error: the old build $APP_DST is still there; delete it yourself in Finder, then run again" >&2
        exit 1
    fi
fi
cp -R "$APP_SRC" "$APP_DST"

finalize_app "$APP_DST"
codesign -dv "$APP_DST" 2>&1
echo "Built: $APP_DST"

# Zip for testers. ditto keeps permissions/symlinks; --norsrc/--noextattr avoid AppleDouble files that break the signature.
# The zip is ad-hoc signed, not notarized: a browser/AirDrop download still gets a quarantine flag.
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_DST/Contents/Info.plist")
ZIP="build/Tidy-v$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent --norsrc --noextattr "$APP_DST" "$ZIP"
echo "Packaged: $ZIP"
