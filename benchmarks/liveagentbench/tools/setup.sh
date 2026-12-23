#!/bin/bash
# Local setup only. No permission prompts, downloads, launches, or STOP reset.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
for dir in tmp results; do
    if [[ -L "$dir" ]]; then echo "Refusing symlink: $dir" >&2; exit 1; fi
    mkdir -p "$dir"
done
case "${1:-}" in
    --offline) exit 0 ;;
    '') ;;
    *) echo 'usage: tools/setup.sh [--offline]' >&2; exit 2 ;;
esac
if [[ $(uname -s) != Darwin ]]; then
    echo 'Offline directories ready; live helpers require macOS.'
    exit 0
fi
build=$(mktemp -d "$PWD/tmp/helpers.XXXXXXXX")
trap 'rm -rf -- "$build"' EXIT
for name in glide_control focus_bench session_status; do
    src=tools/$name.swift
    if [[ $name == glide_control ]]; then src=adapters/$name.swift; fi
    swiftc -module-cache-path "$build/cache" "$src" -o "$build/$name"
    mv -f "$build/$name" "tools/$name"
done
