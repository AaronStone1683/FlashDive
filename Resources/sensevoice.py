"""Offline worker. Reads mono 16 kHz Float32 PCM and emits local JSON lines.
The decoder runs on the growing VAD segment, not on the whole session.
"""
import json
import sys
from pathlib import Path

import numpy as np
import sherpa_onnx

RATE = 16000
WINDOW = 512


def send(**event):
    print(json.dumps(event, ensure_ascii=False), flush=True)


def load(folder, language):
    config = sherpa_onnx.VadModelConfig()
    vad = config.silero_vad
    vad.model = str(folder / "silero_vad.onnx")
    vad.window_size = WINDOW
    vad.threshold = 0.55
    vad.min_speech_duration = 0.10
    vad.min_silence_duration = 0.40
    vad.max_speech_duration = 18.0
    config.sample_rate = RATE
    detector = sherpa_onnx.VoiceActivityDetector(config, buffer_size_in_seconds=30)
    recognizer = sherpa_onnx.OfflineRecognizer.from_sense_voice(
        model=str(folder / "model.int8.onnx"), tokens=str(folder / "tokens.txt"),
        num_threads=3, language=language, use_itn=True, debug=False,
    )
    return detector, recognizer


def run(folder, language):
    detector, recognizer = load(folder, language)

    def recognize(segment):
        stream = recognizer.create_stream()
        stream.accept_waveform(RATE, segment.samples)
        recognizer.decode_stream(stream)
        return stream.result.text.strip()

    send(ready=True)
    previous = ""
    frames = 0
    while True:
        pcm = sys.stdin.buffer.read(WINDOW * 4)
        if len(pcm) < WINDOW * 4:
            return  # Stopping the mic revokes any uncommitted utterance.
        detector.accept_waveform(np.frombuffer(pcm, dtype="<f4"))
        while not detector.empty():
            text = recognize(detector.front)
            detector.pop()
            if text or previous:
                send(text=text, final=True)
            previous = ""
            frames = 0
        if not detector.is_speech_detected():
            continue
        frames += 1
        # 256 ms between updates; thin out expensive long-tail re-decodes.
        stride = 8 if frames < 128 else 16 if frames < 256 else 32
        if frames % stride == 0:
            # SenseVoice punctuates each re-decoded fragment like a finished
            # sentence. Do not manufacture a boundary while speech continues.
            text = recognize(detector.current_segment).rstrip(".,?!;。，！？；").strip()
            if text and text != previous:
                send(text=text, final=False)
                previous = text


if __name__ == "__main__":
    run(Path(sys.argv[1]), sys.argv[2])
