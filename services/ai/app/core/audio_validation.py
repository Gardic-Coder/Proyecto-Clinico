"""Validación de contenedores de audio antes de invocar Whisper."""

from __future__ import annotations

from pathlib import Path

import av

ALLOWED_CODECS = frozenset(
    {
        "aac",
        "mp3",
        "opus",
        "vorbis",
        "flac",
        "pcm_s16le",
        "pcm_s16be",
        "pcm_s24le",
        "pcm_s24be",
        "pcm_f32le",
        "pcm_f32be",
    }
)


class InvalidAudio(ValueError):
    """El archivo no es un audio permitido."""


class AudioTooLong(ValueError):
    """El audio supera la duración máxima."""


def probe_audio(path: str | Path, max_seconds: int) -> float:
    """Valida contenedor, streams y duración. Devuelve la duración en segundos."""
    try:
        with av.open(str(path)) as container:
            if container.streams.video:
                raise InvalidAudio("el archivo contiene video")
            audio_streams = list(container.streams.audio)
            if len(audio_streams) != 1:
                raise InvalidAudio("se requiere exactamente un stream de audio")
            stream = audio_streams[0]
            codec = (stream.codec_context.name or "").lower()
            if codec not in ALLOWED_CODECS:
                raise InvalidAudio("códec de audio no permitido")

            duration = 0.0
            if container.duration is not None:
                duration = float(container.duration) / 1_000_000.0
            elif stream.duration is not None and stream.time_base is not None:
                duration = float(stream.duration * stream.time_base)
            if duration <= 0:
                raise InvalidAudio("no se pudo determinar la duración del audio")
            if duration > max_seconds:
                raise AudioTooLong("audio demasiado largo")
            return duration
    except (InvalidAudio, AudioTooLong):
        raise
    except Exception as exc:  # noqa: BLE001
        raise InvalidAudio("contenedor de audio inválido") from exc
