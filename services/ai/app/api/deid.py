import time

from fastapi import APIRouter, Depends, HTTPException

from ..adapters import deid
from ..core.security import require_internal_token
from ..schemas import DeIDRequest, DeIDResponse, DeIDSpan, EntityCount

router = APIRouter(prefix="/v1", tags=["deid"], dependencies=[Depends(require_internal_token)])


@router.post("/deid/scan", response_model=DeIDResponse)
async def scan(req: DeIDRequest) -> DeIDResponse:
    started = time.perf_counter()
    try:
        redacted, spans, mapping = deid.redact(req.text, req.mode)
    except deid.ResidualPII as exc:
        # Fail-closed: nunca devolvemos texto que aún contenga PII.
        raise HTTPException(status_code=500, detail=str(exc)) from exc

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
