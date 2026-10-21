#!/bin/bash
# READ-ONLY. Lists CapCut draft projects (name, mtime, size, first-level file names, no contents)
# and sizes of every folder in User Data/Cache. Modifies nothing except the two report files.
set -uo pipefail

cd "$(dirname "$0")/.."
USER_DATA="$HOME/Movies/CapCut/User Data"
DRAFTS="$USER_DATA/Projects/com.lveditor.draft"
CACHE="$USER_DATA/Cache"
PROJECTS_OUT="docs/research/capcut-projects.md"
CACHE_OUT="docs/research/capcut-cache-folders.md"
STAMP="$(date '+%Y-%m-%d %H:%M:%S') / macOS $(sw_vers -productVersion)"

{
    echo "# CapCut projects (first level only, no file contents)"
    echo
    echo "- Generated: $STAMP"
    echo "- Source: \`$DRAFTS\`"
    echo
    if [ ! -d "$DRAFTS" ]; then
        echo "Folder not found."
    else
        echo "## Siblings in Projects/"
        echo
        echo '```'
        ls -1A "$USER_DATA/Projects" 2>/dev/null
        echo '```'
        echo
        find "$DRAFTS" -mindepth 1 -maxdepth 1 -print0 2>/dev/null | while IFS= read -r -d '' item; do
            name="$(basename "$item")"
            mtime="$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$item" 2>/dev/null)"
            size_kb="$(du -sk "$item" 2>/dev/null | cut -f1)"
            kind="file"; [ -L "$item" ] && kind="symlink"; [ -d "$item" ] && [ ! -L "$item" ] && kind="dir"
            echo "## $name"
            echo
            echo "- kind: $kind"
            echo "- mtime: $mtime"
            echo "- size: ${size_kb:-?} KB"
            if [ "$kind" = "dir" ]; then
                echo "- first-level entries:"
                echo '```'
                ls -1A "$item" 2>/dev/null
                echo '```'
            fi
            echo
        done
    fi
} > "$PROJECTS_OUT"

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

echo "Wrote $PROJECTS_OUT and $CACHE_OUT"
