#!/bin/bash
# READ-ONLY measurement of CapCut folders. Modifies and deletes nothing,
# except writing the report to docs/research/capcut-paths.md.
# Never enters any "Projects" folder (rule 9 in CLAUDE.md): du skips it with -I, find prunes it.
set -uo pipefail

cd "$(dirname "$0")/.."
OUT="docs/research/capcut-paths.md"

# Candidate roots (case-insensitive), search depth up to 3 levels.
roots=()
add_root() { [ -d "$1" ] && roots+=("$1"); }

add_root "$HOME/Movies/CapCut"
add_root "$HOME/Library/Application Support/CapCut"
while IFS= read -r p; do add_root "$p"; done < <(
    find "$HOME/Library/Containers" -maxdepth 3 -type d -iname '*capcut*' 2>/dev/null)
while IFS= read -r p; do add_root "$p"; done < <(
    find "$HOME/Library/Caches" -maxdepth 3 -type d -iname '*capcut*' 2>/dev/null)

# Deduplicate preserving order.
unique=()
for r in "${roots[@]:-}"; do
    [ -z "$r" ] && continue
    skip=0
    for u in "${unique[@]:-}"; do [ "$u" = "$r" ] && skip=1 && break; done
    [ $skip -eq 0 ] && unique+=("$r")
done

{
    echo "# CapCut paths"
    echo
    echo "- Date: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "- macOS: $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
    echo
    if [ ${#unique[@]} -eq 0 ]; then
        echo "No CapCut folders found."
    fi
    for r in "${unique[@]:-}"; do
        [ -z "$r" ] && continue
        echo "## $r"
        echo
        echo "Total: $(du -sh -I Projects "$r" 2>/dev/null | cut -f1)"
        echo
        echo '```'
        du -h -d 2 -I Projects "$r" 2>/dev/null | sort -rh | head -40
        echo '```'
        echo
    done
    echo "## Project description files (first 30 paths, no contents)"
    echo
    echo '```'
    for r in "${unique[@]:-}"; do
        [ -z "$r" ] && continue
        find "$r" -maxdepth 6 -name Projects -prune -o -type f -name '*.json' -print 2>/dev/null
    done | head -30
    echo '```'
} > "$OUT"

echo "Report written to $OUT"
