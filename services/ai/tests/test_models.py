from __future__ import annotations

import hashlib
from pathlib import Path

import pytest

from app.core.models import (
    load_manifest,
    sha256_file,
    validate_manifest,
    verify_embeddings,
    verify_files,
    verify_rapidocr,
    verify_spacy_wheel,
    verify_whisper,
)


def _write(path: Path, content: bytes) -> str:
    path.write_bytes(content)
    return sha256_file(path)


def test_sha256_file(tmp_path: Path) -> None:
    path = tmp_path / "archivo.bin"
    path.write_bytes(b"mednexo")
    assert sha256_file(path) == hashlib.sha256(b"mednexo").hexdigest()


def test_manifest_is_complete_and_hashes_are_valid() -> None:
    manifest = load_manifest()
    assert validate_manifest(manifest) == []
    assert manifest["whisper"]["repo"] == "Systran/faster-whisper-small"
    assert "model.bin" in manifest["whisper"]["files"]
    assert "latin_PP-OCRv5_rec_mobile.onnx" in manifest["rapidocr"]["models"]
    assert manifest["embeddings"]["mobile"]["repo"] == "intfloat/multilingual-e5-small"
    assert manifest["embeddings"]["server"]["repo"] == "BAAI/bge-m3"
    assert "onnx/model_qint8_avx512_vnni.onnx" in manifest["embeddings"]["mobile"]["files"]


def test_config_defaults_match_manifest() -> None:
    from app.core.config import settings

    manifest = load_manifest()
    assert settings.whisper_model_repo == manifest["whisper"]["repo"]
    assert settings.whisper_model_revision == manifest["whisper"]["revision"]


def test_verify_files_ok(tmp_path: Path) -> None:
    expected = {
        "a.bin": _write(tmp_path / "a.bin", b"a"),
        "b.bin": _write(tmp_path / "b.bin", b"b"),
    }
    assert verify_files(tmp_path, expected, "test") == []


def test_verify_files_detects_missing_and_mismatch(tmp_path: Path) -> None:
    (tmp_path / "a.bin").write_bytes(b"a")
    errors = verify_files(
        tmp_path,
        {
            "a.bin": "0" * 64,
            "b.bin": "1" * 64,
        },
        "test",
    )
    assert len(errors) == 2
    assert any("checksum distinto" in error for error in errors)
    assert any("falta" in error for error in errors)


def test_verify_whisper_ok(tmp_path: Path) -> None:
    files = {"config.json": b"{}", "model.bin": b"modelo"}
    expected = {name: _write(tmp_path / name, data) for name, data in files.items()}
    manifest = {"version": 1, "whisper": {"files": expected}}
    assert verify_whisper(tmp_path, manifest) == []


def test_verify_rapidocr_ok(tmp_path: Path) -> None:
    name = "latin_PP-OCRv5_rec_mobile.onnx"
    digest = _write(tmp_path / name, b"onnx")
    manifest = {"version": 1, "rapidocr": {"models": {name: digest}}}
    assert verify_rapidocr(tmp_path, manifest) == []


def test_verify_embeddings_ok(tmp_path: Path) -> None:
    name = "onnx/model_qint8_avx512_vnni.onnx"
    (tmp_path / "onnx").mkdir()
    digest = _write(tmp_path / name, b"onnx-e5")
    manifest = {
        "version": 1,
        "embeddings": {"mobile": {"files": {name: digest}}},
    }
    assert verify_embeddings(tmp_path, "mobile", manifest) == []


def test_verify_embeddings_unknown_kind(tmp_path: Path) -> None:
    with pytest.raises(ValueError, match="desconocido"):
        verify_embeddings(tmp_path, "otro", {"version": 1, "embeddings": {}})


def test_verify_spacy_wheel_detects_mismatch(tmp_path: Path) -> None:
    wheel = tmp_path / "modelo.whl"
    wheel.write_bytes(b"rueda")
    manifest = {
        "version": 1,
        "spacy": {"es_core_news_md": {"sha256": "0" * 64}},
    }
    errors = verify_spacy_wheel(wheel, manifest)
    assert len(errors) == 1
    assert "checksum distinto" in errors[0]


def test_whisper_missing_and_download_disabled(monkeypatch) -> None:
    from app.adapters import asr_whisper
    from app.core.config import settings

    monkeypatch.setattr(settings, "whisper_model_dir", "")
    monkeypatch.setattr(settings, "allow_model_download", False)
    with pytest.raises(RuntimeError, match="no predescargado"):
        asr_whisper._resolved_path()
