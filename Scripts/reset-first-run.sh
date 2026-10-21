#!/bin/bash
# Resets the app's first-run state (welcome window, hints, settings) by deleting
# ONLY its UserDefaults domain. Takes no path arguments and touches no files.
# Quit the app before running this.
set -euo pipefail

cd "$(dirname "$0")/.."

BUNDLE_ID=$(sed -n 's/^[[:space:]]*APP_BUNDLE_ID:[[:space:]]*"\{0,1\}\([^"#]*[^"# ]\)"\{0,1\}.*$/\1/p' project.yml | head -n 1)
if [ -z "$BUNDLE_ID" ]; then
    echo "error: APP_BUNDLE_ID not found in project.yml" >&2
    exit 1
fi

if defaults read "$BUNDLE_ID" >/dev/null 2>&1; then
    defaults delete "$BUNDLE_ID"
    echo "Reset first-run flags for $BUNDLE_ID"
else
    echo "Nothing to reset: no saved defaults for $BUNDLE_ID"
fi
