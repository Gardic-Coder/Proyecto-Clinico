"""ASR con faster-whisper (CPU, int8).

El modelo se carga una sola vez por proceso. La concurrencia la controla Go
(una sola petición ASR a la vez) porque la memoria es el recurso escaso.
"""

from __future__ import annotations

import os
import tempfile
import threading
import time
from pathlib import Path

from ..core.config import settings
from ..core.models import load_manifest, verify_whisper

MEDICAL_PROMPT = (
    "Entrevista médica en español. El paciente refiere dolor, fiebre, tos, disnea. "
    "Antecedentes: hipertensión arterial, diabetes mellitus, asma, EPOC. "
    "Medicamentos: losartán, metformina, omeprazol, acetaminofén, ibuprofeno. "
    "Exámenes: hemoglobina, leucocitos, plaquetas, creatinina, glicemia, hemoglobina glicosilada. "
    "Signos vitales: presión arterial, frecuencia cardíaca, temperatura, saturación."
)

_model = None
_model_lock = threading.Lock()


def is_loaded() -> bool:
    return _model is not None


def _verify_or_raise(path: Path) -> None:
    errors = verify_whisper(path, load_manifest())
    if errors:
        raise RuntimeError("modelo Whisper inválido: " + "; ".join(errors))


def _resolved_path() -> tuple[str, bool]:
    directory = settings.whisper_model_dir
    if directory and os.path.isdir(directory) and os.listdir(directory):
        _verify_or_raise(Path(directory))
        return directory, True

    if not settings.allow_model_download:
        raise RuntimeError(
            "modelo Whisper no predescargado y AI_ALLOW_MODEL_DOWNLOAD=false; "
            "ejecuta `make models` antes de arrancar el servicio"
        )

    # Descarga fijada a una revisión concreta del Hub; nunca "latest".
    from huggingface_hub import snapshot_download

    path = snapshot_download(
        repo_id=settings.whisper_model_repo,
        revision=settings.whisper_model_revision,
    )
    _verify_or_raise(Path(path))
    return path, True


def _get_model():
    global _model
    if _model is None:
        with _model_lock:
            if _model is None:
                from faster_whisper import WhisperModel

                path, local = _resolved_path()
                _model = WhisperModel(
                    path,
                    device="cpu",
                    compute_type=settings.whisper_compute_type,
                    cpu_threads=settings.whisper_cpu_threads,
                    local_files_only=local,
                )
    return _model


def _transcribe_file(path: str, language: str = "es") -> dict:
    start = time.perf_counter()

    model = _get_model()
    kwargs = dict(
        language=language or None,
        beam_size=1,
        condition_on_previous_text=False,
        initial_prompt=MEDICAL_PROMPT,
        word_timestamps=False,
    )
    vad_used = settings.whisper_vad
    try:
        segments_iter, info = model.transcribe(path, vad_filter=vad_used, **kwargs)
        segments = list(segments_iter)
    except Exception:
        if not vad_used:
            raise
        # Si el VAD no está disponible (sin red para descargarlo), reintenta sin VAD.
        vad_used = False
        segments_iter, info = model.transcribe(path, vad_filter=False, **kwargs)
        segments = list(segments_iter)

    segments_out = [
        {"start": round(s.start, 2), "end": round(s.end, 2), "text": s.text.strip()}
        for s in segments
        if s.text.strip()
    ]
    text = " ".join(s["text"] for s in segments_out).strip()
    latency = time.perf_counter() - start
    duration = float(getattr(info, "duration", 0.0) or 0.0)

    return {
        "text": text,
        "segments": segments_out,
        "language": getattr(info, "language", language) or language,
        "duration_s": round(duration, 2),
        "meta": {
            "model": f"faster-whisper/{settings.whisper_model}",
            "version": _fw_version(),
            "latency_ms": int(latency * 1000),
            "real_time_factor": round(latency / duration, 3) if duration > 0 else None,
            "compute_type": settings.whisper_compute_type,
            "cpu_threads": settings.whisper_cpu_threads,
            "vad": vad_used,
            "segments": len(segments_out),
        },
    }


def transcribe(data: bytes, suffix: str, language: str = "es") -> dict:
    suffix = "." + suffix.lstrip(".") if suffix else ".wav"

    with tempfile.NamedTemporaryFile(suffix=suffix) as tmp:
        tmp.write(data)
        tmp.flush()
        return _transcribe_file(tmp.name, language)


def transcribe_path(path: str, language: str = "es") -> dict:
    """Transcribe directamente un archivo ya validado y volcado a disco."""
    return _transcribe_file(path, language)


def _fw_version() -> str:
    try:
        import faster_whisper

        return getattr(faster_whisper, "__version__", "unknown")
    except Exception:  # pragma: no cover
        return "unknown"
