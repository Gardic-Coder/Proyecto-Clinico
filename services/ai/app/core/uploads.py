"""Validación temprana y volcado a disco de uploads con cuota."""

from __future__ import annotations

import os
import tempfile
from collections.abc import Mapping
from pathlib import Path

from fastapi import HTTPException, UploadFile

CHUNK_SIZE = 64 * 1024
UPLOAD_PATHS = frozenset({"/v1/ocr", "/v1/asr"})


def check_declared_file_size(headers: Mapping[str, str], max_bytes: int) -> None:
    """Valida X-File-Size (tamaño exacto del archivo) antes de leerlo."""
    raw = headers.get("x-file-size")
    if raw is None:
        return
    try:
        size = int(raw)
    except (TypeError, ValueError) as exc:
        raise HTTPException(status_code=400, detail="x-file-size inválido") from exc
    if size < 0:
        raise HTTPException(status_code=400, detail="x-file-size inválido")
    if size > max_bytes:
        raise HTTPException(status_code=413, detail="archivo demasiado grande")


def check_content_length(headers: Mapping[str, str], max_body_bytes: int) -> int:
    """Valida Content-Length antes de que Starlette parsee el multipart.

    Exigirlo también evita que un `Transfer-Encoding: chunked` haga que el
    parser vuelque un cuerpo sin límite antes de llegar al endpoint.
    """
    raw = headers.get("content-length")
    if raw is None:
        raise HTTPException(status_code=411, detail="content-length requerido")
    try:
        length = int(raw)
    except (TypeError, ValueError) as exc:
        raise HTTPException(status_code=400, detail="content-length inválido") from exc
    if length < 0:
        raise HTTPException(status_code=400, detail="content-length inválido")
    if length > max_body_bytes:
        raise HTTPException(status_code=413, detail="solicitud demasiado grande")
    return length


async def save_upload_with_quota(
    file: UploadFile, limit: int, suffix: str
) -> Path:
    """Escribe el upload en un temporal 0600 sin superar `limit` bytes.

    Devuelve la ruta; el llamador debe borrarla en un `finally`.
    """
    safe_suffix = "." + suffix.lstrip(".") if suffix else ""
    fd, name = tempfile.mkstemp(prefix="mednexo-upload-", suffix=safe_suffix)
    path = Path(name)
    total = 0
    try:
        with os.fdopen(fd, "wb") as out:
            while True:
                chunk = await file.read(CHUNK_SIZE)
                if not chunk:
                    break
                total += len(chunk)
                if total > limit:
                    raise HTTPException(
                        status_code=413, detail="archivo demasiado grande"
                    )
                out.write(chunk)
        if total == 0:
            raise HTTPException(status_code=400, detail="archivo vacío")
    except BaseException:
        path.unlink(missing_ok=True)
        raise
    return path
