import asyncio
import logging
import time

from fastapi import APIRouter, Depends, File, Form, HTTPException, Request, UploadFile
from starlette.concurrency import run_in_threadpool

from ..adapters import asr_whisper
from ..core.audio_validation import AudioTooLong, InvalidAudio, probe_audio
from ..core.config import settings
from ..core.redact import scrub_for_log
from ..core.security import require_internal_token
from ..core.uploads import check_declared_file_size, save_upload_with_quota
from ..schemas import ASRResponse

logger = logging.getLogger("mednexo.ai")
router = APIRouter(prefix="/v1", tags=["asr"], dependencies=[Depends(require_internal_token)])

ALLOWED = {"wav", "mp3", "m4a", "mp4", "ogg", "oga", "opus", "webm", "flac", "aac"}


@router.post("/asr", response_model=ASRResponse)
async def asr(
    request: Request,
    file: UploadFile = File(...),
    language: str = Form("es"),
) -> ASRResponse:
    suffix = (file.filename or "").rsplit(".", 1)[-1].lower()
    if suffix and suffix not in ALLOWED:
        raise HTTPException(status_code=415, detail="formato no permitido")
    if file.size is not None and file.size > settings.max_upload_bytes:
        raise HTTPException(status_code=413, detail="archivo demasiado grande")
    check_declared_file_size(request.headers, settings.max_upload_bytes)

    path = await save_upload_with_quota(
        file, settings.max_upload_bytes, suffix or "wav"
    )
    started = time.perf_counter()
    try:
        language = (language or "").strip().lower()
        if language not in {"es"}:
            raise HTTPException(status_code=422, detail="invalid_options")

        try:
            await run_in_threadpool(
                probe_audio, str(path), settings.max_audio_seconds
            )
        except AudioTooLong as exc:
            raise HTTPException(status_code=413, detail="audio_too_long") from exc
        except InvalidAudio as exc:
            raise HTTPException(status_code=400, detail="invalid_audio") from exc

        try:
            result = await asyncio.wait_for(
                run_in_threadpool(
                    asr_whisper.transcribe_path, str(path), language
                ),
                timeout=settings.asr_timeout_s,
            )
        except TimeoutError as exc:
            raise HTTPException(status_code=504, detail="asr_timeout") from exc
        except Exception as exc:  # noqa: BLE001
            logger.error(
                "asr_failed correlation_id=%s error_type=%s detail=%s",
                getattr(request.state, "correlation_id", ""),
                type(exc).__name__,
                scrub_for_log(exc),
            )
            raise HTTPException(status_code=500, detail="asr_failed") from exc
    finally:
        path.unlink(missing_ok=True)

    result["meta"]["total_latency_ms"] = int((time.perf_counter() - started) * 1000)
    return ASRResponse(**result)
