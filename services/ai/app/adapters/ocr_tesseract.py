"""OCR con Tesseract + preprocesado OpenCV.

PaddleOCR es opcional y experimental: se usa solo en el benchmark, nunca en el
camino crítico (agrega ~1 GB de imagen y RAM).
"""

from __future__ import annotations

import csv
import io
import os
import subprocess
import tempfile
import threading
import time

import cv2
import numpy as np

from ..core.config import settings
from ..core.image_validation import load_image

cv2.setNumThreads(1)

_version_lock = threading.Lock()
_version: str | None = None
_paddle = None
_paddle_lock = threading.Lock()


def tesseract_version() -> str:
    global _version
    if _version is None:
        with _version_lock:
            if _version is None:
                try:
                    out = subprocess.run(
                        [settings.tesseract_cmd, "--version"],
                        capture_output=True,
                        text=True,
                        timeout=10,
                    )
                    _version = (out.stdout or out.stderr).splitlines()[0].strip()
                except Exception:
                    _version = "tesseract/unknown"
    return _version


def _decode(data: bytes) -> np.ndarray:
    arr = np.frombuffer(data, dtype=np.uint8)
    img = cv2.imdecode(arr, cv2.IMREAD_COLOR)
    if img is None:
        raise ValueError("no se pudo decodificar la imagen")
    return img


def _deskew(img: np.ndarray) -> np.ndarray:
    coords = np.column_stack(np.where(img < 128))
    if len(coords) < 200:
        return img
    if len(coords) > 20_000:
        step = len(coords) // 20_000 + 1
        coords = coords[::step]
    angle = cv2.minAreaRect(coords[:, ::-1].astype(np.float32))[-1]
    if angle < -45:
        angle = 90 + angle
    if abs(angle) < 0.4 or abs(angle) > 15:
        return img
    h, w = img.shape
    m = cv2.getRotationMatrix2D((w / 2, h / 2), angle, 1.0)
    return cv2.warpAffine(img, m, (w, h), flags=cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)


def _preprocess_image(img: np.ndarray, mode: str = "auto") -> np.ndarray:
    gray = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    h, w = gray.shape
    longest = max(h, w)
    if longest < 1600:
        scale = 1600 / longest
        gray = cv2.resize(gray, None, fx=scale, fy=scale, interpolation=cv2.INTER_CUBIC)
    elif longest > 2400:
        scale = 2400 / longest
        gray = cv2.resize(gray, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)

    if mode == "none":
        return gray
    if mode == "binary":
        gray = cv2.bilateralFilter(gray, 5, 50, 50)
        gray = cv2.adaptiveThreshold(
            gray, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C, cv2.THRESH_BINARY, 31, 11
        )
        return _deskew(gray)

    # Modo por defecto suave (CLAHE): preserva caracteres en fotos con sombras sin destruirlos.
    clahe = cv2.createCLAHE(clipLimit=2.0, tileGridSize=(8, 8))
    return clahe.apply(gray)


def preprocess(data: bytes, mode: str = "auto") -> np.ndarray:
    return _preprocess_image(_decode(data), mode)


def preprocess_path(path: str, mode: str = "auto") -> np.ndarray:
    return _preprocess_image(load_image(path), mode)


def _parse_tsv(tsv: str) -> tuple[str, list[dict]]:
    reader = csv.DictReader(io.StringIO(tsv), delimiter="\t")
    lines: dict[tuple[int, int, int], list[dict]] = {}

    for row in reader:
        if row.get("level") != "5":
            continue
        text = (row.get("text") or "").strip()
        if not text:
            continue
        try:
            conf = float(row.get("conf") or -1)
        except ValueError:
            conf = -1
        if conf < 0:
            continue
        key = (
            int(row.get("block_num") or 0),
            int(row.get("par_num") or 0),
            int(row.get("line_num") or 0),
        )
        left = int(row.get("left") or 0)
        top = int(row.get("top") or 0)
        width = int(row.get("width") or 0)
        height = int(row.get("height") or 0)
        lines.setdefault(key, []).append(
            {
                "text": text,
                "conf": conf,
                "left": left,
                "top": top,
                "right": left + width,
                "bottom": top + height,
            }
        )

    blocks: list[dict] = []
    for idx, key in enumerate(sorted(lines)):
        words = lines[key]
        blocks.append(
            {
                "text": " ".join(w["text"] for w in words),
                "bbox": [
                    float(min(w["left"] for w in words)),
                    float(min(w["top"] for w in words)),
                    float(max(w["right"] for w in words)),
                    float(max(w["bottom"] for w in words)),
                ],
                "confidence": round(sum(w["conf"] for w in words) / len(words) / 100.0, 4),
                "line": idx,
            }
        )

    return "\n".join(b["text"] for b in blocks), blocks


def _run_tesseract(img: np.ndarray, lang: str, psm: int) -> tuple[str, list[dict]]:
    with tempfile.TemporaryDirectory(prefix="mednexo-tesseract-") as tmpdir:
        tmp_path = os.path.join(tmpdir, "input.png")
        if not cv2.imwrite(tmp_path, img):
            raise ValueError("no se pudo escribir la imagen temporal")

        env = {
            **os.environ,
            "OMP_THREAD_LIMIT": "1",
            "TMPDIR": tmpdir,
        }

        def run(config: str) -> subprocess.CompletedProcess:
            cmd = [
                settings.tesseract_cmd,
                tmp_path,
                "stdout",
                "-l",
                lang,
                "--psm",
                str(psm),
            ]
            if config:
                cmd.append(config)
            return subprocess.run(
                cmd,
                capture_output=True,
                timeout=settings.ocr_subprocess_timeout_s,
                env=env,
                cwd=tmpdir,
            )

        proc = run("tsv")
        if proc.returncode != 0:
            raise RuntimeError(proc.stderr.decode("utf-8", "replace")[:300])

        text, blocks = _parse_tsv(proc.stdout.decode("utf-8", "replace"))
        if not blocks:
            plain = run("")
            text = plain.stdout.decode("utf-8", "replace").strip()
    return text, blocks


def _get_paddle():
    global _paddle
    if not settings.enable_paddle:
        raise ValueError("PaddleOCR deshabilitado (AI_ENABLE_PADDLE=false)")
    if _paddle is None:
        with _paddle_lock:
            if _paddle is None:
                from paddleocr import PaddleOCR  # import perezoso y opcional

                _paddle = PaddleOCR(lang="es")
    return _paddle


def _run_paddle(img: np.ndarray) -> tuple[str, list[dict]]:
    engine = _get_paddle()
    if hasattr(engine, "predict"):
        raw = engine.predict(img)
    else:  # API 2.x
        raw = engine.ocr(img, cls=True)

    blocks: list[dict] = []
    for page in raw or []:
        items = page.get("rec_texts") if isinstance(page, dict) else page
        if not isinstance(items, list):
            continue
        for item in items:
            if isinstance(item, (list, tuple)) and len(item) == 2 and isinstance(item[1], (list, tuple)):
                box, (txt, conf) = item
            else:
                continue
            xs = [p[0] for p in box]
            ys = [p[1] for p in box]
            blocks.append(
                {
                    "text": txt,
                    "bbox": [float(min(xs)), float(min(ys)), float(max(xs)), float(max(ys))],
                    "confidence": float(conf),
                    "line": len(blocks),
                }
            )
    return "\n".join(b["text"] for b in blocks), blocks


def _extract_image(
    img: np.ndarray,
    lang: str,
    psm: int,
    engine: str,
    preprocess_mode: str,
    start: float,
) -> dict:
    height, width = img.shape[:2]

    if engine == "paddle":
        text, blocks = _run_paddle(img)
        model, version = "paddleocr", "3.x"
    else:
        text, blocks = _run_tesseract(img, lang, psm)
        model, version = "tesseract", tesseract_version()

    return {
        "text": text,
        "blocks": blocks,
        "meta": {
            "model": model,
            "version": version,
            "latency_ms": int((time.perf_counter() - start) * 1000),
            "engine": engine,
            "preprocess": preprocess_mode,
            "lang": lang,
            "psm": psm,
            "width": width,
            "height": height,
            "blocks": len(blocks),
        },
    }


def extract(
    data: bytes,
    lang: str = "spa+eng",
    psm: int = 6,
    engine: str = "tesseract",
    preprocess_mode: str = "auto",
) -> dict:
    start = time.perf_counter()
    img = preprocess(data, mode=preprocess_mode)
    return _extract_image(img, lang, psm, engine, preprocess_mode, start)


def extract_image(
    img: np.ndarray,
    lang: str = "spa+eng",
    psm: int = 6,
    engine: str = "tesseract",
    preprocess_mode: str = "auto",
) -> dict:
    start = time.perf_counter()
    prepared = _preprocess_image(img, mode=preprocess_mode)
    return _extract_image(prepared, lang, psm, engine, preprocess_mode, start)


def extract_path(
    path: str,
    lang: str = "spa+eng",
    psm: int = 6,
    engine: str = "tesseract",
    preprocess_mode: str = "auto",
) -> dict:
    return extract_image(
        load_image(path),
        lang=lang,
        psm=psm,
        engine=engine,
        preprocess_mode=preprocess_mode,
    )
