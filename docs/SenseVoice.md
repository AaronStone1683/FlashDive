# Optional local speech recognition

FlashDive uses Apple Speech by default. The **SenseVoice + Silero · Beta** switch adds an alternative on the current Mac. It uses Silero to detect speech and pauses, then SenseVoice Small INT8 to transcribe the growing utterance. Recognition runs locally. The resulting text is still processed by the configured decision and desktop models.

## Setup

1. In the checkout, run `./prepare-sensevoice.sh`. The script prefers `uv` with Python 3.12. It can also use a compatible `python3` with `venv` and `pip`. The first setup downloads dependencies and model weights. Allow about 400 MB of disk space.
2. Run `./check-sensevoice.sh` to verify setup without a microphone or credentials.
3. With Live Voice stopped, choose **SenseVoice + Silero · Beta** in FlashDive Settings. Use the voice button as usual. Check Activity for the engine that actually started.

The app ships only the Python worker. The installer places the isolated interpreter environment and model files in `~/Library/Application Support/FlashDive/SenseVoice-v1/`. Run setup on each Mac. To remove these resources, turn off the switch, stop Live Voice, and remove that folder.

## Behavior and limits

- Audio is resampled to 16 kHz mono. The local worker receives PCM over an anonymous pipe and returns text over another pipe. It writes no recordings or transcript files.
- The worker updates an evolving hypothesis approximately every 256 ms, less often on long segments. Inference time depends on hardware and utterance length. Silero uses a 400 ms pause threshold.
- Live Voice falls back to Apple Speech if the worker cannot start or fails. A mid-utterance failure discards unfinished text and may require repeating the request. Apple Speech may need separate system permission. Vocabulary hints and Apple alternate transcripts apply to the Apple engine only.
- To test an existing single-utterance WAV without a provider call, use `./check-sensevoice.sh zh /absolute/path/to/clip.wav 'expected phrase'` or substitute `en`. This checks incremental output, endpoint detection and the specified substring. It does not measure overall recognition accuracy.

## Dependencies

The installer verifies pinned model file checksums. Review the upstream terms before redistributing [SenseVoice weights](https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17), [Silero VAD](https://github.com/snakers4/silero-vad) or [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx).
