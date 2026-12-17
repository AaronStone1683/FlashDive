#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -r "$d"' EXIT
./compiler.sh -O Artwork/Render.swift -o "$d/render"
mkdir -p "$d/AppIcon.iconset" Assets docs/media
"$d/render" Assets docs/media
for size in 16 32 128 256 512; do
  for s in 1 2; do
    suffix=""
    if [ "$s" == 2 ]; then suffix="@2x"; fi
    sips -z $((size*s)) $((size*s)) Assets/Icon.png --out "$d/AppIcon.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
  done
done
iconutil -c icns "$d/AppIcon.iconset" -o AppIcon.icns
