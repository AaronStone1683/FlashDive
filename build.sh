#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${1:-build/FlashDive.app}"
dir="$app/Contents"
if [[ -e "$HOME/Applications/Glide.app" && "$app" -ef "$HOME/Applications/Glide.app" ]] ||
    [[ -e "$HOME/Applications/FlashDive.app" && "$app" -ef "$HOME/Applications/FlashDive.app" ]] ||
    [[ -f "$dir/Info.plist" && "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dir/Info.plist" 2>/dev/null)" == dev.glide.macos.local ]]; then
    echo '请用 ./install-local.sh 更新本机版，避免替换为临时签名。' >&2
    exit 1
fi
mkdir -p "$dir/MacOS" "$dir/Resources"
cp Info.plist "$dir/"
mkdir -p "$dir/Resources/Chrome"
cp Chrome/* "$dir/Resources/Chrome/"
cp Tools/install-chrome.sh "$dir/Resources/"
./compiler.sh -O -target arm64-apple-macosx15.0 Sources/NativeFrames.swift Tools/ChromeHost/main.swift -o "$dir/MacOS/FlashDiveChrome"
codesign --force --sign - "$dir/MacOS/FlashDiveChrome"
# An ordinary build must never inherit a previous release's invite pack.
rm -f "$dir/Resources/Invites.glidepack"
pack="${FLASHDIVE_INVITE_PACK:-${GLIDE_INVITE_PACK:-}}"
if [[ -n "$pack" ]]; then
    install -m 644 "$pack" "$dir/Resources/Invites.glidepack"
fi
cp Resources/sensevoice.py "$dir/Resources/"
cp Assets/*.png Assets/Sketches.json Assets/FluentEmoji-LICENSE.txt "$dir/Resources/"
cp AppIcon.icns "$dir/Resources/"
./compiler.sh -swift-version 5 -O -whole-module-optimization -target arm64-apple-macosx15.0 Sources/*.swift -o "$dir/MacOS/FlashDive"
./compiler.sh -O -target arm64-apple-macosx15.0 Tests/Target.swift -o "$dir/MacOS/DiveTarget"
codesign --force --sign - "$dir/MacOS/DiveTarget"
codesign --force --sign - "$app"
# Incremental builds replace nested files without changing the outer bundle's
# mtime. Finder can then reuse the previous icon after a drag-install.
touch -m "$app"
codesign --verify --strict "$app"
