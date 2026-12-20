import hashlib
import logging
import re
import time
from uuid import uuid4

from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from prometheus_client import Counter, Histogram

from .api import asr, deid, health, ocr
from .core.config import settings
from .core.ratelimit import WindowLimiter
from .core.uploads import UPLOAD_PATHS, check_content_length

logging.basicConfig(
    level=logging.INFO,
    format='{"level":"%(levelname)s","logger":"%(name)s","msg":"%(message)s"}',
)

REQUESTS = Counter("ai_http_requests_total", "Peticiones HTTP", ["path", "status"])
LATENCY = Histogram("ai_http_request_seconds", "Latencia HTTP", ["path"])

MIN_INTERNAL_TOKEN_BYTES = 32
KNOWN_INTERNAL_TOKENS = {
    "change-me",
    "changeme",
    "cambiar_ai_token",
    "secret",
    "ai-token",
}
KNOWN_INTERNAL_TOKEN_PREFIXES = ("dev-internal-", "test-internal-")


def validate_internal_token(token: str) -> None:
    """Falla cerrado si el token falta, es corto o es un default conocido."""
    value = token.strip()
    if not value:
        raise RuntimeError(
            "AI_TOKEN es obligatorio: el servicio de IA no arranca sin token interno"
        )
    if len(value.encode("utf-8")) < MIN_INTERNAL_TOKEN_BYTES:
        raise RuntimeError(
            f"AI_TOKEN debe tener al menos {MIN_INTERNAL_TOKEN_BYTES} bytes aleatorios"
        )
    lowered = value.lower()
    if lowered in KNOWN_INTERNAL_TOKENS or lowered.startswith(
        KNOWN_INTERNAL_TOKEN_PREFIXES
    ):
        raise RuntimeError("AI_TOKEN no puede ser un valor de ejemplo o por defecto")


def create_app() -> FastAPI:
    validate_internal_token(settings.internal_token)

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

    ip_limiter = WindowLimiter(max(1, settings.rate_limit_ip_rpm))
    token_limiter = WindowLimiter(max(1, settings.rate_limit_rpm))

    @app.middleware("http")
    async def hardening_middleware(request, call_next):
        path = request.url.path

        try:
            # 411/413 antes de que Starlette parsee el multipart y lo vuelque.
            if path in UPLOAD_PATHS:
                check_content_length(request.headers, settings.max_body_bytes)

            ip = request.client.host if request.client else "desconocida"
            allowed, retry = ip_limiter.allow(f"ip:{ip}")
            if not allowed:
                return JSONResponse(
                    {"detail": "demasiadas solicitudes"},
                    status_code=429,
                    headers={"Retry-After": str(retry)},
                )

            token = request.headers.get("x-internal-token", "")
            if token:
                digest = hashlib.sha256(token.encode("utf-8")).hexdigest()
                allowed, retry = token_limiter.allow(f"token:{digest}")
                if not allowed:
                    return JSONResponse(
                        {"detail": "demasiadas solicitudes"},
                        status_code=429,
                        headers={"Retry-After": str(retry)},
                    )
        except HTTPException as exc:
            return JSONResponse({"detail": exc.detail}, status_code=exc.status_code)

        return await call_next(request)

    app.include_router(health.router)
    app.include_router(deid.router)

    if settings.role in ("all", "ocr"):
        app.include_router(ocr.router)
    if settings.role in ("all", "asr"):
        app.include_router(asr.router)

    return app


app = create_app()
