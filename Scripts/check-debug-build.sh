#!/bin/bash
# Compiles the Debug configuration (Debug-only code in App/ is not covered by `swift test` or Release).
# Used by the local pre-commit hook when staged changes touch App/.
set -euo pipefail
cd "$(dirname "$0")/.."
if ! xcodebuild -version >/dev/null 2>&1; then
    for candidate in /Applications/Xcode.app "$HOME/Applications/Xcode.app"; do
        if [ -d "$candidate" ]; then
            export DEVELOPER_DIR="$candidate/Contents/Developer"
            break
        fi
    done
fi
xcodegen generate >/dev/null
xcodebuild -project App.xcodeproj -scheme App -configuration Debug \
    -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO -quiet build
