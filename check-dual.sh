#!/bin/bash
# Verify offline arbitration with synthetic controls and action streams.
set -eu
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
./compiler.sh -D FLASHDIVE_LIVE_TEST -swift-version 5 -whole-module-optimization -target arm64-apple-macosx15.0 \
    Sources/*.swift Tests/DualChecks.swift Tests/SettingsChecks.swift Tests/LedgerChecks.swift -o "$out/check-dual"
"$out/check-dual"
