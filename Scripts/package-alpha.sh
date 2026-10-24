#!/bin/bash
# Clean universal Release build -> ad-hoc sign -> verify -> dist/<Name>-alpha-<version>+<build>.zip (+ .sha256)
# and dist/<Name>.dmg (drag-and-drop installer, see Scripts/make-dmg.sh).
# Usage: Scripts/package-alpha.sh [--allow-dirty]
# Version = MARKETING_VERSION from project.yml; build number = git commit count.
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck source=lib/finalize-app.sh
source Scripts/lib/finalize-app.sh

ALLOW_DIRTY=0
for arg in "$@"; do
    case "$arg" in
        --allow-dirty) ALLOW_DIRTY=1 ;;
        *) echo "usage: $0 [--allow-dirty]" >&2; exit 2 ;;
    esac
done

DIRTY=""
if [ -n "$(git status --porcelain)" ]; then
    if [ "$ALLOW_DIRTY" -eq 0 ]; then
        echo "error: uncommitted changes; commit them or pass --allow-dirty" >&2
        git status --short >&2
        exit 1
    fi
    DIRTY="-dirty"
    echo "warning: building with uncommitted changes (--allow-dirty)" >&2
fi

yml_value() {
    sed -n "s/^[[:space:]]*$1:[[:space:]]*\"\{0,1\}\([^\"#]*[^\"# ]\)\"\{0,1\}[[:space:]]*\(#.*\)\{0,1\}$/\1/p" project.yml | head -n 1
}

VERSION=$(yml_value MARKETING_VERSION)
DISPLAY_NAME=$(yml_value APP_DISPLAY_NAME)
if [ -z "$VERSION" ] || [ -z "$DISPLAY_NAME" ]; then
    echo "error: MARKETING_VERSION / APP_DISPLAY_NAME not found in project.yml" >&2
    exit 1
fi
BUILD=$(git rev-list --count HEAD)
FILE_NAME="${DISPLAY_NAME// /-}"
PACKAGE="${FILE_NAME}-alpha-${VERSION}+${BUILD}${DIRTY}"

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

# Fresh derived data on every run = clean build, and nothing gets deleted.
DERIVED=$(mktemp -d -t alpha-derived)
xcodebuild -project App.xcodeproj -scheme App -configuration Release \
    -derivedDataPath "$DERIVED" ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" \
    CURRENT_PROJECT_VERSION="$BUILD" CODE_SIGNING_ALLOWED=NO build

APP_SRC=$(find "$DERIVED/Build/Products/Release" -maxdepth 1 -name '*.app' -print -quit)
if [ -z "$APP_SRC" ]; then
    echo "error: built .app not found" >&2
    exit 1
fi

STAGE=$(mktemp -d -t alpha-stage)
PKG_DIR="$STAGE/$PACKAGE"
mkdir -p "$PKG_DIR"
APP="$PKG_DIR/$(basename "$APP_SRC")"
ditto "$APP_SRC" "$APP"

ARCHS_FOUND=$(lipo -archs "$APP/Contents/MacOS/$(basename "$APP" .app)")
case "$ARCHS_FOUND" in
    *arm64*x86_64* | *x86_64*arm64*) ;;
    *) echo "error: binary is not universal (archs: $ARCHS_FOUND)" >&2; exit 1 ;;
esac

finalize_app "$APP"
codesign -dv --verbose=4 "$APP" 2>&1

# README-FIRST ships next to the app; placeholders are filled in the staged copy only.
sed -e "s/@APP_NAME@/$DISPLAY_NAME/g" -e "s/@VERSION@/$VERSION+$BUILD/g" \
    docs/README-FIRST.txt > "$PKG_DIR/README-FIRST.txt"

mkdir -p dist
ZIP="dist/$PACKAGE.zip"
# ditto keeps permissions/symlinks; --norsrc/--noextattr avoid AppleDouble (._*) files that break the signature.
ditto -c -k --keepParent --norsrc --noextattr "$PKG_DIR" "$ZIP"

# Re-verify the signature from the zip exactly as a tester would extract it.
VERIFY=$(mktemp -d -t alpha-verify)
ditto -x -k "$ZIP" "$VERIFY"
codesign --verify --deep --strict "$VERIFY/$PACKAGE/$(basename "$APP")"
[ -x "$VERIFY/$PACKAGE/$(basename "$APP")/Contents/MacOS/$(basename "$APP" .app)" ] || { echo "error: executable bit lost in zip" >&2; exit 1; }
(cd dist && shasum -a 256 "$PACKAGE.zip" > "$PACKAGE.zip.sha256")

# Drag-and-drop installer from the same signed app; "tidy" -> "Tidy.dmg".
DMG_NAME="$(printf '%s' "${DISPLAY_NAME:0:1}" | tr '[:lower:]' '[:upper:]')${DISPLAY_NAME:1}"
DMG="dist/$DMG_NAME.dmg"
Scripts/make-dmg.sh "$APP" "$DMG" "$DMG_NAME"

# dist/<Name>.dmg is always the latest build; every build is also kept under dist/releases/<version>+<build>/.
ARCHIVE="dist/releases/${VERSION}+${BUILD}${DIRTY}"
mkdir -p "$ARCHIVE"
cp "$DMG" "$ARCHIVE/$DMG_NAME.dmg"
cp "$ZIP" "$ZIP.sha256" "$ARCHIVE/"

echo
echo "Package: $ZIP ($(du -h "$ZIP" | cut -f1))"
cat "dist/$PACKAGE.zip.sha256"
echo "Installer: $DMG ($(du -h "$DMG" | cut -f1))"
echo "Archive: $ARCHIVE"
