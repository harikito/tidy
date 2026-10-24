#!/bin/bash
# READ-ONLY. Sizes of every folder in User Data/Cache. Never touches User Data/Projects (rule 9 in CLAUDE.md).
# Modifies nothing except the report file.
set -uo pipefail

cd "$(dirname "$0")/.."
USER_DATA="$HOME/Movies/CapCut/User Data"
CACHE="$USER_DATA/Cache"
CACHE_OUT="docs/research/capcut-cache-folders.md"
STAMP="$(date '+%Y-%m-%d %H:%M:%S') / macOS $(sw_vers -productVersion)"

{
    echo "# CapCut Cache subfolders (du -sk, largest first)"
    echo
    echo "- Generated: $STAMP"
    echo "- Source: \`$CACHE\`"
    echo
    if [ ! -d "$CACHE" ]; then
        echo "Folder not found."
    else
        echo "| KB | Folder |"
        echo "|---:|---|"
        find "$CACHE" -mindepth 1 -maxdepth 1 -print0 2>/dev/null \
            | xargs -0 du -sk 2>/dev/null \
            | sort -rn \
            | while IFS=$'\t' read -r kb path; do echo "| $kb | $(basename "$path") |"; done
    fi
} > "$CACHE_OUT"

echo "Wrote $CACHE_OUT"
