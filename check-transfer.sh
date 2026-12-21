#!/bin/bash
# Default checks are offline. --model reads an Ark key from stdin and sends
# only the synthetic test images and test prompts to DeepSeek.
set -eu
cd "$(dirname "$0")"
case "$*" in ""|--model) ;; *) echo "usage: ./check-transfer.sh [--model]" >&2; exit 2;; esac
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
./compiler.sh -D FLASHDIVE_LIVE_TEST -swift-version 5 -whole-module-optimization -target arm64-apple-macosx15.0 \
    Sources/*.swift Tests/WindowTransferChecks.swift -o "$out/check-transfer"
"$out/check-transfer" "$@"
