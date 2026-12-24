#!/bin/bash
# Run after ./prepare-sensevoice.sh. Optional arguments: language, single-
# utterance WAV and expected substring. No microphone or desktop access.
set -eu
cd "$(dirname "$0")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Check.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp Info.plist "$app/"
exe="$app/MacOS/FlashDive"
./compiler.sh -swift-version 5 -target arm64-apple-macosx15.0 Sources/ExperimentalASR.swift Tests/ExperimentalASRChecks.swift -o "$exe"
"$exe" missing
cat > "$app/Resources/sensevoice.py" <<'PY'
import sys
print('{"ready":true}', flush=True)
sys.stdin.buffer.read(128)
PY
"$exe" fault
cp Resources/sensevoice.py "$app/Resources/"
"$exe" "$@"
