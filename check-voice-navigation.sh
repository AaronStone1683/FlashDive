#!/bin/bash
# ASR endpoint replay including the legacy offline suite and synthetic PCM. No AppKit run loop, permissions, live
# windows, event dispatch, microphone, service requests, or stored secrets.
set -eu
cd "$(dirname "$0")"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
./compiler.sh -D FLASHDIVE_LIVE_TEST -D FLASHDIVE_HEADLESS_VOICE -swift-version 5 -whole-module-optimization -target arm64-apple-macosx15.0 Sources/*.swift Tests/VoiceNavigationChecks.swift Tests/VoiceReplay.swift Tests/DoubaoReplay.swift -o "$temp/check"
"$temp/check"
