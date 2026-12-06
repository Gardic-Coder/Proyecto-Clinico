"""Configuración por variables de entorno.

Python 3.13 es deliberado: PaddlePaddle (comparador de OCR) aún no publica
ruedas para 3.14. Ver docs/adr/0004.
"""

from functools import lru_cache
from typing import Literal

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(populate_by_name=True, extra="ignore")

    role: str = Field("all", validation_alias="AI_ROLE")
    environment: Literal["dev", "staging", "production"] = Field(
        "production", validation_alias="MEDNEXO_ENV"
    )
    internal_token: str = Field("", validation_alias="AI_TOKEN")
    max_upload_mb: int = Field(50, validation_alias="MAX_UPLOAD_MB")
    max_image_pixels: int = Field(16_000_000, validation_alias="MAX_IMAGE_PIXELS")
    max_audio_seconds: int = Field(900, validation_alias="MAX_AUDIO_SECONDS")
    ocr_timeout_s: float = Field(60.0, validation_alias="OCR_TIMEOUT_S")
    ocr_subprocess_timeout_s: float = Field(
        30.0, validation_alias="OCR_SUBPROCESS_TIMEOUT_S"
    )
    asr_timeout_s: float = Field(1200.0, validation_alias="ASR_TIMEOUT_S")
    rate_limit_rpm: int = Field(120, validation_alias="AI_RATE_LIMIT_RPM")
    rate_limit_ip_rpm: int = Field(120, validation_alias="AI_RATE_LIMIT_IP_RPM")

    tesseract_cmd: str = Field("tesseract", validation_alias="TESSERACT_CMD")
    ocr_engine: str = Field("rapidocr", validation_alias="OCR_ENGINE")
    enable_paddle: bool = Field(False, validation_alias="AI_ENABLE_PADDLE")

    whisper_model: str = Field("small", validation_alias="WHISPER_MODEL")
    whisper_model_repo: str = Field(
        "Systran/faster-whisper-small", validation_alias="WHISPER_MODEL_REPO"
    )
    whisper_model_revision: str = Field(
        "536b0662742c02347bc0e980a01041f333bce120",
        validation_alias="WHISPER_MODEL_REVISION",
    )
    whisper_model_dir: str = Field("", validation_alias="WHISPER_MODEL_DIR")
    whisper_compute_type: str = Field("int8", validation_alias="WHISPER_COMPUTE_TYPE")
    whisper_cpu_threads: int = Field(2, validation_alias="WHISPER_CPU_THREADS")
    whisper_vad: bool = Field(True, validation_alias="WHISPER_VAD")
    allow_model_download: bool = Field(True, validation_alias="AI_ALLOW_MODEL_DOWNLOAD")

    spacy_model: str = Field("es_core_news_md", validation_alias="SPACY_MODEL")
    embeddings_dir: str = Field("/models/embeddings", validation_alias="EMBEDDINGS_DIR")

    @property
    def max_upload_bytes(self) -> int:
        return self.max_upload_mb * 1024 * 1024

    @property
    def max_body_bytes(self) -> int:
        """Margen para el envoltorio multipart sobre el archivo."""
        return self.max_upload_bytes + (1 << 20)

    @property
    def debug_allowed(self) -> bool:
        return self.environment == "dev"


@lru_cache
def get_settings() -> Settings:
    return Settings()


settings = get_settings()
