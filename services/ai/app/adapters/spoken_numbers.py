"""Normalizador y detector de cédulas y teléfonos dictados en español.

Soporta dictado dígito a dígito ("2 5 3 4 0 1 2 8", "dos cinco tres..."),
en pares ("25, 34, 01, 28"), en tríos ("25 340 128"), en cifra completa hablada
("veinticinco millones trescientos cuarenta mil ciento veintiocho") y formas
mixtas producidas por ASR (Whisper), evitando falsos positivos sobre tablas
y mediciones de laboratorio OCR.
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

# Tokens de interés: cifras (con posibles puntos/guiones internos) o palabras.
_TOKEN_RE = re.compile(
    r"\+?\d+(?:[.\-]\d+)*|[A-Za-zÁÉÍÓÚÑÜáéíóúñü]+"
)

# Separadores permitidos entre bloques de una misma cifra dictada:
# NO permite saltos de línea, ni '/', ni doble espacio (separador de columnas OCR),
# ni guión rodeado de espacios ("4.0 - 5.7", rango de laboratorio).
_SEP_RE = re.compile(r"^(?: |, ?|\. ?|\-|\–|\—)$")
_BREAK_SEP_RE = re.compile(r"[,;\-–—\n]")

# Un número con 1 ó 2 dígitos tras un único punto (ej. 12.5, 38.2, 4.0) es un decimal
# clínico, nunca parte de una cédula o teléfono (que usan grupos de 3 tras el punto).
_DECIMAL_MEASURE_RE = re.compile(r"^\d{1,3}\.\d{1,2}$")

# Fechas que no deben confundirse con cédulas o teléfonos.
_DATE_RE = re.compile(r"^\d{1,2}[/\-]\d{1,2}[/\-]\d{2,4}$|^\d{4}-\d{2}-\d{2}$")

# Unidades clínicas tras un número que descartan que sea una cédula suelta.
_CLINICAL_UNIT_RE = re.compile(
    r"^\s*(?:mg|g|kg|mcg|ug|µg|ml|dl|l|cc|mmhg|mm\s*hg|ui|u/l|iu|meq|mmol|"
    r"lpm|rpm|bpm|cm|mm|m|%|/mm3|/mm\^3|/ul|/µl|x10|cel|c[eé]lulas|"
    r"grados|°c|a[ñn]os?|d[ií]as?|horas?|minutos?|meses?|semanas?|"
    r"tabletas?|comprimidos?|c[aá]psulas?|gotas?|dosis)\b",
    re.IGNORECASE,
)

# Palabras de laboratorio alrededor de un número que indican resultado de examen (ej. hematíes 4.500.000).
_LAB_CTX_RE = re.compile(
    r"(?i)\b(?:hemat[ií]es|eritrocitos|gl[oó]bulos|plaquetas|leucocitos|"
    r"hemoglobina|hematocrito|glicemia|glucemia|creatinina|colesterol|"
    r"triglic[eé]ridos|urea|sodio|potasio|cloro|bilirrubina|referencia|"
    r"resultado|examen|rango|unidad|vcm|hcm|chcm|rdw|vsg|hba1c|tsh|pcr)\b"
)

# Contextos antes del número (ventana previa de 75 caracteres).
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


def _last_match_end(pattern: re.Pattern[str], text: str) -> int:
    last = -1
    for m in pattern.finditer(text):
        last = m.end()
    return last


def _tokenize_numeric_runs(text: str) -> list[list[_Tok]]:
    """Extrae secuencias contiguas de tokens numéricos (palabras y/o cifras)."""
    all_toks: list[_Tok] = []
    for m in _TOKEN_RE.finditer(text):
        raw = m.group(0)
        if raw[0].isdigit() or (raw[0] == "+" and len(raw) > 1 and raw[1].isdigit()):
            # Descarta mediciones decimales como 12.5 o 4.0 (nunca son parte de cédula/teléfono).
            if _DECIMAL_MEASURE_RE.match(raw):
                continue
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

    cleaned: list[list[_Tok]] = []
    for run in runs:
        while run and run[0].kind == "y":
            run = run[1:]
        while run and run[-1].kind == "y":
            run = run[:-1]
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
    """Convierte una racha de tokens numéricos a una cadena de dígitos limpia."""
    has_plus = run[0].raw.startswith("+")

    out_parts: list[str] = []
    total_acc = 0
    group_acc = 0
    has_acc = False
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
            if _BREAK_SEP_RE.search(gap) and tok.norm not in MULTIPLIERS:
                flush_acc()

        if tok.kind == "y":
            saw_y = True
            continue

        if tok.kind == "digits":
            raw_digits = re.sub(r"\D", "", tok.raw)
            if not raw_digits:
                continue
            next_is_mult = idx + 1 < len(run) and run[idx + 1].norm in MULTIPLIERS
            if next_is_mult or (
                has_acc
                and total_acc > 0
                and group_acc == 0
                and len(raw_digits) <= 3
                and not raw_digits.startswith("0")
            ):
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
            flush_acc()
            out_parts.append("0")
            continue

        if word in MULTIPLIERS:
            mult = MULTIPLIERS[word]
            if not has_acc:
                group_acc = 1
                has_acc = True
            total_acc += (group_acc or 1) * mult
            group_acc = 0
            last_scale = 4
            saw_y = False
            continue

        if word in HUNDREDS:
            val = HUNDREDS[word]
            if has_acc and (last_scale in (1, 2, 3)):
                flush_acc()
            group_acc += val
            has_acc = True
            last_scale = 3
            saw_y = False
            continue

        if word in TENS:
            val = TENS[word]
            if has_acc and last_scale in (1, 2):
                flush_acc()
            group_acc += val
            has_acc = True
            last_scale = 2
            saw_y = False
            continue

        if word in TEENS_TWENTIES:
            val = TEENS_TWENTIES[word]
            if has_acc and last_scale in (1, 2):
                flush_acc()
            group_acc += val
            has_acc = True
            last_scale = 1
            saw_y = False
            continue

        if word in UNITS:
            val = UNITS[word]
            can_add = has_acc and ((last_scale == 2 and saw_y) or last_scale in (3, 4))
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
    run: list[_Tok],
    digits: str,
    has_plus: bool,
) -> tuple[str | None, int]:
    """Segunda pasada: valida si la cifra normalizada corresponde a TELEFONO o CEDULA."""
    start = run[0].start
    end = run[-1].end
    raw = text[start:end].strip()
    if _DATE_RE.match(raw):
        return None, start

    if start > 0 and text[start - 1] == "_" and end < len(text) and text[end] == "]":
        return None, start

    n = len(digits)
    if n < 6 or n > 14:
        return None, start

    prev_start = max(0, start - 75)
    prev_window = text[prev_start:start]
    after_window = text[end : min(len(text), end + 30)]
    around_window = text[max(0, start - 50) : min(len(text), end + 35)]

    phone_pos = _last_match_end(_PHONE_CTX_RE, prev_window)
    cedula_pos = _last_match_end(_CEDULA_CTX_RE, prev_window)
    has_phone_ctx = phone_pos >= 0
    has_cedula_ctx = cedula_pos >= 0
    phone_closer = has_phone_ctx and (not has_cedula_ctx or phone_pos > cedula_pos)
    cedula_closer = has_cedula_ctx and (not has_phone_ctx or cedula_pos > phone_pos)

    has_clinical_unit = bool(_CLINICAL_UNIT_RE.match(after_window))
    has_lab_ctx = bool(_LAB_CTX_RE.search(around_window))
    has_spoken_words = any(t.kind == "word" for t in run)
    is_multi_digit_blocks = len(run) > 1 and not has_spoken_words

    # Detectar prefijo de cédula justo antes del número (ej. "V- ", "V ", "ve ").
    prefix_match = _ID_PREFIX_RE.search(prev_window)
    spoken_v_match = _SPOKEN_V_PREFIX_RE.search(prev_window) if cedula_closer else None
    adjusted_start = start
    has_letter_prefix = False
    if prefix_match and not phone_closer:
        letter = prefix_match.group(1).upper()
        if letter in ("V", "J", "P") or cedula_closer or "-" in prefix_match.group(0):
            has_letter_prefix = True
            adjusted_start = prev_start + prefix_match.start(1)
    elif spoken_v_match:
        has_letter_prefix = True
        adjusted_start = prev_start + spoken_v_match.start(1)

    # 1. Evaluación de TELEFONO (prioritaria si coincide formato venezolano o
    #    contexto telefónico más cercano).
    if (
        (n == 11 and _VE_PHONE_11_RE.match(digits))
        or (n == 10 and _VE_PHONE_10_RE.match(digits) and not cedula_closer)
        or (n == 12 and _VE_PHONE_12_RE.match(digits))
        or (has_plus and 10 <= n <= 13)
        or (phone_closer and 7 <= n <= 13 and not has_clinical_unit)
    ):
        return "TELEFONO", start

    # 2. Evaluación de CEDULA.
    if (has_clinical_unit or has_lab_ctx) and not cedula_closer and not has_letter_prefix:
        return None, start

    if (cedula_closer or has_letter_prefix) and 6 <= n <= 9:
        return "CEDULA", adjusted_start

    # Sin contexto explícito de cédula:
    # - Si son múltiples bloques numéricos sin palabras habladas (ej. columnas OCR "7.800 4.000"),
    #   NO los asumimos como cédula para evitar falsos positivos en exámenes médicos.
    if is_multi_digit_blocks:
        return None, start

    if 7 <= n <= 8 and not digits.startswith("0") and not has_clinical_unit and not has_lab_ctx:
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
        end = run[-1].end
        kind, adj_start = _classify(text, run, digits, has_plus)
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
