#!/usr/bin/env python3
"""Valida los JSON Schemas de contratos y sus fixtures canónicos.

Uso:
    python3 packages/contracts/validate_schemas.py
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

from jsonschema import Draft202012Validator
from jsonschema.exceptions import SchemaError


ROOT = Path(__file__).resolve().parent
SCHEMAS = ROOT / "schemas"
FIXTURES = ROOT / "fixtures"


def load(path: Path) -> dict:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def check_schema(name: str) -> Draft202012Validator:
    schema = load(SCHEMAS / name)
    try:
        Draft202012Validator.check_schema(schema)
    except SchemaError as exc:
        raise SystemExit(f"Schema inválido {name}: {exc.message}") from exc
    return Draft202012Validator(schema)


def validate_fixture(validator: Draft202012Validator, name: str) -> None:
    fixture = load(FIXTURES / name)
    errors = sorted(validator.iter_errors(fixture), key=lambda e: list(e.path))
    if errors:
        print(f"✗ {name} no valida:", file=sys.stderr)
        for error in errors:
            path = ".".join(str(part) for part in error.path) or "<root>"
            print(f"  - {path}: {error.message}", file=sys.stderr)
        raise SystemExit(1)
    print(f"✓ {name}")


def main() -> int:
    # Validar sintaxis de todos los JSON Schemas publicados en contracts/schemas.
    validators: dict[str, Draft202012Validator] = {}
    for schema_path in sorted(SCHEMAS.glob("*.schema.json")):
        validators[schema_path.name] = check_schema(schema_path.name)
        print(f"✓ schema {schema_path.name}")

    validate_fixture(validators["template.v1.schema.json"], "template-v1-legacy.json")
    validate_fixture(validators["template.v2.schema.json"], "template-v2-example.json")
    validate_fixture(validators["note.v2.schema.json"], "note-v2-example.json")
    validate_fixture(validators["note-fragment.v1.schema.json"], "note-fragment-example.json")
    print(f"Contratos OK ({len(validators)} schemas)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
