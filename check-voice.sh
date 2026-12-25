#!/bin/bash
# Offline by default. --jev reads a key from stdin and sends synthetic text only.
# --form takes Ark then Jev keys via stdin and shares only the test window.
set -eu
cd "$(dirname "$0")"
if [[ "$#" == 3 && "$1" == --local-audio ]]; then
    [[ -r "$2" && -r "$3" ]] || exit 2
else
    case "$*" in ""|--jev|--form) ;; *) echo "usage: ./check-voice.sh [--jev | --form | --local-audio browser.aiff weather.aiff]" >&2;exit 2;; esac
fi
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
app="$out/VoiceFixture.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
exe="$app/Contents/MacOS/FlashDive"
./compiler.sh -D FLASHDIVE_LIVE_TEST -swift-version 5 -whole-module-optimization -target arm64-apple-macosx15.0 Sources/*.swift Tests/VoiceReplay.swift Tests/DoubaoReplay.swift -o "$exe"
if [[ "$*" == --form ]]; then
    ./compiler.sh Tests/VoiceForm.swift -o "$app/Contents/MacOS/DiveTarget"
fi
codesign --force --sign - "$app"
"$exe" </dev/null
if [[ "$*" == --form ]]; then
    say -v Tingting -r 170 -o "$out/form.aiff" "请帮我查看项目概览里面这个月团队所有成员正在进行的详细工作进度。"
    "$exe" --form "$out/form.aiff"
elif [[ "$#" == 3 ]]; then
    "$exe" "$@" </dev/null
elif [[ "$#" == 1 ]]; then
    say -v Tingting -o "$out/first.aiff" "请帮我打开浏览器。"
    say -v Tingting -o "$out/second.aiff" "然后搜索明天上海的天气。"
    "$exe" "$out/first.aiff" "$out/second.aiff"
fi
