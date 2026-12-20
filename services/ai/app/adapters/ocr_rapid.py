"""OCR neuronal con RapidOCR (PP-OCR sobre ONNX Runtime) para español/latín.

Mucho más robusto que Tesseract en fotos tomadas con celular (sombras,
inclinación, tablas de laboratorio y contraste irregular) sin requerir el
stack pesado de PaddlePaddle ni GPU.
"""

from __future__ import annotations

import threading
import time

import cv2
import numpy as np

from ..core.image_validation import load_image

cv2.setNumThreads(1)

_engine = None
_engine_version = "rapidocr/unknown"
_engine_lock = threading.Lock()


def is_loaded() -> bool:
    return _engine is not None


def _build_engine():
    from rapidocr import EngineType, LangDet, LangRec, ModelType, OCRVersion, RapidOCR

    # Priorizamos PP-OCRv5 con diccionario LATIN (incluye tildes y ñ), con fallback a PP-OCRv4.
    candidates = [
        (
            "ppocrv5-latin",
            {
                "Det.engine_type": EngineType.ONNXRUNTIME,
                "Det.ocr_version": OCRVersion.PPOCRV5,
                "Det.lang_type": LangDet.CH,
                "Det.model_type": ModelType.MOBILE,
                "Cls.engine_type": EngineType.ONNXRUNTIME,
                "Cls.ocr_version": OCRVersion.PPOCRV5,
                "Cls.model_type": ModelType.MOBILE,
                "Rec.engine_type": EngineType.ONNXRUNTIME,
                "Rec.ocr_version": OCRVersion.PPOCRV5,
                "Rec.lang_type": LangRec.LATIN,
                "Rec.model_type": ModelType.MOBILE,
            },
        ),
        (
            "ppocrv4-latin",
            {
                "Det.engine_type": EngineType.ONNXRUNTIME,
                "Det.ocr_version": OCRVersion.PPOCRV4,
                "Det.lang_type": LangDet.CH,
                "Det.model_type": ModelType.MOBILE,
                "Cls.engine_type": EngineType.ONNXRUNTIME,
                "Cls.ocr_version": OCRVersion.PPOCRV4,
                "Cls.model_type": ModelType.MOBILE,
                "Rec.engine_type": EngineType.ONNXRUNTIME,
                "Rec.ocr_version": OCRVersion.PPOCRV4,
                "Rec.lang_type": LangRec.LATIN,
                "Rec.model_type": ModelType.MOBILE,
            },
        ),
    ]

    dummy = np.full((64, 160, 3), 255, dtype=np.uint8)
    cv2.putText(dummy, "MedNexo", (10, 40), cv2.FONT_HERSHEY_SIMPLEX, 0.8, (0, 0, 0), 2)

    last_err: Exception | None = None
    for label, params in candidates:
        try:
            eng = RapidOCR(params=params)
            # Ejecuta una inferencia mínima para forzar descarga y validación de Det+Cls+Rec.
            eng(dummy)
            return eng, f"rapidocr/{label}"
        except Exception as exc:  # noqa: BLE001
            last_err = exc
    raise RuntimeError(f"no se pudo inicializar RapidOCR: {last_err}") from last_err


def _get_engine():
    global _engine, _engine_version
    if _engine is None:
        with _engine_lock:
            if _engine is None:
                _engine, _engine_version = _build_engine()
    return _engine, _engine_version


def _prepare_image(img: np.ndarray, preprocess_mode: str = "auto") -> np.ndarray:
    h, w = img.shape[:2]
    longest = max(h, w)
    if longest > 2400:
        scale = 2400 / longest
        img = cv2.resize(img, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    elif longest < 960 and preprocess_mode != "none":
        scale = 960 / longest
        img = cv2.resize(img, None, fx=scale, fy=scale, interpolation=cv2.INTER_CUBIC)

    if preprocess_mode == "contrast":
        lab = cv2.cvtColor(img, cv2.COLOR_BGR2LAB)
        l_ch, a_ch, b_ch = cv2.split(lab)
        clahe = cv2.createCLAHE(clipLimit=2.2, tileGridSize=(8, 8))
        l_ch = clahe.apply(l_ch)
        img = cv2.cvtColor(cv2.merge((l_ch, a_ch, b_ch)), cv2.COLOR_LAB2BGR)

    return img


def _decode_and_resize(data: bytes, preprocess_mode: str = "auto") -> np.ndarray:
    arr = np.frombuffer(data, dtype=np.uint8)
    img = cv2.imdecode(arr, cv2.IMREAD_COLOR)
    if img is None:
        raise ValueError("no se pudo decodificar la imagen")
    return _prepare_image(img, preprocess_mode)


def _order_reading_blocks(raw_items: list[dict]) -> tuple[str, list[dict]]:
    """Agrupa cajas por renglones (solapamiento vertical) y ordena izquierda->derecha."""
    if not raw_items:
        return "", []

    # Orden inicial por centro vertical.
    raw_items.sort(key=lambda b: (b["yc"], b["bbox"][0]))

    rows: list[list[dict]] = []
    for item in raw_items:
        placed = False
        for row in rows:
            # Altura media del renglón.
            avg_h = sum(r["h"] for r in row) / len(row)
            avg_yc = sum(r["yc"] for r in row) / len(row)
            if abs(item["yc"] - avg_yc) <= max(avg_h * 0.6, 12.0):
                row.append(item)
                placed = True
                break
        if not placed:
            rows.append([item])

    rows.sort(key=lambda r: sum(x["yc"] for x in r) / len(r))

    blocks: list[dict] = []
    lines_text: list[str] = []
    for line_idx, row in enumerate(rows):
        row.sort(key=lambda x: x["bbox"][0])
        lines_text.append("  ".join(x["text"] for x in row))
        for x in row:
            blocks.append(
                {
                    "text": x["text"],
                    "bbox": x["bbox"],
                    "confidence": round(x["confidence"], 4),
                    "line": line_idx,
                }
            )
    return "\n".join(lines_text), blocks


def _extract_image(
    img: np.ndarray, preprocess_mode: str, start: float
) -> dict:
    height, width = img.shape[:2]

    engine, version = _get_engine()
    res = engine(img)

    raw_items: list[dict] = []
    boxes = getattr(res, "boxes", None)
    txts = getattr(res, "txts", None)
    scores = getattr(res, "scores", None)

    if boxes is not None and txts is not None:
        scores_list = list(scores) if scores is not None else [1.0] * len(txts)
        for box, txt, conf in zip(boxes, txts, scores_list, strict=False):
            clean = str(txt).strip()
            if not clean:
                continue
            pts = np.asarray(box, dtype=np.float32)
            xs = pts[:, 0]
            ys = pts[:, 1]
            x1, y1, x2, y2 = float(xs.min()), float(ys.min()), float(xs.max()), float(ys.max())
            raw_items.append(
                {
                    "text": clean,
                    "bbox": [x1, y1, x2, y2],
                    "confidence": float(conf),
                    "yc": (y1 + y2) / 2.0,
                    "h": max(y2 - y1, 1.0),
                }
            )

    text, blocks = _order_reading_blocks(raw_items)
    return {
        "text": text,
        "blocks": blocks,
        "meta": {
            "model": "rapidocr",
            "version": version,
            "latency_ms": int((time.perf_counter() - start) * 1000),
            "engine": "rapidocr",
            "preprocess": preprocess_mode,
            "width": width,
            "height": height,
            "blocks": len(blocks),
        },
    }


def extract(data: bytes, preprocess_mode: str = "auto") -> dict:
    start = time.perf_counter()
    img = _decode_and_resize(data, preprocess_mode=preprocess_mode)
    return _extract_image(img, preprocess_mode, start)


def extract_image(img: np.ndarray, preprocess_mode: str = "auto") -> dict:
    """Procesa una imagen ya validada y acotada por `load_image`."""
    start = time.perf_counter()
    prepared = _prepare_image(img, preprocess_mode)
    return _extract_image(prepared, preprocess_mode, start)


def extract_path(path: str, preprocess_mode: str = "auto") -> dict:
    """Valida la imagen con Pillow y luego la procesa desde píxeles."""
    return extract_image(load_image(path), preprocess_mode)

