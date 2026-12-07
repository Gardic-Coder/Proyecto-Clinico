import logging
import time

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.concurrency import run_in_threadpool

from ..adapters import deid
from ..core.config import settings
from ..core.redact import scrub_for_log
from ..core.security import require_internal_token
from ..schemas import (
    DeIDBatchRequest,
    DeIDBatchResponse,
    DeIDRequest,
    DeIDResponse,
    DeIDSpan,
    EntityCount,
)

logger = logging.getLogger("mednexo.ai")
router = APIRouter(prefix="/v1", tags=["deid"], dependencies=[Depends(require_internal_token)])

MAX_BATCH_CHARS = 500_000


@router.post("/deid/scan", response_model=DeIDResponse)
async def scan(request: Request, req: DeIDRequest) -> DeIDResponse:
    if req.debug and not settings.debug_allowed:
        raise HTTPException(status_code=403, detail="debug no permitido")
    started = time.perf_counter()
    try:
        redacted, spans, mapping = await run_in_threadpool(deid.redact, req.text, req.mode)
    except deid.ResidualPII as exc:
        # Fail-closed: nunca devolvemos texto que aún contenga PII.
        logger.error(
            "deid_residual_pii correlation_id=%s error_type=%s detail=%s",
            getattr(request.state, "correlation_id", ""),
            type(exc).__name__,
            scrub_for_log(exc),
        )
        raise HTTPException(status_code=500, detail="residual_pii") from exc
    except Exception as exc:  # noqa: BLE001
        logger.error(
            "deid_failed correlation_id=%s error_type=%s detail=%s",
            getattr(request.state, "correlation_id", ""),
            type(exc).__name__,
            scrub_for_log(exc),
        )
        raise HTTPException(status_code=500, detail="deid_failed") from exc

    latency_ms = int((time.perf_counter() - started) * 1000)
    return DeIDResponse(
        text=redacted,
        entities=[EntityCount(**e) for e in deid.entity_counts(spans)],
        mapping=mapping if req.mode == "display" else {},
        spans=(
            [
                DeIDSpan(
                    type=s.type,
                    start=s.start,
                    end=s.end,
                    value=s.value,
                    source=s.source,
                )
                for s in spans
            ]
            if req.debug
            else None
        ),
        meta={
            "engine": "regex+spacy",
            "version": deid.model_version(),
            "latency_ms": latency_ms,
            "mode": req.mode,
            "spans": len(spans),
        },
    )


@router.post("/deid/scan-multi", response_model=DeIDBatchResponse)
async def scan_multi(request: Request, req: DeIDBatchRequest) -> DeIDBatchResponse:
    """Redacta texto agregado + bloques/segmentos con tokens compartidos."""
    if sum(len(text) for text in req.texts) > MAX_BATCH_CHARS:
        raise HTTPException(status_code=422, detail="batch demasiado grande")

    started = time.perf_counter()
    try:
        redacted, spans, mapping = await run_in_threadpool(deid.redact_many, req.texts, req.mode)
    except deid.ResidualPII as exc:
        logger.error(
            "deid_residual_pii correlation_id=%s error_type=%s detail=%s",
            getattr(request.state, "correlation_id", ""),
            type(exc).__name__,
            scrub_for_log(exc),
        )
        # Código estable que el worker traduce a deid_residual_pii.
        raise HTTPException(status_code=500, detail="residual_pii") from exc
    except Exception as exc:  # noqa: BLE001
        logger.error(
            "deid_failed correlation_id=%s error_type=%s detail=%s",
            getattr(request.state, "correlation_id", ""),
            type(exc).__name__,
            scrub_for_log(exc),
        )
        raise HTTPException(status_code=500, detail="deid_failed") from exc

    latency_ms = int((time.perf_counter() - started) * 1000)
    return DeIDBatchResponse(
        texts=redacted,
        entities=[EntityCount(**e) for e in deid.entity_counts(spans)],
        mapping=mapping if req.mode == "display" else {},
        meta={
            "engine": "regex+spacy",
            "version": deid.model_version(),
            "latency_ms": latency_ms,
            "mode": req.mode,
            "texts": len(redacted),
            "spans": len(spans),
        },
    )
