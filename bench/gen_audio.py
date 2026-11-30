#!/usr/bin/env python3
"""Genera clips de audio sintéticos con guiones clínicos.

Backends: edge-tts (voz es-VE) o piper. Si no hay ninguno, deja los guiones
en fixtures/asr/scripts para que puedas grabarlos o sintetizarlos aparte.
"""

from __future__ import annotations

import argparse
import json
import os
import random
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import narratives  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "fixtures", "asr")
VOICE = "es-VE-PaolaNeural"


def synth_edge(text: str, out_mp3: str) -> bool:
    try:
        subprocess.run(
            [sys.executable, "-m", "edge_tts", "--voice", VOICE, "--text", text, "--write-media", out_mp3],
            check=True,
            timeout=180,
            capture_output=True,
        )
        return os.path.exists(out_mp3)
    except Exception:  # noqa: BLE001
        return False


def synth_piper(text: str, out_wav: str) -> bool:
    try:
        subprocess.run(
            [sys.executable, "-m", "piper", "--model", "es_MX-claude-high", "--output_file", out_wav],
            input=text.encode("utf-8"),
            check=True,
            timeout=300,
            capture_output=True,
        )
        return os.path.exists(out_wav)
    except Exception:  # noqa: BLE001
        return False


def to_16k_mono(src: str, dst: str) -> bool:
    if not shutil.which("ffmpeg"):
        return False
    proc = subprocess.run(
        ["ffmpeg", "-y", "-i", src, "-ar", "16000", "-ac", "1", dst],
        capture_output=True,
    )
    return proc.returncode == 0 and os.path.exists(dst)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--count", type=int, default=12)
    parser.add_argument("--seed", type=int, default=23)
    args = parser.parse_args()

    os.makedirs(OUT, exist_ok=True)
    scripts_dir = os.path.join(OUT, "scripts")
    os.makedirs(scripts_dir, exist_ok=True)

    rng = random.Random(args.seed)
    backend = ""
    produced = 0

    for i in range(args.count):
        text, spans = narratives.case(rng, i)
        name = f"asr-{i:03d}"

        with open(os.path.join(scripts_dir, f"{name}.txt"), "w", encoding="utf-8") as fh:
            fh.write(text)

        mp3 = os.path.join(OUT, f"{name}.mp3")
        wav = os.path.join(OUT, f"{name}.wav")

        ok = False
        if not backend or backend == "edge-tts":
            ok = synth_edge(text, mp3)
            if ok:
                backend = "edge-tts"
                if to_16k_mono(mp3, wav):
                    os.remove(mp3)
                else:
                    wav = mp3

        if not ok and (not backend or backend == "piper"):
            ok = synth_piper(text, wav)
            if ok:
                backend = "piper"

        if not ok:
            continue

        produced += 1
        with open(os.path.join(OUT, f"{name}.json"), "w", encoding="utf-8") as fh:
            json.dump(
                {
                    "id": name,
                    "kind": "asr",
                    "audio": os.path.basename(wav),
                    "text": text,
                    "spans": spans,
                    "backend": backend,
                },
                fh,
                ensure_ascii=False,
                indent=1,
            )

    if produced == 0:
        print("[gen_audio] sin backend TTS. Guiones en", scripts_dir)
        print("[gen_audio] instala edge-tts o piper: pip install -r bench/requirements.txt")
        return 0

    print(f"[gen_audio] {produced} clips con {backend} en {OUT}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
