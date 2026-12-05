from __future__ import annotations

import secrets

import pytest

from app.core.config import settings
from app.main import create_app, validate_internal_token


@pytest.mark.parametrize(
    "token",
    [
        "",
        "   ",
        "corto",
        "dev-internal-" + "0" * 20,
        "change-me",
        "test-internal-" + "0" * 20,
    ],
)
def test_internal_token_rejected(token: str) -> None:
    with pytest.raises(RuntimeError):
        validate_internal_token(token)


def test_internal_token_accepts_random_32_bytes() -> None:
    validate_internal_token(secrets.token_hex(32))


@pytest.mark.parametrize("token", ["", "corto", "dev-internal-" + "0" * 20])
def test_create_app_fails_with_invalid_token(monkeypatch, token: str) -> None:
    monkeypatch.setattr(settings, "internal_token", token)
    with pytest.raises(RuntimeError):
        create_app()


def test_create_app_starts_with_valid_token(monkeypatch) -> None:
    monkeypatch.setattr(settings, "internal_token", secrets.token_hex(32))
    app = create_app()
    assert app.title == "MedNexo AI Service"
