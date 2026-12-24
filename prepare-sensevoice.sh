#!/bin/bash
# Optional, per-user speech runtime. Dependencies and model weights are never
# copied into a build. No activation data or audio is used by this installer.
# Model terms: https://github.com/modelscope/FunASR#license
# Silero VAD: https://github.com/snakers4/silero-vad (MIT)
set -euo pipefail
export LC_ALL=C
umask 077
cd "$(dirname "$0")"
root="$HOME/Library/Application Support/FlashDive/SenseVoice-v1"
mkdir -p "$root"
runtime="$root/venv/bin/python3"
if command -v uv >/dev/null 2>&1; then
    if [[ ! -x "$runtime" ]]; then uv venv --python 3.12 "$root/venv"; fi
    installer=(uv pip install --native-tls --python "$runtime")
else
    if [[ ! -x "$runtime" ]]; then python3 -m venv "$root/venv"; fi
    installer=("$runtime" -m pip install)
fi
"${installer[@]}" --only-binary=:all: 'sherpa-onnx==2.0.4' 'sherpa-onnx-core==2.0.4' 'numpy==2.2.6'
tmp="$(mktemp -d "$root/prepare.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
fetch() {
    local dst="$1" url="$2" digest="$3"
    if [[ -f "$root/$dst" && "$(shasum -a 256 "$root/$dst" | cut -d' ' -f1)" == "$digest" ]]; then return; fi
    echo "Fetching $dst"
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 20 --max-time 600 "$url" -o "$tmp/$dst"
    if [[ "$(shasum -a 256 "$tmp/$dst" | cut -d' ' -f1)" != "$digest" ]]; then
        echo "Checksum mismatch for $dst" >&2
        exit 1
    fi
    mv "$tmp/$dst" "$root/$dst"
}
model='https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/2365baeacb507f821a0c8120fcee3d484dba7a07'
fetch model.int8.onnx "$model/model.int8.onnx" c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51
fetch tokens.txt "$model/tokens.txt" f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc
fetch silero_vad.onnx 'https://raw.githubusercontent.com/snakers4/silero-vad/446da2ad95fc90d67a3b12e12ea3f5410b9b3ec4/src/silero_vad/data/silero_vad.onnx' f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31
"$runtime" -I -B Resources/sensevoice.py "$root" auto </dev/null | grep -q '"ready": true'
echo "SenseVoice and Silero are ready. Select SenseVoice in FlashDive Settings."
