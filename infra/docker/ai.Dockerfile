# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
FROM python:3.13-slim@sha256:8ecf205d1da0963036b80808e1d91b2a92c6eb305ecf9e663b5b4934e33d0f1f

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    OMP_NUM_THREADS=1 \
    OPENBLAS_NUM_THREADS=1 \
    MKL_NUM_THREADS=1 \
    NUMEXPR_NUM_THREADS=1 \
    MALLOC_ARENA_MAX=2 \
    TMPDIR=/tmp

RUN apt-get update && apt-get install -y --no-install-recommends \
      tesseract-ocr tesseract-ocr-spa tesseract-ocr-eng \
      ffmpeg libgomp1 curl \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY services/ai/requirements.lock ./
RUN pip install --no-cache-dir --require-hashes --no-deps -r requirements.lock

COPY services/ai/models.lock.json ./
COPY services/ai/app ./app

# Modelo spaCy del DeID: descarga fija + SHA-256 del manifiesto.
RUN python -m app.tools.install_spacy

# Pre-descarga los modelos ONNX de RapidOCR (PP-OCR Latin) para arranque offline.
# La librería verifica el SHA-256 de cada archivo; además lo comprobamos contra
# nuestro manifiesto para detectar cambios de versión.
RUN python -c "from app.adapters.ocr_rapid import _get_engine; print(_get_engine()[1])" \
 && python -m app.core.models check \
 && python -m app.core.models rapidocr

RUN useradd -m -u 10001 ai && chown -R ai:ai /app
USER ai
EXPOSE 8000
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1"]
