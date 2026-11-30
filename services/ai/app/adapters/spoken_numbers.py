"""Normalizador y detector de cédulas y teléfonos dictados en español.

Soporta dictado dígito a dígito ("2 5 3 4 0 1 2 8", "dos cinco tres..."),
en pares ("25, 34, 01, 28"), en tríos ("25 340 128"), en cifra completa hablada
("veinticinco millones trescientos cuarenta mil ciento veintiocho") y formas
mixtas producidas por ASR (Whisper).
"""

from __future__ import annotations

import re
import unicodedata
from dataclasses import dataclass

UNITS: dict[str, int] = {
    "cero": 0,
    "uno": 1,
    "un": 1,
    "una": 1,
    "dos": 2,
    "tres": 3,
    "cuatro": 4,
    "cinco": 5,
    "seis": 6,
    "siete": 7,
    "ocho": 8,
    "nueve": 9,
}

TEENS_TWENTIES: dict[str, int] = {
    "diez": 10,
    "once": 11,
    "doce": 12,
    "trece": 13,
    "catorce": 14,
    "quince": 15,
    "dieciseis": 16,
    "diecisiete": 17,
    "dieciocho": 18,
    "diecinueve": 19,
    "veinte": 20,
    "veintiuno": 21,
    "veintiun": 21,
    "veintiuna": 21,
    "veintidos": 22,
    "veintitres": 23,
    "veinticuatro": 24,
    "veinticinco": 25,
    "veintiseis": 26,
    "veintisiete": 27,
    "veintiocho": 28,
    "veintinueve": 29,
}

TENS: dict[str, int] = {
    "treinta": 30,
    "cuarenta": 40,
    "cincuenta": 50,
    "sesenta": 60,
    "setenta": 70,
    "ochenta": 80,
    "noventa": 90,
}

HUNDREDS: dict[str, int] = {
    "cien": 100,
    "ciento": 100,
    "doscientos": 200,
    "doscientas": 200,
    "trescientos": 300,
    "trescientas": 300,
    "cuatrocientos": 400,
    "cuatrocientas": 400,
    "quinientos": 500,
    "quinientas": 500,
    "seiscientos": 600,
    "seiscientas": 600,
    "setecientos": 700,
    "setecientas": 700,
    "ochocientos": 800,
    "ochocientas": 800,
    "novecientos": 900,
    "novecientas": 900,
}

MULTIPLIERS: dict[str, int] = {
    "mil": 1_000,
    "millon": 1_000_000,
    "millones": 1_000_000,
}

ALL_NUM_WORDS = set(UNITS) | set(TEENS_TWENTIES) | set(TENS) | set(HUNDREDS) | set(MULTIPLIERS)

# Tokens de interés: cifras (con posibles puntos/comas/guiones internos) o palabras.
_TOKEN_RE = re.compile(
    r"\+?\d+(?:[.\-]\d+)*|[A-Za-zÁÉÍÓÚÑÜáéíóúñü]+"
)

# Separadores permitidos entre bloques de una misma cifra dictada.
_SEP_RE = re.compile(r"^[\s,.\-–—/]*$")
# Separador que fuerza corte entre bloques independientes (coma, salto o guión).
_BREAK_SEP_RE = re.compile(r"[,;\-–—\n]")

# Fechas que no deben confundirse con cédulas o teléfonos.
_DATE_RE = re.compile(r"^\d{1,2}[/\-]\d{1,2}[/\-]\d{2,4}$|^\d{4}-\d{2}-\d{2}$")

# Unidades clínicas tras un número que descartan que sea una cédula suelta.
_CLINICAL_UNIT_RE = re.compile(
    r"^\s*(?:mg|g|kg|mcg|ug|µg|ml|dl|l|cc|mmhg|mm\s*hg|ui|u/l|iu|meq|mmol|"
    r"lpm|rpm|bpm|cm|mm|m|%|grados|°c|a[ñn]os?|d[ií]as?|horas?|minutos?|meses?|semanas?|"
    r"tabletas?|comprimidos?|c[aá]psulas?|gotas?|dosis)\b",
    re.IGNORECASE,
)

# Contextos antes del número (ventana previa).
_PHONE_CTX_RE = re.compile(
    r"(?i)\b(?:tel[eé]fono|tel\.?|celular|m[oó]vil|whatsapp|contacto|llamar|"
    r"n[uú]mero\s+de\s+(?:tel[eé]fono|contacto|celular)|mi\s+n[uú]mero)\b"
)
_CEDULA_CTX_RE = re.compile(
    r"(?i)\b(?:c[eé]dula(?:\s+de\s+identidad)?|c\.?i\.?|documento\s+de\s+identidad|"
    r"identidad|n[uú]mero\s+de\s+c[eé]dula)\b"
)
_ID_PREFIX_RE = re.compile(r"(?i)(?:^|[\s,:(])([VEJP])(?:\s*[-–—.]\s*|\s+)$")
_SPOKEN_V_PREFIX_RE = re.compile(r"(?i)(?:^|[\s,:(])(ve|v\s+corta)(?:\s+guion)?\s+$")

# Patrones sobre la cifra normalizada (solo dígitos).
_VE_PHONE_11_RE = re.compile(r"^0(?:412|414|416|424|426|2[1-9]\d)\d{7}$")
_VE_PHONE_10_RE = re.compile(r"^(?:412|414|416|424|426|2[1-9]\d)\d{7}$")
_VE_PHONE_12_RE = re.compile(r"^58(?:412|414|416|424|426|2[1-9]\d)\d{7}$")


@dataclass(frozen=True)
class _Tok:
    raw: str
    norm: str
    start: int
    end: int
    kind: str  # "digits" | "word" | "y"


@dataclass(frozen=True)
class SpokenMatch:
    start: int
    end: int
    type: str  # "CEDULA" | "TELEFONO"
    value: str
    normalized: str


def _strip_accents(s: str) -> str:
    return "".join(
        ch for ch in unicodedata.normalize("NFD", s.lower())
        if unicodedata.category(ch) != "Mn"
    )


def _tokenize_numeric_runs(text: str) -> list[list[_Tok]]:
    """Extrae secuencias contiguas de tokens numéricos (palabras y/o cifras)."""
    all_toks: list[_Tok] = []
    for m in _TOKEN_RE.finditer(text):
        raw = m.group(0)
        if raw[0].isdigit() or (raw[0] == "+" and len(raw) > 1 and raw[1].isdigit()):
            all_toks.append(_Tok(raw, raw, m.start(), m.end(), "digits"))
        else:
            norm = _strip_accents(raw)
            if norm in ALL_NUM_WORDS:
                all_toks.append(_Tok(raw, norm, m.start(), m.end(), "word"))
            elif norm == "y":
                all_toks.append(_Tok(raw, norm, m.start(), m.end(), "y"))

    runs: list[list[_Tok]] = []
    cur: list[_Tok] = []
    for tok in all_toks:
        if not cur:
            if tok.kind == "y":
                continue
            cur = [tok]
            continue

        gap = text[cur[-1].end : tok.start]
        if _SEP_RE.match(gap):
            cur.append(tok)
        else:
            runs.append(cur)
            cur = [] if tok.kind == "y" else [tok]
    if cur:
        runs.append(cur)

    # Limpia conectores 'y' sueltos o artículos 'un'/'una' aislados al inicio/fin.
    cleaned: list[list[_Tok]] = []
    for run in runs:
        while run and run[0].kind == "y":
            run = run[1:]
        while run and run[-1].kind == "y":
            run = run[:-1]
        # No empezar una racha con el artículo "un"/"una" salvo que siga "mil"/"millón".
        while len(run) >= 1 and run[0].kind == "word" and run[0].norm in ("un", "una"):
            if len(run) >= 2 and run[1].norm in MULTIPLIERS:
                break
            run = run[1:]
            while run and run[0].kind == "y":
                run = run[1:]
        if run:
            cleaned.append(run)
    return cleaned


def _compose_run(text: str, run: list[_Tok]) -> tuple[str, bool]:
    """Convierte una racha de tokens numéricos a una cadena de dígitos limpia.

    Maneja composición aditiva/multiplicativa en español ("veinticinco millones
    trescientos cuarenta mil ciento veintiocho" -> "25340128") y concatenación de
    grupos dictados ("0414, 23, 45, 678" o "dos cinco tres cuatro" -> "2534").
    """
    has_plus = run[0].raw.startswith("+")

    out_parts: list[str] = []
    # Acumulador para un número compuesto en español (ej. 25 millones 340 mil 128).
    total_acc = 0
    group_acc = 0
    has_acc = False
    # Escala del último elemento dentro de group_acc para saber si suma o inicia nuevo bloque:
    # 3 = centena (100..900), 2 = decena (30..90), 1 = unidad/teen (0..29), 4 = multiplicador.
    last_scale = 0
    saw_y = False

    def flush_acc() -> None:
        nonlocal total_acc, group_acc, has_acc, last_scale, saw_y
        if has_acc:
            out_parts.append(str(total_acc + group_acc))
            total_acc = 0
            group_acc = 0
            has_acc = False
            last_scale = 0
            saw_y = False

    for idx, tok in enumerate(run):
        if idx > 0:
            gap = text[run[idx - 1].end : tok.start]
            # Coma/guión fuerte entre bloques separa dígitos dictados en pares/tríos,
            # excepto justo antes de un multiplicador ("25, millones" es raro).
            if _BREAK_SEP_RE.search(gap) and tok.norm not in MULTIPLIERS:
                flush_acc()

        if tok.kind == "y":
            saw_y = True
            continue

        if tok.kind == "digits":
            raw_digits = re.sub(r"\D", "", tok.raw)
            if not raw_digits:
                continue
            # Si viene seguido de "mil" o "millones" (ej. "25 millones 340 mil 128")
            next_is_mult = idx + 1 < len(run) and run[idx + 1].norm in MULTIPLIERS
            if next_is_mult or (has_acc and total_acc > 0 and group_acc == 0 and len(raw_digits) <= 3 and not raw_digits.startswith("0")):
                val = int(raw_digits)
                group_acc += val
                has_acc = True
                last_scale = 1
                saw_y = False
            else:
                flush_acc()
                out_parts.append(raw_digits)
            continue

        word = tok.norm
        if word == "cero":
            # "cero" siempre representa el dígito literal "0" (ej. "cero cuatro catorce", "cero uno").
            flush_acc()
            out_parts.append("0")
            continue

        if word in MULTIPLIERS:
            mult = MULTIPLIERS[word]
            if not has_acc:
                # "mil" solo = 1000
                group_acc = 1
                has_acc = True
            if mult == 1_000_000:
                total_acc += (group_acc or 1) * mult
                group_acc = 0
            else:  # mil
                total_acc += (group_acc or 1) * mult
                group_acc = 0
            last_scale = 4
            saw_y = False
            continue

        if word in HUNDREDS:
            val = HUNDREDS[word]
            if has_acc and (last_scale in (1, 2, 3)):
                # Dos centenas seguidas o centena tras unidad -> nuevo bloque dictado.
                flush_acc()
            group_acc += val
            has_acc = True
            last_scale = 3
            saw_y = False
            continue

        if word in TENS:
            val = TENS[word]
            if has_acc and last_scale in (1, 2):
                # Ej. "treinta cuarenta" -> pares dictados: "30" + "40"
                flush_acc()
            group_acc += val
            has_acc = True
            last_scale = 2
            saw_y = False
            continue

        if word in TEENS_TWENTIES:
            val = TEENS_TWENTIES[word]
            if has_acc and last_scale in (1, 2):
                # Ej. "catorce veinticinco" -> "14" + "25"
                flush_acc()
            group_acc += val
            has_acc = True
            last_scale = 1
            saw_y = False
            continue

        if word in UNITS:
            val = UNITS[word]
            # En español una unidad solo se suma a:
            # - una decena >= 30 con "y" ("treinta y cuatro"), o
            # - una centena ("ciento cinco"), o
            # - tras "mil"/"millones" ("mil cinco").
            can_add = (
                has_acc
                and (
                    (last_scale == 2 and saw_y)
                    or last_scale in (3, 4)
                )
            )
            if not can_add:
                flush_acc()
            group_acc += val
            has_acc = True
            last_scale = 1
            saw_y = False

    flush_acc()
    return "".join(out_parts), has_plus


def _classify(
    text: str,
    start: int,
    end: int,
    digits: str,
    has_plus: bool,
) -> tuple[str | None, int]:
    """Segunda pasada: valida si la cifra normalizada corresponde a TELEFONO o CEDULA."""
    raw = text[start:end].strip()
    if _DATE_RE.match(raw):
        return None, start

    # No tocar números que estén dentro de un token ya redactado como [CEDULA_1].
    if start > 0 and text[start - 1] == "_" and end < len(text) and text[end] == "]":
        return None, start

    n = len(digits)
    if n < 6 or n > 14:
        return None, start

    prev_window = text[max(0, start - 50) : start]
    after_window = text[end : min(len(text), end + 25)]

    has_phone_ctx = bool(_PHONE_CTX_RE.search(prev_window))
    has_cedula_ctx = bool(_CEDULA_CTX_RE.search(prev_window))
    has_clinical_unit = bool(_CLINICAL_UNIT_RE.match(after_window))

    # Detectar prefijo de cédula justo antes del número (ej. "V- ", "V ", "ve ").
    prefix_match = _ID_PREFIX_RE.search(prev_window)
    spoken_v_match = _SPOKEN_V_PREFIX_RE.search(prev_window) if has_cedula_ctx else None
    adjusted_start = start
    has_letter_prefix = False
    if prefix_match:
        # Asegurarse de que la letra no sea parte de un verbo/palabra (ej. "e" conjunción salvo con contexto).
        letter = prefix_match.group(1).upper()
        if letter in ("V", "J", "P") or has_cedula_ctx or "-" in prefix_match.group(0):
            has_letter_prefix = True
            adjusted_start = max(0, start - 50) + prefix_match.start(1)
    elif spoken_v_match:
        has_letter_prefix = True
        adjusted_start = max(0, start - 50) + spoken_v_match.start(1)

    # 1. Evaluación de TELEFONO (prioritaria cuando coincide formato o contexto telefónico).
    if (
        (n == 11 and _VE_PHONE_11_RE.match(digits))
        or (n == 10 and _VE_PHONE_10_RE.match(digits) and not has_cedula_ctx)
        or (n == 12 and _VE_PHONE_12_RE.match(digits))
        or (has_plus and 10 <= n <= 13)
        or (has_phone_ctx and 7 <= n <= 13 and not has_clinical_unit)
    ):
        return "TELEFONO", start

    # 2. Evaluación de CEDULA.
    if has_clinical_unit and not has_cedula_ctx and not has_letter_prefix:
        return None, start

    if (has_cedula_ctx or has_letter_prefix) and 6 <= n <= 9:
        return "CEDULA", adjusted_start

    # Cédula venezolana sin contexto explícito (7 u 8 dígitos en rango real 1M–45M, sin 0 inicial).
    if 7 <= n <= 8 and not digits.startswith("0") and not has_clinical_unit:
        val = int(digits)
        if 1_000_000 <= val <= 45_000_000:
            return "CEDULA", start

    return None, start


def find_spoken_id_spans(text: str) -> list[SpokenMatch]:
    """Encuentra cédulas y teléfonos dictados en texto libre."""
    matches: list[SpokenMatch] = []
    for run in _tokenize_numeric_runs(text):
        digits, has_plus = _compose_run(text, run)
        if not digits:
            continue
        start = run[0].start
        end = run[-1].end
        kind, adj_start = _classify(text, start, end, digits, has_plus)
        if kind is not None:
            matches.append(
                SpokenMatch(
                    start=adj_start,
                    end=end,
                    type=kind,
                    value=text[adj_start:end].strip(),
                    normalized=digits,
                )
            )
    return matches

