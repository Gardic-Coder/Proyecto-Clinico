import logging
import re
import time
from uuid import uuid4

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from prometheus_client import Counter, Histogram

from .api import asr, deid, health, ocr
from .core.config import settings

logging.basicConfig(
    level=logging.INFO,
    format='{"level":"%(levelname)s","logger":"%(name)s","msg":"%(message)s"}',
)

REQUESTS = Counter("ai_http_requests_total", "Peticiones HTTP", ["path", "status"])
LATENCY = Histogram("ai_http_request_seconds", "Latencia HTTP", ["path"])


def create_app() -> FastAPI:
    if not settings.internal_token:
        raise RuntimeError(
            "AI_TOKEN es obligatorio: el servicio de IA no arranca sin token interno"
        )
    app = FastAPI(
        title="MedNexo AI Service",
        version="0.1.0",
        docs_url=None,
        redoc_url=None,
        openapi_url=None,
    )
    app.add_middleware(
        CORSMiddleware,
        allow_origins=[],
        allow_methods=["POST", "GET"],
        allow_headers=["*"],
    )

    correlation_id_pattern = re.compile(r"^[A-Za-z0-9._:-]{1,64}$")

    @app.middleware("http")
    async def correlation_id_middleware(request: Request, call_next):
        incoming = (request.headers.get("X-Correlation-ID") or "").strip()
        if correlation_id_pattern.fullmatch(incoming):
            correlation_id = incoming
        else:
            correlation_id = uuid4().hex
        request.state.correlation_id = correlation_id
        response = await call_next(request)
        response.headers["X-Correlation-ID"] = correlation_id
        return response

    @app.middleware("http")
    async def metrics_middleware(request, call_next):
        started = time.perf_counter()
        response = await call_next(request)
        path = request.url.path
        REQUESTS.labels(path=path, status=str(response.status_code)).inc()
        LATENCY.labels(path=path).observe(time.perf_counter() - started)
        return response

    app.include_router(health.router)
    app.include_router(deid.router)

    if settings.role in ("all", "ocr"):
        app.include_router(ocr.router)
    if settings.role in ("all", "asr"):
        app.include_router(asr.router)

    return app


app = create_app()
