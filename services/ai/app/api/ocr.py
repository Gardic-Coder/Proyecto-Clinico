import logging
import time

from fastapi import APIRouter, Depends, File, Form, HTTPException, Request, UploadFile

from ..adapters import ocr_rapid, ocr_tesseract
from ..core.config import settings
from ..core.redact import scrub_for_log
from ..core.security import require_internal_token
from ..core.uploads import save_upload_with_quota
from ..schemas import OCRResponse

logger = logging.getLogger("mednexo.ai")
router = APIRouter(prefix="/v1", tags=["ocr"], dependencies=[Depends(require_internal_token)])

ALLOWED = {"jpg", "jpeg", "png", "webp", "bmp", "tif", "tiff"}


@router.post("/ocr", response_model=OCRResponse)
async def ocr(
    request: Request,
    file: UploadFile = File(...),
    lang: str = Form("spa+eng"),
    psm: int = Form(6),
    engine: str = Form(""),
    preprocess: str = Form("auto"),
) -> OCRResponse:
    suffix = (file.filename or "").rsplit(".", 1)[-1].lower()
    if suffix and suffix not in ALLOWED:
        raise HTTPException(status_code=415, detail="formato no permitido")
    if file.size is not None and file.size > settings.max_upload_bytes:
        raise HTTPException(status_code=413, detail="archivo demasiado grande")

    path = await save_upload_with_quota(
        file, settings.max_upload_bytes, suffix or "img"
    )
    try:
        chosen_engine = (engine or settings.ocr_engine or "rapidocr").strip().lower()
        started = time.perf_counter()
        try:
            if chosen_engine == "rapidocr":
                result = ocr_rapid.extract_path(
                    str(path), preprocess_mode=preprocess
                )
            else:
                result = ocr_tesseract.extract_path(
                    str(path),
                    lang=lang,
                    psm=psm,
                    engine=chosen_engine,
                    preprocess_mode=preprocess,
                )
        except ValueError as exc:
            logger.warning(
                "ocr_invalid_input correlation_id=%s error_type=%s detail=%s",
                getattr(request.state, "correlation_id", ""),
                type(exc).__name__,
                scrub_for_log(exc),
            )
            raise HTTPException(status_code=400, detail="invalid_image") from exc
        except Exception as exc:  # noqa: BLE001
            logger.error(
                "ocr_failed correlation_id=%s error_type=%s detail=%s",
                getattr(request.state, "correlation_id", ""),
                type(exc).__name__,
                scrub_for_log(exc),
            )
            raise HTTPException(status_code=500, detail="ocr_failed") from exc
    finally:
        path.unlink(missing_ok=True)

    result["meta"]["total_latency_ms"] = int((time.perf_counter() - started) * 1000)
    return OCRResponse(**result)
