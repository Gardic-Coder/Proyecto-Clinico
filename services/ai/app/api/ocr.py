import time

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile

from ..adapters import ocr_tesseract
from ..core.config import settings
from ..core.security import require_internal_token
from ..schemas import OCRResponse

router = APIRouter(prefix="/v1", tags=["ocr"], dependencies=[Depends(require_internal_token)])

ALLOWED = {"jpg", "jpeg", "png", "webp", "heic", "heif", "bmp", "tif", "tiff"}


@router.post("/ocr", response_model=OCRResponse)
async def ocr(
    file: UploadFile = File(...),
    lang: str = Form("spa+eng"),
    psm: int = Form(6),
    engine: str = Form("tesseract"),
) -> OCRResponse:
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
        result = ocr_tesseract.extract(data, lang=lang, psm=psm, engine=engine)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(status_code=500, detail=f"ocr falló: {exc}") from exc

    result["meta"]["total_latency_ms"] = int((time.perf_counter() - started) * 1000)
    return OCRResponse(**result)
