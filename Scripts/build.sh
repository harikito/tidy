#!/bin/bash
# xcodegen generate -> xcodebuild Release -> ad-hoc codesign -> .app in ./build -> build/Tidy-v<version>.zip
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck source=lib/finalize-app.sh
source Scripts/lib/finalize-app.sh
# shellcheck source=lib/move-to-trash.sh
source Scripts/lib/move-to-trash.sh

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
# never deleted outright (see lib/move-to-trash.sh).
move_to_trash "$APP_DST" "build"
cp -R "$APP_SRC" "$APP_DST"

finalize_app "$APP_DST"
codesign -dv "$APP_DST" 2>&1
echo "Built: $APP_DST"

# Zip for testers. ditto keeps permissions/symlinks; --norsrc/--noextattr avoid AppleDouble files that break the signature.
# The zip is ad-hoc signed, not notarized: a browser/AirDrop download still gets a quarantine flag.
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_DST/Contents/Info.plist")
ZIP="build/Tidy-v$VERSION.zip"
# The previous zip of the same version goes to the Trash too, never deleted outright.
move_to_trash "$ZIP" "zip"
ditto -c -k --keepParent --norsrc --noextattr "$APP_DST" "$ZIP"
echo "Packaged: $ZIP"
