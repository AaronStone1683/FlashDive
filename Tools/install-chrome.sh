#!/bin/bash
set -eu
app="${1:-/Applications/FlashDive.app}"
host="$app/Contents/MacOS/FlashDiveChrome"
extension="$app/Contents/Resources/Chrome"
test -x "$host" && test -f "$extension/manifest.json" || exit 1
dir="$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
mkdir -p "$dir"
dest="$dir/dev.flashdive.structure.json"
tmp="$(mktemp "$dir/.flashdive.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
plutil -create xml1 "$tmp"
plutil -insert name -string dev.flashdive.structure "$tmp"
plutil -insert description -string "FlashDive visible navigation controls" "$tmp"
plutil -insert path -string "$host" "$tmp"
plutil -insert type -string stdio "$tmp"
plutil -insert allowed_origins -json '["chrome-extension://edmjininanhaajhfkkicifbmljhahcki/"]' "$tmp"
plutil -convert json "$tmp"
localExtension="$HOME/Library/Application Support/FlashDive/Chrome"
mkdir -p "$localExtension"
cp "$extension"/{background.js,manifest.json} "$localExtension/"
mv "$tmp" "$dest"
printf 'Chrome native host installed. Load unpacked from %s\n' "$localExtension"
