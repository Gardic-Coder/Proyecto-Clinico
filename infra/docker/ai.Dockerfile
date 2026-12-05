# syntax=docker/dockerfile:1
FROM python:3.13-slim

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
COPY services/ai/requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt \
 && python -m spacy download es_core_news_md

COPY services/ai/app ./app

# Pre-descarga los modelos ONNX de RapidOCR (PP-OCR Latin) para arranque offline.
RUN python -c "from app.adapters.ocr_rapid import _get_engine; print(_get_engine()[1])"

RUN useradd -m -u 10001 ai && chown -R ai:ai /app
USER ai
EXPOSE 8000
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1"]
