#!/bin/bash
# Shared by build scripts: moves a previous build artifact to the macOS Trash via Finder, never deletes it outright.
# The path is passed to AppleScript as an argument, never spliced into the script text.
# Usage: move_to_trash <path> <what, for the error message>
# A missing path is fine (nothing to do). If the move fails or the path is still there, prints an error and exits 1.

move_to_trash() {
    local target="$1" what="$2"
    [ -e "$target" ] || [ -L "$target" ] || return 0
    case "$target" in
        /*) ;;
        *) target="$PWD/$target" ;;
    esac
    if ! osascript - "$target" >/dev/null <<'APPLESCRIPT'
on run argv
    set oldItem to POSIX file (item 1 of argv) as alias
    tell application "Finder" to delete oldItem
end run
APPLESCRIPT
    then
        echo "error: could not move the old $what $1 to the Trash; delete it yourself in Finder, then run again" >&2
        exit 1
    fi
    if [ -e "$target" ] || [ -L "$target" ]; then
        echo "error: the old $what $1 is still there; delete it yourself in Finder, then run again" >&2
        exit 1
    fi
}
