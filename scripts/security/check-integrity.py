#!/usr/bin/env python3
"""Verificador multiplataforma de reproducibilidad e integridad (SEC-20 / #141).

Valida sin requerir Docker ni red:
  1. `gradle-wrapper.properties` incluye `distributionSha256Sum` (64 hex).
  2. `apps/mobile/android/gradle/verification-metadata.xml` es XML válido y
     coincide con el SHA-256 del wrapper.
  3. Lockfiles Python (`services/ai/requirements.lock`,
     `services/ai/requirements-dev.lock`, `bench/requirements.lock`,
     `scripts/rag/requirements.lock`) fijan versiones con `==` y `--hash=sha256:`.
  4. `services/ai/models.lock.json` declara hashes SHA-256 válidos.
  5. Imágenes en `infra/docker/*.Dockerfile` y `infra/compose/*.yaml` /
     `infra/deploy/compose.prod.yaml` están fijadas por digest `@sha256:`.
  6. Actions externas en `.github/workflows/*.yml` están fijadas por SHA-1 de 40 hex.

Uso:
    python scripts/security/check-integrity.py
    python scripts/security/check-integrity.py --selftest
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
ACTION_USES_RE = re.compile(r"^\s*-?\s*uses:\s*([^\s#]+)")
ACTION_SHA_RE = re.compile(r"@[0-9a-f]{40}$")
DOCKER_IMAGE_RE = re.compile(
    r"^\s*(?:FROM(?:\s+--platform=\S+)?|image:)\s+([^\s#]+)", re.IGNORECASE
)


def check_gradle_wrapper(root: Path, errors: list[str]) -> str | None:
    props_path = (
        root / "apps" / "mobile" / "android" / "gradle" / "wrapper" / "gradle-wrapper.properties"
    )
    if not props_path.exists():
        errors.append(f"Falta {props_path}")
        return None
    sha_val: str | None = None
    for line in props_path.read_text(encoding="utf-8").splitlines():
        if line.strip().startswith("distributionSha256Sum="):
            sha_val = line.split("=", 1)[1].strip()
    if not sha_val or not SHA256_RE.match(sha_val):
        errors.append("gradle-wrapper.properties sin distributionSha256Sum SHA-256 válido")
        return None

    meta_path = root / "apps" / "mobile" / "android" / "gradle" / "verification-metadata.xml"
    if not meta_path.exists():
        errors.append("Falta apps/mobile/android/gradle/verification-metadata.xml")
        return sha_val
    try:
        tree = ET.parse(meta_path)
        xml_text = ET.tostring(tree.getroot(), encoding="unicode")
        if sha_val not in xml_text:
            errors.append("verification-metadata.xml no incluye el distributionSha256Sum actual")
    except ET.ParseError as exc:
        errors.append(f"verification-metadata.xml XML inválido: {exc}")
    return sha_val


def check_python_lockfile(lock_path: Path, errors: list[str]) -> None:
    if not lock_path.exists():
        errors.append(f"Falta lockfile Python: {lock_path}")
        return
    text = lock_path.read_text(encoding="utf-8")
    has_hash = False
    for lineno, raw in enumerate(text.splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#") or line.startswith("-"):
            if "--hash=sha256:" in line:
                digest = line.split("--hash=sha256:", 1)[1].split()[0].rstrip("\\")
                if not SHA256_RE.match(digest):
                    errors.append(f"{lock_path}:{lineno} hash SHA-256 inválido: {digest}")
                else:
                    has_hash = True
            continue
        if "==" not in line:
            errors.append(f"{lock_path}:{lineno} dependencia sin pin exacto '==': {line}")
    if not has_hash:
        errors.append(f"{lock_path} no contiene ningún --hash=sha256:")


def check_models_lock(root: Path, errors: list[str]) -> None:
    models_path = root / "services" / "ai" / "models.lock.json"
    if not models_path.exists():
        errors.append("Falta services/ai/models.lock.json")
        return
    raw = models_path.read_text(encoding="utf-8")
    json.loads(raw)
    if not re.search(r"[0-9a-f]{64}", raw):
        errors.append("services/ai/models.lock.json no contiene checksums SHA-256")


def check_action_pins(root: Path, errors: list[str]) -> None:
    wf_dir = root / ".github" / "workflows"
    for wf in sorted(wf_dir.glob("*.yml")):
        for lineno, line in enumerate(wf.read_text(encoding="utf-8").splitlines(), 1):
            m = ACTION_USES_RE.match(line)
            if not m:
                continue
            ref = m.group(1)
            if ref.startswith("./"):
                continue
            if not ACTION_SHA_RE.search(ref):
                errors.append(f"{wf.name}:{lineno} action sin SHA completo de 40 hex: {ref}")


def check_image_pins(root: Path, errors: list[str]) -> None:
    files = list((root / "infra" / "docker").glob("*.Dockerfile")) + [
        root / "infra" / "compose" / "compose.yaml",
        root / "infra" / "deploy" / "compose.prod.yaml",
    ]
    for path in files:
        if not path.exists():
            continue
        for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            stripped = line.strip()
            if stripped.startswith("#"):
                continue
            m = DOCKER_IMAGE_RE.match(stripped)
            if not m:
                continue
            img = m.group(1)
            # Permitir etapas internas de multi-stage (AS builder / FROM builder) o variables de imagen propia
            if "${" in img or img in {"builder", "build", "base", "scratch"}:
                continue
            if "@sha256:" not in img:
                errors.append(f"{path.relative_to(root)}:{lineno} imagen sin @sha256: {img}")


def run_selftest() -> int:
    """Demuestra que alterar un hash en un lockfile hace fallar la verificación."""
    with tempfile.TemporaryDirectory() as td:
        fake_lock = Path(td) / "tampered.lock"
        fake_lock.write_text(
            "httpx==0.28.1 \\\n    --hash=sha256:NOT_A_VALID_HASH\n",
            encoding="utf-8",
        )
        errs: list[str] = []
        check_python_lockfile(fake_lock, errs)
        if not errs:
            print("ERROR: selftest no detectó hash manipulado", file=sys.stderr)
            return 1
    print("✓ selftest SEC-20 OK (hash manipulado detectado y rechazado).")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Verifica integridad SEC-20.")
    parser.add_argument("--selftest", action="store_true")
    args = parser.parse_args()

    errors: list[str] = []
    check_gradle_wrapper(ROOT, errors)
    for rel in [
        "services/ai/requirements.lock",
        "services/ai/requirements-dev.lock",
        "bench/requirements.lock",
        "scripts/rag/requirements.lock",
    ]:
        check_python_lockfile(ROOT / rel, errors)
    check_models_lock(ROOT, errors)
    check_action_pins(ROOT, errors)
    check_image_pins(ROOT, errors)

    if errors:
        for e in errors:
            print(f"✗ {e}", file=sys.stderr)
        return 1

    print("✓ Verificación de integridad SEC-20 OK (Gradle, Python locks, models, Actions, Docker).")
    if args.selftest:
        return run_selftest()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
