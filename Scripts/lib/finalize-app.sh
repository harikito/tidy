#!/bin/bash
# Shared by build.sh and package-alpha.sh. Source it, then call: finalize_app <path-to.app>
# Validates the bundle layout, checks that no Debug-only sandbox path leaked in, fixes executable bits,
# strips debug symbols, rejects personal paths, strips xattrs, ad-hoc signs and verifies.

finalize_app() {
    local app="$1"
    local plist="$app/Contents/Info.plist"

    plutil -lint "$plist" >/dev/null || { echo "error: invalid Info.plist" >&2; return 1; }

    local key value
    for key in CFBundleExecutable CFBundleIdentifier CFBundleName CFBundlePackageType; do
        value=$(/usr/libexec/PlistBuddy -c "Print :$key" "$plist" 2>/dev/null || true)
        if [ -z "$value" ] || [[ "$value" == *'$('* ]]; then
            echo "error: Info.plist key $key missing or unexpanded ('$value')" >&2
            return 1
        fi
    done
    local exe_name
    exe_name=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$plist")
    local exe="$app/Contents/MacOS/$exe_name"
    if [ ! -f "$exe" ]; then
        echo "error: CFBundleExecutable '$exe_name' not found in Contents/MacOS" >&2
        return 1
    fi

    # Executable bit on the main binary and any helper executables.
    chmod +x "$exe"
    if [ -d "$app/Contents/Frameworks" ]; then
        find "$app/Contents/Frameworks" -type f \( -name '*.dylib' -o -path '*/MacOS/*' \) -exec chmod +x {} +
    fi
    [ -x "$exe" ] || { echo "error: $exe is not executable" >&2; return 1; }

    # Test and sandbox roots are Debug-only (`#if DEBUG` in AppCore). `swift test` cannot build Release, so check
    # the shipped bundle here: the dev sandbox path must not be compiled in.
    if grep -rqa "capcut-sandbox-data" "$app"; then
        echo "error: Release build contains the dev sandbox path (capcut-sandbox-data); Debug-only code leaked" >&2
        return 1
    fi

    # Localized text: the app's own catalog and AppCore's resource bundle (Bundle.module) must both ship a compiled
    # English and Russian table, or the UI shows keys like panel.allClean.title. `swift test` cannot see the .app.
    local table count language
    for language in en ru; do
        for table in "$app/Contents/Resources/$language.lproj/Localizable.strings" \
            "$app/Contents/Resources/AppCore_AppCore.bundle/Contents/Resources/$language.lproj/Localizable.strings"; do
            if [ ! -f "$table" ]; then
                echo "error: compiled string table missing: ${table#"$app"/}" >&2
                return 1
            fi
            count=$(plutil -p "$table" | grep -c '=>' || true)
            if [ "$count" -eq 0 ]; then
                echo "error: compiled string table is empty: ${table#"$app"/}" >&2
                return 1
            fi
            echo "Strings OK: ${table#"$app"/} ($count keys)"
        done
    done

    # Quarantine/provenance/resource-fork leftovers invalidate the signature once the app is zipped.
    xattr -cr "$app"

    # Debug symbol paths carry the build machine's home folder and user name. Strip every Mach-O file before signing:
    # stripping afterwards would break the signature.
    local file
    while IFS= read -r -d '' file; do
        if /usr/bin/file -b "$file" | grep -q 'Mach-O'; then
            strip -S -x "$file"
        fi
    done < <(find "$app" -type f -print0)

    # Nothing personal may ship. The bare "/Users/" prefix is legitimate (DiagnosticsRedactor matches it), so only
    # a prefix followed by a name counts.
    local leaks
    leaks=$(LC_ALL=C grep -rlaiE '/Users/[A-Za-z0-9_]|ramazan' "$app" || true)
    if [ -n "$leaks" ]; then
        echo "error: home folder path or user name found in:" >&2
        echo "$leaks" >&2
        return 1
    fi

    codesign --force --deep --sign - "$app"
    codesign --verify --deep --strict --verbose=2 "$app"
    echo "Signed OK: $app (executable: $exe_name, archs: $(lipo -archs "$exe"))"
}
