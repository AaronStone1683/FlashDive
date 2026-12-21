#!/bin/bash
set -eu
cd "$(dirname "$0")"
D=$(mktemp -d)
echo "Test directory $D"
./compiler.sh -O Tests/Target.swift -o "$D/DiveTarget"
./compiler.sh -swift-version 5 -D FLASHDIVE_LIVE_TEST -target arm64-apple-macosx15.0 Sources/*.swift Tests/Live.swift -o "$D/Runner"
touch "$D/test.log"
"$D/DiveTarget" --native > "$D/test.log" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; cat "$D/test.log"' EXIT
for i in {1..120}; do if grep -q READY "$D/test.log"; then break; fi; sleep 0.1; done
"$D/Runner" "$pid"
grep -q 'NATIVE HIT' "$D/test.log"
grep -q 'CLICK 5' "$D/test.log"
grep -q 'KEY FlashDive' "$D/test.log"
