#!/bin/bash
# Sandbox for testing cleaning safely: an APFS clone of the real CapCut data that the Debug build points at.
#
#   Scripts/dev-sandbox.sh setup    clone the real data, except Projects, into ~/capcut-sandbox-data (replaces an older sandbox)
#   Scripts/dev-sandbox.sh reset    same as setup: throw the sandbox away (fake files too) and clone again
#   Scripts/dev-sandbox.sh fill     add ~700 MB of fake cache (random 5 MB files) inside the sandbox's Cache
#   Scripts/dev-sandbox.sh run      build Debug and run it on the sandbox (marked "SANDBOX" in the UI)
#                                   e.g. APP_DEBUG_PANEL_SIZE=360x300 Scripts/dev-sandbox.sh run  (panel size, 280-420 x 240-440)
#   Scripts/dev-sandbox.sh status   sizes of the sandbox and of the real data; changes nothing
#
# The real data is only ever read (cp is its source); its Projects folder is never read or copied, only
# skipped by name. The only thing this script removes is the sandbox folder: it is moved to the macOS Trash
# by Finder, never deleted outright, and only after it is checked to be exactly ~/capcut-sandbox-data, a
# real folder (not a symlink), owned by you and created by this script; `fill` writes only inside its Cache
# folder. No paths are taken from arguments or the environment.
set -euo pipefail

usage() {
    sed -n '4,9p' "$0" | sed 's/^# //'
    exit 2
}

fail() {
    echo "dev-sandbox: $*" >&2
    exit 1
}

[ $# -eq 1 ] || usage
COMMAND="$1"

# Home folder from the directory service, not from $HOME, so a changed environment cannot redirect anything.
USER_NAME="$(id -un)"
HOME_DIR="$(dscl . -read "/Users/$USER_NAME" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
case "$HOME_DIR" in
    /Users/?*) ;;
    *) fail "unexpected home folder '$HOME_DIR', refusing to run" ;;
esac
[ "$HOME_DIR" = "${HOME:-}" ] || fail "\$HOME (${HOME:-unset}) differs from the account's home ($HOME_DIR), refusing to run"
[ -d "$HOME_DIR" ] && [ ! -L "$HOME_DIR" ] || fail "home folder $HOME_DIR is missing or a symlink"

readonly SANDBOX="$HOME_DIR/capcut-sandbox-data"
readonly EXPECTED_SANDBOX="/Users/$USER_NAME/capcut-sandbox-data"
readonly REAL_DATA="$HOME_DIR/Movies/CapCut/User Data"
readonly MARKER=".dev-sandbox"

# Runs again right before every write or delete; any surprise stops the script.
check_sandbox_path() {
    [ "$SANDBOX" = "$EXPECTED_SANDBOX" ] || fail "sandbox path '$SANDBOX' is not exactly ~/capcut-sandbox-data"
    case "$SANDBOX" in
        *..* | *//* | */ | *' '*) fail "sandbox path '$SANDBOX' is not canonical" ;;
    esac
    [ ! -L "$SANDBOX" ] || fail "$SANDBOX is a symlink, refusing to touch it"
}

# The sandbox exists and is ours: a real folder, owned by this user, with the marker, resolving to itself.
require_own_sandbox() {
    check_sandbox_path
    [ -d "$SANDBOX" ] || fail "$SANDBOX exists but is not a folder, refusing to touch it"
    [ -O "$SANDBOX" ] || fail "$SANDBOX is not owned by $USER_NAME, refusing to touch it"
    [ -f "$SANDBOX/$MARKER" ] || fail "$SANDBOX was not created by this script (no $MARKER inside); remove it yourself if it is junk"
    local resolved
    resolved="$(cd "$SANDBOX" && pwd -P)"
    [ "$resolved" = "$EXPECTED_SANDBOX" ] || fail "$SANDBOX resolves to $resolved, refusing"
}

remove_old_sandbox() {
    check_sandbox_path
    [ -e "$SANDBOX" ] || return 0
    require_own_sandbox
    echo "Moving old sandbox $EXPECTED_SANDBOX to the Trash"
    # The path goes to AppleScript as an argument, never spliced into the script text.
    if ! osascript - "$EXPECTED_SANDBOX" >/dev/null <<'APPLESCRIPT'
on run argv
    set sandboxItem to POSIX file (item 1 of argv) as alias
    tell application "Finder" to delete sandboxItem
end run
APPLESCRIPT
    then
        fail "could not move $EXPECTED_SANDBOX to the Trash; delete it yourself in Finder, then run setup again"
    fi
    [ ! -e "$SANDBOX" ] || fail "$EXPECTED_SANDBOX is still there; delete it yourself in Finder, then run setup again"
}

setup() {
    [ -d "$REAL_DATA" ] || fail "no real data at $REAL_DATA, nothing to clone (open CapCut once first)"
    [ ! -L "$REAL_DATA" ] || fail "$REAL_DATA is a symlink, refusing to clone it"
    if pgrep -xq CapCut; then
        echo "warning: CapCut is running; the clone may catch files mid-write" >&2
    fi
    remove_old_sandbox
    check_sandbox_path
    [ ! -e "$SANDBOX" ] || fail "$SANDBOX still exists after removal"
    echo "Cloning (APFS clone, no extra disk space) $REAL_DATA -> $SANDBOX, except Projects"
    mkdir "$SANDBOX"
    date "+created %Y-%m-%d %H:%M:%S by Scripts/dev-sandbox.sh" > "$SANDBOX/$MARKER"
    # Only the top level of User Data is listed. Projects (any letter case) is skipped by name:
    # never read, listed or copied (CLAUDE.md, rule 9).
    local entry name
    shopt -s dotglob nullglob
    for entry in "$REAL_DATA"/*; do
        name="$(basename "$entry")"
        if [ "$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')" = "projects" ]; then
            continue
        fi
        [ ! -L "$entry" ] || { echo "  skipping symlink $name"; continue; }
        # -c: clonefile(2). Fails instead of making a full copy when cloning is not possible.
        cp -c -R "$entry" "$SANDBOX/" || fail "APFS clone of $name failed (is the home folder on APFS?)"
    done
    shopt -u dotglob nullglob
    [ ! -e "$SANDBOX/Projects" ] || fail "Projects ended up in the sandbox, stopping"
    status
}

# Fake cache: folder name and size in MB (5 MB random files). All are folders CapCut lets us clean.
readonly FAKE_CACHE="effect:200 prerender:150 segmentPrerenderCache:120 image:80 VENetworkPlayer:60 RemuxCache:40 frameThumbnail:20 music:15 audioWave:10"

fill() {
    [ -e "$SANDBOX" ] || fail "no sandbox yet, run: Scripts/dev-sandbox.sh setup"
    require_own_sandbox
    local cache="$EXPECTED_SANDBOX/Cache"
    [ ! -L "$cache" ] || fail "$cache is a symlink, refusing"
    mkdir -p "$cache"
    [ "$(cd "$cache" && pwd -P)" = "$cache" ] || fail "$cache does not resolve to itself, refusing"
    local entry name megabytes folder index file total=0
    for entry in $FAKE_CACHE; do
        name="${entry%%:*}"
        megabytes="${entry##*:}"
        case "$name" in
            *[!A-Za-z]*) fail "bad folder name '$name'" ;;
        esac
        folder="$cache/$name"
        [ ! -L "$folder" ] || fail "$folder is a symlink, refusing"
        mkdir -p "$folder"
        [ "$(cd "$folder" && pwd -P)" = "$folder" ] || fail "$folder does not resolve to itself, refusing"
        index=1
        while [ $((index * 5)) -le "$megabytes" ]; do
            file="$folder/dev-sandbox-fake-$index.bin"
            [ ! -L "$file" ] || fail "$file is a symlink, refusing"
            dd if=/dev/urandom of="$file" bs=1048576 count=5 2>/dev/null
            index=$((index + 1))
        done
        total=$((total + megabytes))
        echo "  $name: $megabytes MB"
    done
    echo "Fake cache: $total MB in $cache"
    status
}

size_of() {
    if [ -d "$1" ]; then du -sh -I Projects "$1" 2>/dev/null | awk '{print $1}'; else echo "нет"; fi
}

status() {
    echo "Песочница: $(size_of "$SANDBOX"), Cache $(size_of "$SANDBOX/Cache")  $SANDBOX"
    echo "Реальные:  $(size_of "$REAL_DATA"), Cache $(size_of "$REAL_DATA/Cache")  $REAL_DATA"
    echo "du shows clones at full size; a clone shares disk blocks with the real data until either side changes."
    if [ -d "$SANDBOX" ] && [ ! -f "$SANDBOX/$MARKER" ]; then
        echo "warning: $SANDBOX has no $MARKER, it was not made by this script" >&2
    fi
}

run() {
    check_sandbox_path
    [ -f "$SANDBOX/$MARKER" ] || fail "no sandbox yet, run: Scripts/dev-sandbox.sh setup"
    cd "$(dirname "$0")/.."
    if ! xcodebuild -version >/dev/null 2>&1; then
        for candidate in /Applications/Xcode.app "$HOME_DIR/Applications/Xcode.app"; do
            if [ -d "$candidate" ]; then
                export DEVELOPER_DIR="$candidate/Contents/Developer"
                break
            fi
        done
    fi
    xcodegen generate
    local derived="build/DerivedData"
    xcodebuild -project App.xcodeproj -scheme App -configuration Debug \
        -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO -quiet build
    local app name
    app="$(find "$derived/Build/Products/Debug" -maxdepth 1 -name '*.app' -print -quit)"
    [ -n "$app" ] || fail "built Debug .app not found"
    name="$(basename "$app" .app)"
    if pgrep -xq "$name"; then
        echo "warning: '$name' is already running; quit it so the two menu bar icons don't get mixed up" >&2
    fi
    echo "Running $app on $SANDBOX (Ctrl+C to quit)"
    APP_CAPCUT_USER_DATA="$SANDBOX" exec "$app/Contents/MacOS/$name"
}

case "$COMMAND" in
    setup | reset) setup ;;
    fill) fill ;;
    run) run ;;
    status) status ;;
    *) usage ;;
esac
