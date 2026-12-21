#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${1:-build/FlashDive.app}"
result=$(mktemp -d)
echo "Report directory: $result"
"$app/Contents/MacOS/FlashDive" --verify "$result"
