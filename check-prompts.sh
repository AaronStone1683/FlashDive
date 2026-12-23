#!/bin/bash
# Offline only: no app sources other than PromptCatalog, no GUI or model.
set -eu
cd "$(dirname "$0")"
mkdir -p ../tmp/iteration
out=$(mktemp -d "$(cd ../tmp/iteration && pwd -P)/prompt-check.XXXXXX")
trap 'rm -rf "$out"' EXIT
export TMPDIR="$out/"
flags=(-swift-version 5 -module-cache-path "$out/cache" "$PWD/Sources/PromptCatalog.swift" Tests/PromptCatalogChecks.swift)
./compiler.sh "${flags[@]}" -o "$out/check"
./compiler.sh -D FLASHDIVE_LIVE_TEST "${flags[@]}" -o "$out/live-check"
sourceDir="$PWD/Prompts"
cd "$out"
# A loose production executable must not discover resources beside it or in cwd.
cp -R "$sourceDir" Prompts
./check unbundled
./check unbundled --prompt-dir Prompts
./check baseline "$sourceDir" --prompt-dir "$sourceDir"
./live-check baseline "$sourceDir"

# Only the standalone check binary is placed in this fixture bundle.
app=PromptFixture.app/Contents
mkdir -p "$app/MacOS" "$app/Resources" overrides
cp check "$app/MacOS/check"
cp -R "$sourceDir" "$app/Resources/Prompts"
printf 'untrusted' > Prompts/actions.md
"$app/MacOS/check" baseline "$sourceDir" --prompt-dir Prompts
"$app/MacOS/check" overrides "$sourceDir" --prompt-dir "$out/overrides"
echo 'PromptCatalog checks passed'
