#!/usr/bin/env python3
"""Calcula y actualiza la versión SemVer+build de Flutter en pubspec.yaml.

Reglas de detección automática (--bump auto):
  1. Etiquetas de PR (--labels): major/breaking -> major; minor/feature -> minor; patch/fix/bug -> patch.
  2. Título de PR y mensajes de commit (--title / --commits-range):
     - BREAKING CHANGE o "<tipo>!:" -> major
     - "feat:" o "feat(...):"       -> minor
     - Resto                        -> patch
Siempre incrementa +BUILD_NUMBER salvo cuando --bump none.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

VERSION_LINE_RE = re.compile(
    r"^(version:\s*)(\d+)\.(\d+)\.(\d+)\+(\d+)(\s*)$",
    re.MULTILINE,
)
BREAKING_RE = re.compile(r"(?m)(?:BREAKING CHANGE|^[a-z]+(?:\([^)]+\))?!:)")
FEAT_RE = re.compile(r"(?m)^feat(?:\([^)]+\))?:")


def detect_bump(labels: list[str], title: str, commits_range: str) -> str:
    norm_labels = {lbl.strip().lower() for lbl in labels if lbl.strip()}
    if norm_labels & {"major", "breaking", "breaking-change"}:
        return "major"
    if norm_labels & {"minor", "feature", "enhancement"}:
        return "minor"
    if norm_labels & {"patch", "fix", "bug", "hotfix"}:
        return "patch"

    messages: list[str] = []
    if title.strip():
        messages.append(title.strip())
    if commits_range.strip():
        proc = subprocess.run(
            ["git", "log", "--format=%s%n%b", commits_range],
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode == 0 and proc.stdout.strip():
            messages.append(proc.stdout)
        else:
            # Fallback para Squash & Merge (el SHA original de la rama puede no existir en master).
            fb = subprocess.run(
                ["git", "log", "-1", "--format=%s%n%b", "HEAD"],
                capture_output=True,
                text=True,
                check=False,
            )
            if fb.returncode == 0 and fb.stdout.strip():
                messages.append(fb.stdout)

    combined = "\n".join(messages)
    if BREAKING_RE.search(combined):
        return "major"
    if FEAT_RE.search(combined):
        return "minor"
    return "patch"


def compute_next(major: int, minor: int, patch: int, build: int, kind: str) -> tuple[int, int, int, int]:
    if kind == "none":
        return major, minor, patch, build
    if kind == "major":
        return major + 1, 0, 0, build + 1
    if kind == "minor":
        return major, minor + 1, 0, build + 1
    return major, minor, patch + 1, build + 1


def main() -> int:
    parser = argparse.ArgumentParser(description="Versionado automático para MedNexo Flutter")
    parser.add_argument("--pubspec", default="apps/mobile/pubspec.yaml")
    parser.add_argument("--bump", default="auto", choices=["auto", "major", "minor", "patch", "none"])
    parser.add_argument("--labels", default="", help="Etiquetas de PR separadas por coma")
    parser.add_argument("--title", default="", help="Título de la PR")
    parser.add_argument("--commits-range", default="", help="Rango git log (ej. base..head)")
    parser.add_argument("--github-output", default="", help="Ruta a $GITHUB_OUTPUT")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    pubspec_path = Path(args.pubspec)
    content = pubspec_path.read_text(encoding="utf-8")
    m = VERSION_LINE_RE.search(content)
    if not m:
        print(f"No se encontró línea 'version: X.Y.Z+N' en {pubspec_path}", file=sys.stderr)
        return 1

    major, minor, patch, build = (int(m.group(i)) for i in (2, 3, 4, 5))
    kind = (
        detect_bump(args.labels.split(","), args.title, args.commits_range)
        if args.bump == "auto"
        else args.bump
    )
    n_major, n_minor, n_patch, n_build = compute_next(major, minor, patch, build, kind)

    version_name = f"{n_major}.{n_minor}.{n_patch}"
    full_version = f"{version_name}+{n_build}"
    tag = f"v{version_name}"

    if not args.dry_run and kind != "none":
        updated = VERSION_LINE_RE.sub(
            rf"\g<1>{full_version}\g<6>",
            content,
            count=1,
        )
        pubspec_path.write_text(updated, encoding="utf-8")

    print(f"Version: {major}.{minor}.{patch}+{build} -> {full_version} (bump={kind})")

    if args.github_output:
        with open(args.github_output, "a", encoding="utf-8") as fh:
            fh.write(f"bump_kind={kind}\n")
            fh.write(f"version_name={version_name}\n")
            fh.write(f"build_number={n_build}\n")
            fh.write(f"full_version={full_version}\n")
            fh.write(f"tag={tag}\n")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
