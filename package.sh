#!/bin/bash
set -eu
cd "$(dirname "$0")"
command -v dmgbuild >/dev/null || { echo "Install dmgbuild 2.0.0 in your packaging environment." >&2; exit 1; }
./build.sh
./compiler.sh Artwork/Installer.swift -o build/installer-art
build/installer-art build
dmgbuild -s Tools/dmg.py FlashDive build/FlashDive.dmg
hdiutil verify build/FlashDive.dmg
(cd build && LC_ALL=C shasum -a 256 FlashDive.dmg > FlashDive.dmg.sha256)
