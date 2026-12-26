#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
mode=release
if [[ "$#" -gt 0 && "$1" == "--debug" ]]; then mode=debug; shift; fi
swift build -c "$mode" -j 4
bin=$(swift build -c "$mode" --show-bin-path)
mkdir -p dist
name="Ledgerline"
identifier="ca.advay.ledgerline"
tool="ledger"
if [[ $mode == debug ]]; then
    name="Ledgerline Debug"
    identifier="ca.advay.ledgerline.debug"
    tool="ledger-debug"
fi

# Always assemble a clean bundle. A previous SwiftPM checkout can have
# read-only resources, and stale files would invalidate the signed app.
work=$(mktemp -d "$PWD/dist/.build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/$name.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$bin/Ledgerline" "$contents/MacOS/Ledgerline"
cp "$bin/ledger" "$work/$tool"
cp scripts/Info.plist "$contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $identifier" "$contents/Info.plist"
install -m 0644 docs/ZIPFoundation-LICENSE.txt "$contents/Resources/"
if [[ -d "$bin/ZIPFoundation_ZIPFoundation.bundle" ]]; then
    ditto "$bin/ZIPFoundation_ZIPFoundation.bundle" "$contents/Resources/ZIPFoundation_ZIPFoundation.bundle"
fi
if [[ ! -f .build/Ledgerline.icns || scripts/icon.swift -nt .build/Ledgerline.icns ]]; then
    swift scripts/icon.swift .build/Ledgerline.iconset
    iconutil -c icns .build/Ledgerline.iconset -o .build/Ledgerline.icns
fi
cp .build/Ledgerline.icns "$contents/Resources/"
plutil -lint "$contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --deep "$app"

# Copy to the destination volume first and keep the last version until
# verification succeeds. Never merge a new bundle into a running executable.
function publish_ledgerline {
    local destination="$1" prior=""
    if [[ -L "$destination" ]]; then echo "Refusing to replace a symbolic link at $destination"; return 1; fi
    if [[ -e "$destination" ]]; then
        local existing
        existing=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist")
        [[ "$existing" == "$identifier" ]] || { echo "Another app already occupies $destination."; return 1; }
    fi
    local stage
    stage=$(mktemp -d "$(dirname "$destination")/.install.XXXXXXXX")
    ditto "$app" "$stage/next.app"
    codesign --verify --strict --deep "$stage/next.app"
    if [[ -e "$destination" ]]; then
        prior="$stage/previous.app"
        mv "$destination" "$prior"
    fi
    if ! mv "$stage/next.app" "$destination" || ! codesign --verify --strict --deep "$destination"; then
        if [[ -e "$destination" ]]; then mv "$destination" "$stage/failed.app"; fi
        if [[ -n "$prior" ]]; then mv "$prior" "$destination"; fi
        echo "Failed to install $destination. Staging files remain in $stage."
        return 1
    fi
    if [[ -n "$prior" ]]; then rm -rf "$prior"; fi
    rmdir "$stage"
    printf '%s\n' "$destination"
}
publish_ledgerline "$PWD/dist/$name.app"
mv -f "$work/$tool" "$PWD/dist/$tool"
if [[ "$#" -gt 0 && "$1" == "--install" && "$mode" == release ]]; then
    mkdir -p "$HOME/Applications"
    publish_ledgerline "$HOME/Applications/Ledgerline.app"
fi
