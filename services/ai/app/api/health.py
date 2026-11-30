from fastapi import APIRouter, Response
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest

from ..adapters import asr_whisper, deid
from ..core.config import settings

router = APIRouter()


@router.get("/healthz")
async def healthz() -> dict:
    return {"status": "ok", "role": settings.role}


@router.get("/readyz")
async def readyz() -> dict:
    return {
        "status": "ok",
        "role": settings.role,
        "models": {
            "asr_loaded": asr_whisper.is_loaded(),
            "deid_loaded": deid.is_loaded(),
        },
    }


@router.get("/metrics")
async def metrics() -> Response:
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)
