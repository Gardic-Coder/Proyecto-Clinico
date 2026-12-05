"""Allowlist de opciones OCR controladas por el cliente."""

from __future__ import annotations

from .config import settings

ALLOWED_LANGS = frozenset({"spa", "eng", "spa+eng"})
ALLOWED_PSM = frozenset({3, 4, 6, 11, 12, 13})
ALLOWED_ENGINES = frozenset({"rapidocr", "tesseract"})
ALLOWED_PREPROCESS = frozenset({"auto", "none", "binary", "contrast"})


class InvalidOCROptions(ValueError):
    """Opción OCR fuera de la allowlist."""


def validate_ocr_options(
    lang: str, psm: int, engine: str, preprocess: str
) -> tuple[str, int, str, str]:
    lang = (lang or "").strip().lower()
    engine = (engine or "").strip().lower()
    preprocess = (preprocess or "").strip().lower()

    if lang not in ALLOWED_LANGS:
        raise InvalidOCROptions("lang no permitido")
    if psm not in ALLOWED_PSM:
        raise InvalidOCROptions("psm no permitido")
    if engine and engine not in ALLOWED_ENGINES:
        raise InvalidOCROptions("engine no permitido")
    if preprocess not in ALLOWED_PREPROCESS:
        raise InvalidOCROptions("preprocess no permitido")

    chosen_engine = engine or settings.ocr_engine or "rapidocr"
    if chosen_engine not in ALLOWED_ENGINES:
        raise InvalidOCROptions("engine no permitido")
    if preprocess == "binary" and chosen_engine != "tesseract":
        raise InvalidOCROptions("preprocess binary requiere tesseract")
    return lang, psm, chosen_engine, preprocess
