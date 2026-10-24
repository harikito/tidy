#!/bin/bash
# READ-ONLY survey of Adobe / DaVinci Resolve / Final Cut Pro cache locations.
# Modifies and deletes nothing, except writing the report to docs/research/editors-paths.md.
# Never opens project files (.prproj .aep .drp .fcpbundle contents, Resolve DB):
# only app Info.plist, directory names and `du` sizes of known cache folders.
set -uo pipefail

cd "$(dirname "$0")/.."
OUT="docs/research/editors-paths.md"
H="$HOME"

size() { du -sh "$1" 2>/dev/null | cut -f1; }
probe() { # label path
    if [ -e "$2" ]; then echo "- FOUND   $1: \`$2\` — $(size "$2")"; else echo "- missing $1: \`$2\`"; fi
}
subdirs() { # depth-1 directory names with sizes (cache dirs only)
    [ -d "$1" ] || return 0
    du -h -d 1 "$1" 2>/dev/null | sort -rh | head -25
}
appinfo() { # app bundle path
    local p="$1"
    [ -d "$p" ] || return 0
    echo "- \`$p\`: id=$(defaults read "$p/Contents/Info" CFBundleIdentifier 2>/dev/null)" \
         "version=$(defaults read "$p/Contents/Info" CFBundleShortVersionString 2>/dev/null)"
}

{
    echo "# Editors: cache path survey (read-only)"
    echo
    echo "- Date: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "- macOS: $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
    echo "- Script: \`Scripts/measure-editors.sh\`"
    echo

    echo "## Installed apps"
    echo
    echo '```'
    for a in /Applications/Adobe*/*.app /Applications/Adobe*.app /Applications/DaVinci*/*.app \
             /Applications/DaVinci*.app "/Applications/Final Cut Pro.app" \
             /Applications/Motion.app /Applications/Compressor.app; do
        appinfo "$a"
    done
    echo '```'
    echo
    echo "Adobe / Blackmagic folders in /Applications:"
    echo
    echo '```'
    ls -d /Applications/Adobe* /Applications/DaVinci* 2>/dev/null
    echo '```'
    echo

    echo "## Adobe (Premiere Pro, After Effects)"
    echo
    probe "Common root" "$H/Library/Application Support/Adobe/Common"
    probe "Media Cache Files" "$H/Library/Application Support/Adobe/Common/Media Cache Files"
    probe "Media Cache (DB)" "$H/Library/Application Support/Adobe/Common/Media Cache"
    probe "Peak files" "$H/Library/Application Support/Adobe/Common/Peak Files"
    probe "Caches/Adobe" "$H/Library/Caches/Adobe"
    probe "AE caches" "$H/Library/Caches/Adobe/After Effects"
    probe "Premiere app support" "$H/Library/Application Support/Adobe/Premiere Pro"
    probe "AE app support" "$H/Library/Application Support/Adobe/After Effects"
    probe "Media Encoder" "$H/Library/Application Support/Adobe/Adobe Media Encoder"
    probe "Documents/Adobe" "$H/Documents/Adobe"
    probe "Prefs" "$H/Library/Preferences/Adobe Premiere Pro Prefs"
    echo
    for d in "$H/Library/Application Support/Adobe/Common" "$H/Library/Caches/Adobe" \
             "$H/Library/Application Support/Adobe/Premiere Pro" \
             "$H/Library/Application Support/Adobe/After Effects"; do
        [ -d "$d" ] || continue
        echo "### $d (depth 1)"
        echo
        echo '```'
        subdirs "$d"
        echo '```'
        echo
    done
    echo "Adobe-related dirs in ~/Library/Caches and Application Support (names only):"
    echo
    echo '```'
    ls -d "$H"/Library/Caches/*dobe* "$H"/Library/Caches/com.adobe.* \
          "$H"/Library/Application\ Support/*dobe* 2>/dev/null
    echo '```'
    echo

    echo "## DaVinci Resolve"
    echo
    probe "Resolve support" "$H/Library/Application Support/Blackmagic Design/DaVinci Resolve"
    probe "Default CacheClip" "$H/Movies/CacheClip"
    probe "Library CacheClip" "$H/Library/Application Support/Blackmagic Design/DaVinci Resolve/CacheClip"
    probe "ProxyMedia" "$H/Movies/ProxyMedia"
    probe "Library caches" "$H/Library/Caches/Blackmagic Design"
    probe "Caches (bundle id)" "$H/Library/Caches/com.blackmagic-design.DaVinciResolve"
    probe "Preferences plist" "$H/Library/Preferences/com.blackmagic-design.DaVinciResolve.plist"
    probe "Shared DaVinci" "/Library/Application Support/Blackmagic Design/DaVinci Resolve"
    echo
    echo "Blackmagic dirs (names only; project DB never sized or opened):"
    echo
    echo '```'
    ls -d "$H"/Library/Application\ Support/Blackmagic* "$H"/Library/Caches/*lackmagic* \
          "$H"/Library/Caches/com.blackmagic* "$H"/Movies/*Cache* "$H"/Movies/*Proxy* 2>/dev/null
    ls "$H/Library/Application Support/Blackmagic Design/DaVinci Resolve" 2>/dev/null
    echo '```'
    echo

    echo "## Final Cut Pro"
    echo
    probe "App Support" "$H/Library/Application Support/Final Cut Pro"
    probe "Caches (bundle id)" "$H/Library/Caches/com.apple.FinalCut"
    probe "Preferences plist" "$H/Library/Preferences/com.apple.FinalCut.plist"
    probe "Containers" "$H/Library/Containers/com.apple.FinalCut"
    probe "Group container" "$H/Library/Group Containers/group.com.apple.FinalCut"
    probe "Movies/Final Cut Backups" "$H/Movies/Final Cut Backups"
    echo
    echo "Library bundles (.fcpbundle) — top-level size only; contents not opened:"
    echo
    echo '```'
    find "$H/Movies" -maxdepth 2 -name '*.fcpbundle' -prune -print 2>/dev/null \
        | while IFS= read -r b; do echo "$(size "$b")	$b"; done
    echo '```'
    echo
    echo "Mounted volumes (possible external scratch / library locations):"
    echo
    echo '```'
    ls /Volumes 2>/dev/null
    echo '```'
    echo
    echo "Spotlight counts of project files (paths not listed):"
    echo
    echo '```'
    for ext in fcpbundle prproj aep drp; do
        n=$(mdfind "kMDItemFSName == '*.$ext'" 2>/dev/null | wc -l | tr -d ' ')
        echo "*.$ext: $n"
    done
    echo '```'
} > "$OUT"

echo "Report written to $OUT"
