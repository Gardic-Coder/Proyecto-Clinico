import logging
import time

from fastapi import APIRouter, Depends, File, Form, HTTPException, Request, UploadFile

from ..adapters import asr_whisper
from ..core.config import settings
from ..core.redact import scrub_for_log
from ..core.security import require_internal_token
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
    data = await file.read()
    if not data:
        raise HTTPException(status_code=400, detail="archivo vacío")
    if len(data) > settings.max_upload_bytes:
        raise HTTPException(status_code=413, detail="archivo demasiado grande")

    suffix = (file.filename or "").rsplit(".", 1)[-1].lower()
    if suffix and suffix not in ALLOWED:
        raise HTTPException(status_code=415, detail="formato no permitido")

    started = time.perf_counter()
    try:
        result = asr_whisper.transcribe(data, suffix=suffix or "wav", language=language)
    except Exception as exc:  # noqa: BLE001
        logger.error(
            "asr_failed correlation_id=%s error_type=%s detail=%s",
            getattr(request.state, "correlation_id", ""),
            type(exc).__name__,
            scrub_for_log(exc),
        )
        raise HTTPException(status_code=500, detail="asr_failed") from exc

    result["meta"]["total_latency_ms"] = int((time.perf_counter() - started) * 1000)
    return ASRResponse(**result)
