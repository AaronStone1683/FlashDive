#!/bin/bash
# Exercises frame freshness, area selection and the production action parser. No app
# launches, live desktop captures, microphone access or provider requests.
set -eu
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
./compiler.sh -D FLASHDIVE_LIVE_TEST -swift-version 5 -whole-module-optimization -target arm64-apple-macosx15.0 \
    Sources/*.swift Tests/FeedbackChecks.swift Tests/OutcomeChecks.swift -o "$out/check-feedback"
"$out/check-feedback"
