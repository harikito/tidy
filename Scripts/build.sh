#!/bin/bash
# xcodegen generate -> xcodebuild Release -> ad-hoc codesign -> .app in ./build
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
# Only ever replaces the copy this script made inside ./build.
rm -r "$APP_DST" 2>/dev/null || true
cp -R "$APP_SRC" "$APP_DST"

finalize_app "$APP_DST"
codesign -dv "$APP_DST" 2>&1
echo "Built: $APP_DST"
