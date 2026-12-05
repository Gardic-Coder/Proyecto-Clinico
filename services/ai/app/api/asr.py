import logging
import time

from fastapi import APIRouter, Depends, File, Form, HTTPException, Request, UploadFile

from ..adapters import asr_whisper
from ..core.config import settings
from ..core.redact import scrub_for_log
from ..core.security import require_internal_token
from ..core.uploads import save_upload_with_quota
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

    path = await save_upload_with_quota(
        file, settings.max_upload_bytes, suffix or "wav"
    )
    try:
        started = time.perf_counter()
        try:
            result = asr_whisper.transcribe_path(str(path), language=language)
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
