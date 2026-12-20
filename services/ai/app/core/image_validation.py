"""Validación y decodificación segura de imágenes.

Nunca se entrega a OpenCV/Tesseract el archivo original. Primero se valida con
Pillow (formato, dimensiones y límite de píxeles) y se devuelve un ndarray BGR
acotado. Cualquier payload anexado a un archivo políglota se descarta al pasar
a píxeles.
"""

from __future__ import annotations

from pathlib import Path

import cv2
import numpy as np
from PIL import Image, ImageOps, UnidentifiedImageError

from .config import settings

ALLOWED_FORMATS = frozenset({"JPEG", "PNG", "WEBP", "BMP", "TIFF"})
FORMAT_EXTS = {
    "JPEG": frozenset({"jpg", "jpeg"}),
    "PNG": frozenset({"png"}),
    "WEBP": frozenset({"webp"}),
    "BMP": frozenset({"bmp"}),
    "TIFF": frozenset({"tif", "tiff"}),
}
MAX_SIDE = 2400


class InvalidImage(ValueError):
    """El archivo no es una imagen válida o no está permitido."""


class ImageTooLarge(ValueError):
    """La imagen supera el límite de píxeles."""


def load_image(path: str | Path, expected_ext: str | None = None) -> np.ndarray:
    """Valida y devuelve una imagen BGR acotada a MAX_SIDE."""
    Image.MAX_IMAGE_PIXELS = settings.max_image_pixels
    try:
        with Image.open(path) as probe:
            if probe.format not in ALLOWED_FORMATS:
                raise InvalidImage("formato de imagen no permitido")
            if expected_ext:
                ext = expected_ext.lower().lstrip(".")
                if ext not in FORMAT_EXTS.get(probe.format, frozenset()):
                    raise InvalidImage("la extensión no coincide con la imagen")
            if getattr(probe, "n_frames", 1) != 1:
                raise InvalidImage("imágenes animadas no permitidas")
            width, height = probe.size
            if width <= 0 or height <= 0:
                raise InvalidImage("dimensiones de imagen inválidas")
            if width * height > settings.max_image_pixels:
                raise ImageTooLarge("imagen demasiado grande")
            probe.verify()

        with Image.open(path) as image:
            image = ImageOps.exif_transpose(image)
            if image.mode in ("RGBA", "LA") or (
                image.mode == "P" and "transparency" in image.info
            ):
                rgba = image.convert("RGBA")
                background = Image.new("RGB", rgba.size, (255, 255, 255))
                background.paste(rgba, mask=rgba.split()[-1])
                image = background
            else:
                image = image.convert("RGB")
            image.thumbnail((MAX_SIDE, MAX_SIDE), Image.Resampling.LANCZOS)
            rgb = np.asarray(image)
    except Image.DecompressionBombError as exc:
        raise ImageTooLarge("imagen demasiado grande") from exc
    except (InvalidImage, ImageTooLarge):
        raise
    except (UnidentifiedImageError, OSError, SyntaxError, ValueError) as exc:
        raise InvalidImage("no se pudo decodificar la imagen") from exc

    if rgb.size == 0:
        raise InvalidImage("imagen vacía")
    return cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR)
