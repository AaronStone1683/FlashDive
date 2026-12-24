#!/bin/bash
# GUI test: uses its own paged test window. Do not run alongside other GUI tests.
set -eu
cd "$(dirname "$0")"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
app="$temp/Check.app/Contents"
mkdir -p "$app/MacOS"
cp Info.plist "$app"
./compiler.sh -D FLASHDIVE_LIVE_TEST -swift-version 5 -whole-module-optimization -target arm64-apple-macosx15.0 Sources/*.swift Tests/LongTaskChecks.swift -o "$app/MacOS/FlashDive"
./compiler.sh Tests/Target.swift -o "$app/MacOS/DiveTarget"
codesign --force --sign - "$app/MacOS/DiveTarget"
codesign --force --sign - "$temp/Check.app"
"$app/MacOS/FlashDive"
