#!/bin/bash
# No screen capture, networking or OS input required.
set -eu
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
./compiler.sh -D FLASHDIVE_LIVE_TEST -swift-version 5 -whole-module-optimization -target arm64-apple-macosx15.0 \
    Sources/*.swift Tests/InkReferenceChecks.swift -o "$out/check-ink-reference"
"$out/check-ink-reference"
