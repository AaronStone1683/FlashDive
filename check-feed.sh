#!/bin/bash
# Offline capture and click checks. No screen recording or Accessibility access.
set -eu
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm -r "$out"' EXIT
case "$*" in
    "") ;;
    --tsan) set -- -sanitize=thread ;;
    *) echo "usage: ./check-feed.sh [--tsan]" >&2; exit 2 ;;
esac
./compiler.sh -D FLASHDIVE_LIVE_TEST -swift-version 5 -whole-module-optimization \
    -target arm64-apple-macosx15.0 "$@" Sources/*.swift Tests/FeedReplay.swift -o "$out/FeedReplay"
"$out/FeedReplay"
