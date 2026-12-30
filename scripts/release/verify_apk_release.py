#!/usr/bin/env python3
"""Verificador de APK/AAB de producción para Google Play (#37).

Valida sin herramientas externas (Python stdlib puro):
  1. Tamaño del APK base <= 80 MB (configurable con `--max-size-mb`).
  2. Alineación de páginas de **16 KB** (`p_align >= 16384`) en los segmentos
     `PT_LOAD` de todas las librerías nativas ELF64 (`arm64-v8a` / `x86_64`),
     incluyendo `sherpa_onnx`, ONNX Runtime (DLC), `sqlite3mc` y ML Kit.
  3. Alineación de desplazamiento ZIP a 16 KB para `.so` almacenados sin compresión.
  4. Firma de release presente (APK Signature Scheme v2/v3 o JAR v1) y rechazo
     de certificados debug (`Android Debug`).

Uso:
    python scripts/release/verify_apk_release.py path/to/app-release.apk
    python scripts/release/verify_apk_release.py --selftest
"""

from __future__ import annotations

import argparse
import io
import struct
import sys
import tempfile
import zipfile
from pathlib import Path

PAGE_16KB = 16384
ELF_MAGIC = b"\x7fELF"
ELFCLASS64 = 2
PT_LOAD = 1
APK_SIG_BLOCK_MAGIC = b"APK Sig Block 42"


def inspect_elf64_load_alignments(data: bytes) -> list[int]:
    """Devuelve los `p_align` de todos los segmentos PT_LOAD de un binario ELF64."""
    if len(data) < 64 or data[:4] != ELF_MAGIC:
        return []
    if data[4] != ELFCLASS64:
        return []
    endian = "<" if data[5] == 1 else ">"
    e_phoff = struct.unpack_from(f"{endian}Q", data, 32)[0]
    e_phentsize = struct.unpack_from(f"{endian}H", data, 54)[0]
    e_phnum = struct.unpack_from(f"{endian}H", data, 56)[0]

    alignments: list[int] = []
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        if off + 56 > len(data):
            break
        p_type = struct.unpack_from(f"{endian}I", data, off)[0]
        if p_type == PT_LOAD:
            p_align = struct.unpack_from(f"{endian}Q", data, off + 48)[0]
            alignments.append(p_align)
    return alignments


def _has_release_signature(apk_bytes: bytes, zf: zipfile.ZipFile) -> tuple[bool, str]:
    # Buscar bloque APK Signature Scheme v2/v3 o firma JAR v1
    has_v2_v3 = APK_SIG_BLOCK_MAGIC in apk_bytes
    sig_entries = [
        n for n in zf.namelist()
        if n.startswith("META-INF/") and (n.endswith(".RSA") or n.endswith(".DSA") or n.endswith(".EC"))
    ]
    if not has_v2_v3 and not sig_entries:
        return False, "APK sin firma (ni APK Sig Block v2/v3 ni META-INF/*.RSA)"
    for entry in sig_entries:
        cert_bytes = zf.read(entry)
        if b"Android Debug" in cert_bytes:
            return False, f"Firma debug detectada en {entry} (prohibida en release)"
    return True, "Firma de release detectada"


def verify_apk(apk_path: Path, *, max_size_mb: float = 80.0) -> list[str]:
    errors: list[str] = []
    if not apk_path.exists():
        return [f"No existe el archivo {apk_path}"]

    size_bytes = apk_path.stat().st_size
    size_mb = size_bytes / (1024 * 1024)
    if size_mb > max_size_mb:
        errors.append(
            f"APK supera el límite de tamaño: {size_mb:.2f} MB > {max_size_mb:.2f} MB"
        )

    raw_apk = apk_path.read_bytes()
    with zipfile.ZipFile(io.BytesIO(raw_apk), "r") as zf:
        sig_ok, sig_msg = _has_release_signature(raw_apk, zf)
        if not sig_ok:
            errors.append(sig_msg)

        for info in zf.infolist():
            name = info.filename
            if not name.endswith(".so"):
                continue
            if not (name.startswith("lib/arm64-v8a/") or name.startswith("lib/x86_64/")):
                continue

            so_bytes = zf.read(info)
            aligns = inspect_elf64_load_alignments(so_bytes)
            if not aligns:
                errors.append(f"{name}: ELF64 sin segmentos PT_LOAD legibles")
                continue
            min_align = min(aligns)
            if min_align < PAGE_16KB:
                errors.append(
                    f"{name}: alineación PT_LOAD {min_align} B < 16384 B (incompatible con páginas de 16 KB)"
                )

            if info.compress_type == zipfile.ZIP_STORED:
                # Offset exacto del payload dentro del ZIP = header_offset + 30 + fname + extra
                lh_off = info.header_offset
                fname_len, extra_len = struct.unpack_from("<HH", raw_apk, lh_off + 26)
                data_offset = lh_off + 30 + fname_len + extra_len
                if data_offset % PAGE_16KB != 0:
                    errors.append(
                        f"{name}: offset ZIP sin compresión ({data_offset}) no alineado a 16 KB"
                    )

    return errors


def _make_synthetic_elf64(p_align: int) -> bytes:
    # Cabecera ELF64 mínima (64 bytes) + 1 Program Header PT_LOAD (56 bytes)
    ehdr = bytearray(64)
    ehdr[0:4] = ELF_MAGIC
    ehdr[4] = ELFCLASS64
    ehdr[5] = 1  # little-endian
    struct.pack_into("<Q", ehdr, 32, 64)  # e_phoff = 64
    struct.pack_into("<H", ehdr, 54, 56)  # e_phentsize = 56
    struct.pack_into("<H", ehdr, 56, 1)   # e_phnum = 1

    phdr = bytearray(56)
    struct.pack_into("<I", phdr, 0, PT_LOAD)
    struct.pack_into("<Q", phdr, 48, p_align)
    return bytes(ehdr + phdr)


def _write_synthetic_apk(path: Path, *, p_align: int, debug_cert: bool = False, signed: bool = True) -> None:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("lib/arm64-v8a/libonnxruntime.so", _make_synthetic_elf64(p_align))
        zf.writestr("lib/arm64-v8a/libsherpa-onnx-c-api.so", _make_synthetic_elf64(p_align))
        if signed:
            cert = b"CN=Android Debug" if debug_cert else b"CN=MedNexo Release Signer"
            zf.writestr("META-INF/CERT.RSA", cert)
    path.write_bytes(buf.getvalue())


def run_selftest() -> int:
    with tempfile.TemporaryDirectory() as td:
        d = Path(td)

        # 1. APK válido 16 KB + firma release -> 0 errores
        good = d / "good-release.apk"
        _write_synthetic_apk(good, p_align=PAGE_16KB, debug_cert=False, signed=True)
        errs = verify_apk(good)
        assert not errs, f"APK válido falló: {errs}"

        # 2. APK con librería alineada a 4 KB -> rechazado
        bad_align = d / "bad-4kb.apk"
        _write_synthetic_apk(bad_align, p_align=4096)
        errs = verify_apk(bad_align)
        assert any("16384" in e for e in errs), f"Debió fallar por 4 KB: {errs}"

        # 3. APK firmado con clave debug -> rechazado
        bad_debug = d / "bad-debug.apk"
        _write_synthetic_apk(bad_debug, p_align=PAGE_16KB, debug_cert=True)
        errs = verify_apk(bad_debug)
        assert any("debug" in e.lower() for e in errs), f"Debió rechazar firma debug: {errs}"

        # 4. APK sin firma -> rechazado
        unsigned = d / "unsigned.apk"
        _write_synthetic_apk(unsigned, p_align=PAGE_16KB, signed=False)
        errs = verify_apk(unsigned)
        assert any("sin firma" in e.lower() for e in errs), f"Debió rechazar APK sin firma: {errs}"

        # 5. Límite de tamaño
        errs = verify_apk(good, max_size_mb=0.0001)
        assert any("límite de tamaño" in e for e in errs), f"Debió rechazar tamaño: {errs}"

    print("✓ selftest verify_apk_release.py OK (16 KB ELF64, firma release, rechazo debug y límite 80 MB).")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Verifica APK release de MedNexo (#37).")
    parser.add_argument("apk", nargs="?", type=Path, help="Ruta al APK/AAB release")
    parser.add_argument("--max-size-mb", type=float, default=80.0)
    parser.add_argument("--selftest", action="store_true")
    args = parser.parse_args()

    if args.selftest:
        return run_selftest()
    if args.apk is None:
        parser.error("Proporciona la ruta al APK o usa --selftest")

    errors = verify_apk(args.apk, max_size_mb=args.max_size_mb)
    if errors:
        for e in errors:
            print(f"✗ {e}", file=sys.stderr)
        return 1
    print(f"✓ {args.apk.name} verificado OK (<= {args.max_size_mb:.0f} MB, 16 KB OK, firma release OK).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
