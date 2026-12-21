#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="$PWD/build/FlashDive.app"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
case "$#" in
    0) ;;
    1) [[ "$1" == --speech ]] || exit 2
       say -v Tingting -o "$out/mandarin.aiff" "请帮我在桌面新建一个文件夹。"
       say -v Samantha -o "$out/english.aiff" "Please open the calendar and show my next meeting." ;;
    *) exit 2 ;;
esac
"$app/Contents/MacOS/FlashDive" --home-check "$out"
