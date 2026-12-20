#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${1:-build/Glide.app}"
dir="$app/Contents"
if [[ -e "$HOME/Applications/Glide.app" && "$app" -ef "$HOME/Applications/Glide.app" ]] ||
    [[ -f "$dir/Info.plist" && "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dir/Info.plist" 2>/dev/null)" == dev.glide.macos.local ]]; then
    echo '请用 ./install-local.sh 更新本机版，避免替换为临时签名。' >&2
    exit 1
fi
mkdir -p "$dir/MacOS" "$dir/Resources"
cp Info.plist "$dir/"
# An ordinary build must never inherit a previous release's invite pack.
rm -f "$dir/Resources/Invites.glidepack"
if [[ -n "${GLIDE_INVITE_PACK:-}" ]]; then
    install -m 644 "$GLIDE_INVITE_PACK" "$dir/Resources/Invites.glidepack"
fi
cp Assets/*.png Assets/Sketches.json Assets/FluentEmoji-LICENSE.txt "$dir/Resources/"
cp AppIcon.icns "$dir/Resources/"
./compiler.sh -swift-version 5 -O -whole-module-optimization -target arm64-apple-macosx15.0 Sources/*.swift -o "$dir/MacOS/Glide"
./compiler.sh -O -target arm64-apple-macosx15.0 Tests/Target.swift -o "$dir/MacOS/DiveTarget"
codesign --force --sign - "$dir/MacOS/DiveTarget"
codesign --force --sign - "$app"
# Incremental builds replace nested files without changing the outer bundle's
# mtime. Finder can then reuse the previous icon after a drag-install.
touch -m "$app"
codesign --verify --strict "$app"
