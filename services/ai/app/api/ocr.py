import asyncio
import logging
import time

from fastapi import APIRouter, Depends, File, Form, HTTPException, Request, UploadFile
from starlette.concurrency import run_in_threadpool

from ..adapters import ocr_rapid, ocr_tesseract
from ..core.config import settings
from ..core.image_validation import ImageTooLarge, InvalidImage, load_image
from ..core.ocr_options import InvalidOCROptions, validate_ocr_options
from ..core.redact import scrub_for_log
from ..core.security import require_internal_token
from ..core.uploads import check_declared_file_size, save_upload_with_quota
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
    check_declared_file_size(request.headers, settings.max_upload_bytes)

    path = await save_upload_with_quota(
        file, settings.max_upload_bytes, suffix or "img"
    )
    started = time.perf_counter()
    try:
        try:
            lang, psm, chosen_engine, preprocess = validate_ocr_options(
                lang, psm, engine, preprocess
            )
        except InvalidOCROptions as exc:
            raise HTTPException(status_code=422, detail="invalid_options") from exc

        try:
            img = await run_in_threadpool(load_image, str(path), suffix)
        except ImageTooLarge as exc:
            raise HTTPException(status_code=413, detail="image_too_large") from exc
        except InvalidImage as exc:
            raise HTTPException(status_code=400, detail="invalid_image") from exc

        try:
            result = await asyncio.wait_for(
                run_in_threadpool(
                    _run_ocr, img, chosen_engine, lang, psm, preprocess
                ),
                timeout=settings.ocr_timeout_s,
            )
        except TimeoutError as exc:
            raise HTTPException(status_code=504, detail="ocr_timeout") from exc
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


def _run_ocr(
    img, engine: str, lang: str, psm: int, preprocess: str
) -> dict:
    if engine == "rapidocr":
        return ocr_rapid.extract_image(img, preprocess_mode=preprocess)
    return ocr_tesseract.extract_image(
        img,
        lang=lang,
        psm=psm,
        engine=engine,
        preprocess_mode=preprocess,
    )
