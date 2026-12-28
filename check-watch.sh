#!/bin/bash
# Offline window-watch checks with synthetic pixel buffers only.
set -eu
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
./compiler.sh -D FLASHDIVE_LIVE_TEST -swift-version 5 -whole-module-optimization \
    -target arm64-apple-macosx15.0 Sources/*.swift Tests/WatchReplay.swift -o "$out/WatchReplay"
"$out/WatchReplay"
