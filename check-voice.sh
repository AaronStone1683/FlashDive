#!/bin/bash
# Offline by default. --jev reads a key from stdin and sends synthetic text only.
set -eu
cd "$(dirname "$0")"
case "$*" in ""|--jev) ;; *) echo "usage: ./check-voice.sh [--jev]" >&2;exit 2;; esac
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
app="$out/VoiceFixture.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
exe="$app/Contents/MacOS/Glide"
./compiler.sh -D GLIDE_LIVE_TEST -swift-version 5 -whole-module-optimization -target arm64-apple-macosx15.0 Sources/*.swift Tests/VoiceReplay.swift -o "$exe"
codesign --force --sign - "$app"
"$exe" </dev/null
if [[ "$#" == 1 ]]; then
    say -v Tingting -o "$out/first.aiff" "请帮我打开浏览器。"
    say -v Tingting -o "$out/second.aiff" "然后搜索明天上海的天气。"
    "$exe" "$out/first.aiff" "$out/second.aiff"
fi
