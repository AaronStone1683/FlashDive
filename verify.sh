#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${1:-build/Glide.app}"
result=$(mktemp -d)
echo "Report directory: $result"
"$app/Contents/MacOS/Glide" --verify "$result"
