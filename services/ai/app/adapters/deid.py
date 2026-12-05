"""De-identificación para español clínico.

Estrategia en capas:
  1. Patrones deterministas (cédula, teléfono, email, historia, dirección, RIF).
  2. Reglas estructurales (membrete de laboratorio, "Paciente:", "Dr.").
  3. NER de spaCy (PERSON / ORG / LOC).
  4. Escaneo final del texto redactado: si queda algo, se reintenta y si persiste
     se falla (fail-closed).

No se usa Presidio en v1: sus reconocedores predefinidos son para inglés y en
español habría que reescribirlos igual. Se mantiene la misma interfaz para
poder enchufarlo después.
"""

from __future__ import annotations

import re
import threading
import time
from collections import Counter
from dataclasses import dataclass

from ..core.config import settings
from . import spoken_numbers

LABELS = {
    "PERSON": "PACIENTE",
    "ORG": "ORGANIZACION",
    "LOC": "LUGAR",
    "CEDULA": "CEDULA",
    "TELEFONO": "TELEFONO",
    "EMAIL": "EMAIL",
    "DIRECCION": "DIRECCION",
    "ID": "ID",
    "RIF": "ID",
    "FECHA": "FECHA",
}

PRIORITY = {
    "RIF": 110,
    "CEDULA": 100,
    "EMAIL": 100,
    "TELEFONO": 95,
    "ID": 95,
    "DIRECCION": 90,
    "PERSON": 80,
    "ORG": 70,
    "LOC": 60,
    "FECHA": 40,
}

SOURCE_RANK = {
    "rif": 3,
    "label": 3,
    "doctor": 3,
    "letterhead": 3,
    "regex": 2,
    "ner": 1,
}

PATTERNS: list[tuple[str, str, int]] = [
    ("EMAIL", r"\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}\b", 0),
    (
        "RIF",
        r"(?i)\bRIF\s*[:#\-]?\s*[VEJP]-?\d{8,9}-?\d?\b",
        0,
    ),
    # Cédulas venezolanas: 6 a 9 dígitos, con o sin separadores de miles.
    ("CEDULA", r"\b[VEJPvejp][-.\s]?\d{1,2}\.?\d{3}\.?\d{2,3}\b", 0),
    # Variante tolerante a confusiones típicas de OCR (O/0, l/1, S/5, B/8).
    ("CEDULA", r"\b[VEJPvejp][-.\s]?[0-9OoIl]{1,2}\.?[0-9OoIl]{3}\.?[0-9OoIlSsBb]{2,3}\b", 0),
    # "cédula (es) 12.345.678" sin la letra delante: se redacta solo el número.
    (
        "CEDULA",
        r"(?i)\b(?:c[eé]dula(?:\s+de\s+identidad)?|c\.?i\.?)\s*"
        r"(?:(?:es(?:\s+la)?|n[uú]mero|n[°º.]?|[:#\-])\s*)*"
        r"([VEJP]?[-.\s]?\d{1,2}[\s.]?\d{3}[\s.]?\d{2,3})\b",
        1,
    ),
    (
        "TELEFONO",
        r"(?<!\d)(?:\+?58[\s.\-]?|0)?(?:4\d{2}|2\d{2})[\s.\-]?\d{3}[\s.\-]?\d{2}[\s.\-]?\d{2}(?!\d)",
        0,
    ),
    (
        "ID",
        r"(?i)\b(?:historia(?:\s+cl[ií]nica)?|h\.?c\.?l\.?|h\.?c\.?|mrn|expediente|r\.?i\.?f\.?)"
        r"\s*(?:n[°º.]?|[:#\-])?\s*[A-Za-z]?-?\d{2,9}(?:-?\d{1,6})?\b",
        0,
    ),
    (
        "DIRECCION",
        r"(?i)\b(?:(?:urb\.|urbanizaci[oó]n|av\.|avenida|calle|carrera|res\.|residencia|"
        r"sector|edificio|apto\.|c\.c\.|quinta)\s+(?=(?-i:[A-ZÁÉÍÓÚÑÜ0-9]))[^\n,;]{1,60}|"
        r"piso\s+\d{1,2}\b[^\n,;]{0,20})",
        0,
    ),
]

DATE_PATTERNS = [
    r"\b\d{1,2}[/\-]\d{1,2}[/\-]\d{2,4}\b",
    r"\b\d{4}-\d{2}-\d{2}\b",
]

NAME_WORD = r"[A-ZÁÉÍÓÚÑÜ][a-záéíóúñü]+"
CONNECTOR = r"(?:de|del|la|las|los|y|e)"
NAME_RUN = rf"{NAME_WORD}(?:[ \t]+(?:{CONNECTOR}[ \t]+)?{NAME_WORD}){{1,3}}"
# Un médico puede aparecer solo con el apellido ("Dr. Pérez").
DOCTOR_NAME = rf"{NAME_WORD}(?:[ \t]+(?:{CONNECTOR}[ \t]+)?{NAME_WORD}){{0,3}}"

# Variantes en mayúsculas ("MARÍA RODRÍGUEZ"), típicas de OCR y de notas
# dictadas. Solo se aceptan detrás de una etiqueta o de "Dr./Dra." para no
# confundirlas con encabezados clínicos.
CAPS_WORD = r"[A-ZÁÉÍÓÚÑÜ]{2,}"
CAPS_NAME_RUN = rf"{CAPS_WORD}(?:[ \t]+(?:{CONNECTOR}[ \t]+)?{CAPS_WORD}){{1,3}}"
CAPS_DOCTOR_NAME = rf"{CAPS_WORD}(?:[ \t]+(?:{CONNECTOR}[ \t]+)?{CAPS_WORD}){{0,3}}"
NAME_ANY = rf"(?:{NAME_RUN}|{CAPS_NAME_RUN})"
DOCTOR_ANY = rf"(?:{DOCTOR_NAME}|{CAPS_DOCTOR_NAME})"
# Continuación de un nombre partido por salto de línea. Solo palabras con
# letras (nunca "C.I.", "V-..." ni resultados con dígitos).
CONT_WORD = r"[A-ZÁÉÍÓÚÑÜ][A-ZÁÉÍÓÚÑÜa-záéíóúñü]+"
CONT_NAME = rf"{CONT_WORD}(?:[ \t]+(?:{CONNECTOR}[ \t]+)?{CONT_WORD}){{0,4}}"

# Nombre detrás de "Paciente:"/"Nombre:". Se ejecuta sobre el texto original
# para conservar el límite de línea y permitir un único salto de línea dentro
# del nombre (nombre partido por OCR o por el ancho de la nota). La segunda
# línea se limita a palabras para no capturar "C.I. V-..." ni resultados.
LABELED_NAME = re.compile(
    r"(?im)^[ \t]*(?:paciente|nombre(?:\s+(?:del\s+)?paciente)?|apellidos?\s+y\s+nombres?)"
    r"[ \t]*[:\-][ \t]*"
    rf"([^\n,;]{{3,80}}?(?:[ \t]*\n[ \t]*(?:{CONT_NAME}))?)"
    r"(?=[.;\n]|$)"
)

# "Paciente María Rodríguez Silva, de 43 años" o "yo soy Juan Marcos" (sin dos puntos ni salto de línea).
INLINE_NAME = re.compile(
    rf"(?i:\b(?:paciente|familiar(?:\s+de\s+contacto)?|acompa[ñn]ante|representante|"
    rf"madre|padre|tutor(?:a)?|c[oó]nyuge|hijo|hija|"
    rf"me\s+llamo|mi\s+nombre\s+es|yo\s+soy)\s*[:\-]?\s+)({NAME_ANY})"
)

DOCTOR = re.compile(
    rf"\b(?i:dr|dra|doctor|doctora)\.?[ \t]+({DOCTOR_ANY})"
)

# Membrete al inicio de línea y también menciones en línea ("solicitado en
# LABORATORIO CLÍNICO SANTA ROSA"). Se exige al menos una palabra propia
# después de la palabra clave para no comerse "solicito laboratorio".
ORG_WORD = rf"(?:{NAME_WORD}|[A-ZÁÉÍÓÚÑ]{{2,}})"
ORG_NAME = re.compile(
    rf"\b(?i:laboratorio|hospital|cl[ií]nica|policl[ií]nica|centro\s+m[eé]dico|"
    rf"instituto|consultorio|sanatorio)[ \t]+"
    rf"{ORG_WORD}(?:[ \t]+(?:{CONNECTOR}[ \t]+)?{ORG_WORD}){{0,6}}"
)

TOKEN_RE = re.compile(r"^\[?[A-ZÁÉÍÓÚÑ_]+_\d+\]?$")
TOKEN_IN_RE = re.compile(r"\[[A-ZÁÉÍÓÚÑ_]+_\d+\]")

# Secuencias de 2+ palabras en mayúsculas (posible nombre que el NER no marca
# por el casing). Se validan con una segunda pasada de NER sobre una copia en
# Title Case y se filtran con STOPWORDS para no comerse encabezados clínicos.
CAPS_SEQ = re.compile(
    rf"\b{CAPS_WORD}(?:[ \t]+(?:{CONNECTOR}[ \t]+)?{CAPS_WORD}){{1,3}}\b"
)

STOPWORDS = {
    "paciente", "dr", "dra", "doctor", "doctora", "lic", "licenciado",
    "sr", "sra", "señor", "señora", "niño", "niña",
    "teléfono", "telefono", "tel", "email", "correo", "dirección", "direccion",
    "nombre", "apellido", "apellidos", "edad", "sexo", "fecha",
    "sida", "vih", "covid", "sars", "itu", "epoc", "iam", "avc", "erc",
    "hta", "dm2", "dm1", "obesidad", "anemia", "sepsis", "trauma",
    "laboratorio", "hospital", "clínica", "clinica", "centro", "unidad",
    "servicio", "consulta", "emergencia", "urgencias", "piso", "cama",
    "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio",
    "agosto", "septiembre", "octubre", "noviembre", "diciembre",
    # Vocabulario clínico: nunca es un identificador. Sin esta lista el NER
    # marca analitos y diagnósticos como personas u organizaciones y la
    # redacción se come información clínica.
    "hemoglobina", "hematocrito", "leucocitos", "plaquetas", "glicemia",
    "glucemia", "creatinina", "urea", "sodio", "potasio", "cloro",
    "colesterol", "ldl", "hdl", "triglicéridos", "trigliceridos", "tgo", "ast",
    "tgp", "alt", "bilirrubina", "tsh", "hba1c", "pcr", "vfg", "tfge",
    "resultado", "resultados", "referencia", "valores", "muestra",
    "glucosa", "basal", "hemograma", "completo", "sérica", "serica", "venosa",
    "cefalea", "disnea", "fiebre", "tos", "mareo", "mareos", "palpitaciones",
    "dolor", "alergia", "alergias", "penicilina", "náuseas", "vómito",
    "losartán", "losartan", "metformina", "omeprazol", "acetaminofén",
    "acetaminofen", "ibuprofeno", "enalapril", "amlodipino", "insulina",
    "hipertensión", "hipertension", "diabetes", "asma", "hipotiroidismo",
    "descompensada", "descompensado", "ingreso", "evolución", "evolucion",
    "ambulatoria", "ambulatorio", "motivo", "antecedentes", "personales",
    "examen", "físico", "fisico", "impresión", "impresion", "diagnóstica",
    "diagnostica", "plan", "firma", "observaciones", "tratante", "responsable",
    "solicitante", "signos", "vitales", "próxima", "proxima", "cita",
    "datos", "contacto", "familiar", "tratamiento", "control",
    "presión", "presion", "arterial", "frecuencia", "cardíaca", "cardiaca",
    "temperatura", "saturación", "saturacion", "afebril", "estables",
    "procesada", "estudio", "solicitado", "se", "recibe",
    # Verbos y términos de la nota que el NER confunde con nombres.
    "solicito", "solicita", "indico", "indica", "refiere", "presenta",
    "evoluciona", "niega", "acude", "ingresa", "egresa", "administra",
    "controlar", "ajusta", "iniciar", "recomienda", "reporta",
    "calle", "carrera", "avenida", "urb", "res", "sector", "edificio",
    "quinta", "apto", "oficina", "local",
    "cédula", "cedula", "identidad", "historia", "expediente", "mrn", "hcl",
    "whatsapp", "telegram", "llamada",
    # Encabezados y términos de reportes de laboratorio (evita falsos ORG/LOC en OCR).
    "hematología", "hematologia", "química", "quimica", "sanguínea", "sanguinea",
    "perfil", "lipídico", "lipidico", "hepático", "hepatico", "renal", "tiroideo",
    "coagulación", "coagulacion", "orina", "heces", "uroanálisis", "uroanalisis",
    "coproanálisis", "coproanalisis", "serología", "serologia", "bacteriología",
    "bacteriologia", "inmunología", "inmunologia", "parámetro", "parametro",
    "parámetros", "parametros", "método", "metodo", "técnica", "tecnica", "analito",
    "rango", "rangos", "normal", "normales", "alto", "bajo", "negativo", "positivo",
    "reactivo", "ausente", "presente", "escaso", "moderado", "abundante", "amarillo",
    "ligeramente", "turbio", "transparente", "ácido", "acido", "neutro", "densidad",
    "proteínas", "proteinas", "cetonas", "nitritos", "urobilinógeno", "urobilinogeno",
    "eritrocitos", "hematíes", "hematies", "glóbulos", "globulos", "rojos", "blancos",
    "neutrófilos", "neutrofilos", "linfocitos", "monocitos", "eosinófilos", "eosinofilos",
    "basófilos", "basofilos", "vcm", "hcm", "chcm", "rdw", "vsg", "tp", "tpt", "inr",
    "vdrl", "elisa", "t3", "t4", "ft4", "psa", "úrico", "urico", "fosfatasa", "alcalina",
    "amilasa", "lipasa", "calcio", "magnesio", "fósforo", "fosforo", "hierro", "ferritina",
    "albúmina", "albumina", "globulinas", "directa", "indirecta", "total", "libre",
    "ayunas", "postprandial", "suero", "plasma", "sangre", "completa", "general",
    "especial", "rutina", "bioanálisis", "bioanalisis", "reporte", "informe", "hora",
    "página", "pagina", "orden", "código", "codigo", "masculino", "femenino",
    "unidades", "valor", "mínimo", "minimo", "máximo", "maximo", "hombre", "mujer",
    # Verbos y palabras comunes de habla espontánea que spaCy suele confundir con LOC/PER.
    "voy", "vas", "va", "vamos", "van", "iba", "fui", "fue",
    "soy", "eres", "es", "somos", "son", "era", "estoy", "está", "esta", "están", "estan",
    "tengo", "tienes", "tiene", "tenemos", "tienen", "tuvo", "tuve",
    "hago", "hace", "hacen", "hizo", "dijo", "dice", "dicen", "creo", "pienso",
    "quiero", "quiere", "puedo", "puede", "debo", "debe", "siento", "siente",
    "bueno", "buena", "buenos", "buenas", "hola", "gracias", "ok", "vale",
    "aquí", "aqui", "allí", "alli", "ahí", "ahi", "hoy", "ayer", "mañana", "manana",
    "ahora", "luego", "después", "despues", "antes", "siempre", "nunca",
    "todo", "todos", "nada", "algo", "bien", "mal", "muy", "más", "mas", "menos",
    "entonces", "porque", "pero", "también", "tambien", "donde", "cuando", "como",
    "esto", "este", "eso", "esa", "ese", "mi", "mis", "tu", "tus",
}

# Entidades de una sola palabra en mayúsculas y cortas (ALT, TGP, PCR, TSH,
# LDL, HDL) son abreviaturas de laboratorio, no nombres.
ABBREV_RE = re.compile(r"^[A-ZÁÉÍÓÚÑ]{2,5}$")


@dataclass(frozen=True)
class Span:
    start: int
    end: int
    type: str
    value: str
    source: str


class ResidualPII(Exception):
    """El escaneo final encontró PII después de redactar."""


_nlp = None
_nlp_lock = threading.Lock()


def _get_nlp():
    global _nlp
    if _nlp is None:
        with _nlp_lock:
            if _nlp is None:
                import spacy

                _nlp = spacy.load(
                    settings.spacy_model,
                    disable=["parser", "lemmatizer", "tagger", "attribute_ruler"],
                )
    return _nlp


def is_loaded() -> bool:
    return _nlp is not None


def _is_token(value: str) -> bool:
    return bool(TOKEN_RE.match(value.strip()))


HONORIFIC = re.compile(r"(?i)^(?:sra?\.?|se[ñn]ora|se[ñn]or|sr\.?|ni[ñn]o|ni[ñn]a)\s+")


def _strip_honorific(value: str, start: int) -> tuple[str, int]:
    m = HONORIFIC.match(value)
    if not m:
        return value, start
    trimmed = value[m.end() :]
    return trimmed, start + m.end()


GENERIC_WORDS = {
    "la", "el", "los", "las", "un", "una", "de", "del", "y", "e", "o", "u",
    "a", "al", "en", "por", "con", "para", "sin", "segun", "según", "su", "sus",
}


def _is_noise(value: str) -> bool:
    tokens = re.findall(r"[^\W\d_]+", value.lower())
    if not tokens:
        return True
    # Iniciales sueltas ("C.I.", "V.") no son nombres.
    if all(len(t) == 1 for t in tokens):
        return True
    return all(t in STOPWORDS or t in GENERIC_WORDS for t in tokens)


def _regex_spans(text: str, mode: str) -> list[Span]:
    spans: list[Span] = []
    for typ, pattern, group in PATTERNS:
        for m in re.finditer(pattern, text):
            value = m.group(group).strip()
            if len(value) >= 4:
                spans.append(Span(m.start(group), m.end(group), typ, value, "regex"))

    if mode == "egress":
        for pattern in DATE_PATTERNS:
            for m in re.finditer(pattern, text):
                spans.append(Span(m.start(), m.end(), "FECHA", m.group(0), "regex"))

    for m in INLINE_NAME.finditer(text):
        value = m.group(1).strip(" .,;:-")
        if len(value) >= 5 and not _is_token(value) and not _is_noise(value):
            spans.append(Span(m.start(1), m.start(1) + len(value), "PERSON", value, "label"))

    for m in DOCTOR.finditer(text):
        value = m.group(1).strip()
        if len(value) >= 3 and not _is_token(value):
            start = m.start(1)
            spans.append(Span(start, start + len(value), "PERSON", value, "doctor"))

    for m in ORG_NAME.finditer(text):
        value = m.group(0).strip()
        if len(value) >= 5 and not _is_token(value):
            spans.append(Span(m.start(), m.start() + len(value), "ORG", value, "letterhead"))

    return spans


def _trim_labeled_name(raw: str) -> str:
    """Recorta la captura hasta el primer verbo/término no propio de un nombre.

    El patrón de etiqueta captura hasta el punto o el fin de línea; sin este
    recorte, una línea como "Paciente: mArÍa RoDrÍgUeZ refiere cefalea" perdería
    también el texto clínico. Se conservan conectores ("de", "los").
    """
    last = 0
    words = 0
    for match in re.finditer(r"[^\W\d_]+", raw):
        word = match.group(0).lower()
        if word in GENERIC_WORDS:
            last = match.end()
            continue
        if word in STOPWORDS:
            break
        words += 1
        last = match.end()
        if words >= 6:
            break
    return raw[:last].strip(" .;,-")


def _labeled_spans(text: str) -> list[Span]:
    """Nombres detrás de una etiqueta, sobre el texto original.

    Se ejecuta sin normalizar para conservar el límite de línea: el patrón
    admite un único salto dentro del nombre, pero no une la línea con la
    siguiente sección de la nota.
    """
    spans: list[Span] = []
    for m in LABELED_NAME.finditer(text):
        raw = m.group(1)
        stripped = raw.strip()
        # No re-redactar tokens ya emitidos ([PACIENTE_1], [REDACTED_PERSON]).
        if stripped.startswith("[") and "]" in stripped:
            continue
        value = _trim_labeled_name(raw) or raw.strip(" .;,-")
        if len(value) >= 3 and not _is_token(value):
            start = m.start(1) + raw.index(value)
            spans.append(Span(start, start + len(value), "PERSON", value, "label"))
    return spans


def _ner_spans(text: str) -> list[Span]:
    doc = _get_nlp()(text[:100_000])
    spans: list[Span] = []
    for ent in doc.ents:
        typ = {"PER": "PERSON", "ORG": "ORG", "LOC": "LOC"}.get(ent.label_)
        if typ is None:
            continue
        value = ent.text.strip()
        key = value.lower().strip(" .,;:-")
        if (
            len(value) < 3
            or (typ in ("LOC", "ORG") and len(value) < 4)
            or (typ == "ORG" and value.islower())
            or "\n" in value
            or key in STOPWORDS
            or _is_token(value)
            or TOKEN_IN_RE.search(value)
            or any(ch.isdigit() for ch in value)
            or _is_noise(value)
            or ABBREV_RE.match(value)
        ):
            continue
        if not any(ch.isalpha() for ch in value):
            continue
        value, start = _strip_honorific(value, ent.start_char)
        if len(value) < 3:
            continue
        spans.append(Span(start, start + len(value), typ, value, "ner"))
    return spans


def _caps_person_spans(text: str) -> list[Span]:
    """Detecta nombres en mayúsculas que el NER no marca por el casing.

    Solo se aceptan entidades PER de una segunda pasada sobre una copia en
    Title Case, con 2+ palabras y sin términos clínicos (STOPWORDS).
    """
    if not CAPS_SEQ.search(text):
        return []
    titled = text.title()
    if len(titled) != len(text):
        return []

    spans: list[Span] = []
    doc = _get_nlp()(titled[:100_000])
    for ent in doc.ents:
        if ent.label_ != "PER":
            continue
        original = text[ent.start_char : ent.end_char]
        words = original.split()
        if len(words) < 2 or not all(word.isupper() for word in words):
            continue
        value = original.strip()
        if (
            len(value) < 5
            or _is_noise(value)
            or _is_token(value)
            or TOKEN_IN_RE.search(value)
            or any(ch.isdigit() for ch in value)
        ):
            continue
        spans.append(Span(ent.start_char, ent.end_char, "PERSON", value, "ner"))
    return spans


def _spoken_spans(text: str) -> list[Span]:
    return [
        Span(m.start, m.end, m.type, m.value, "regex")
        for m in spoken_numbers.find_spoken_id_spans(text)
    ]


def _normalize_for_scan(text: str) -> tuple[str, list[int]]:
    """Colapsa espacios (incluidos saltos de línea) y devuelve el mapa a offsets.

    El último elemento del mapa apunta a ``len(text)`` como centinela para
    poder traducir el final de un span sin salirse del texto original.
    """
    out: list[str] = []
    index: list[int] = []
    i = 0
    n = len(text)
    while i < n:
        if text[i].isspace():
            j = i + 1
            while j < n and text[j].isspace():
                j += 1
            out.append(" ")
            index.append(i)
            i = j
            continue
        out.append(text[i])
        index.append(i)
        i += 1
    index.append(n)
    return "".join(out), index


def _span_to_original(span: Span, original: str, index: list[int]) -> Span:
    if span.end <= span.start:
        return span
    start = index[span.start]
    end = index[span.end - 1] + 1
    return Span(start, end, span.type, original[start:end], span.source)


def scan(text: str, mode: str = "display") -> list[Span]:
    normalized, index = _normalize_for_scan(text)
    spans = (
        _regex_spans(normalized, mode)
        + _spoken_spans(normalized)
        + _ner_spans(normalized)
        + _caps_person_spans(normalized)
    )
    spans = [_span_to_original(s, text, index) for s in spans]
    spans += _labeled_spans(text)
    return _merge(spans)


def _merge(spans: list[Span]) -> list[Span]:
    def rank(s: Span) -> tuple[int, int]:
        return (PRIORITY.get(s.type, 0), SOURCE_RANK.get(s.source, 0))

    spans = sorted(spans, key=lambda s: (s.start, -(s.end - s.start), -rank(s)[1]))
    merged: list[Span] = []
    for span in spans:
        if not merged or span.start >= merged[-1].end:
            merged.append(span)
            continue
        if rank(span) > rank(merged[-1]):
            merged[-1] = span
    return merged


@dataclass
class _RedactionState:
    counters: Counter[str]
    reverse: dict[str, str]
    mapping: dict[str, str]


def _canonical_key(value: str) -> str:
    """Clave estable para compartir token entre variantes de casing/espaciado."""
    return " ".join(value.lower().split())


def _redact_once(
    text: str, mode: str, state: _RedactionState
) -> tuple[str, list[Span]]:
    spans = scan(text, mode)

    parts: list[str] = []
    pos = 0
    for span in spans:
        parts.append(text[pos : span.start])
        key = _canonical_key(span.value)
        token = state.reverse.get(key)
        if token is None:
            label = LABELS.get(span.type, span.type)
            state.counters[label] += 1
            token = f"[{label}_{state.counters[label]}]"
            state.reverse[key] = token
            if mode == "display":
                state.mapping[token] = span.value
        parts.append(token)
        pos = span.end
    parts.append(text[pos:])
    redacted = "".join(parts)

    # Escaneo final: nunca confiar en la primera pasada. Los restos se redactan
    # con un token genérico sin mapeo para no colisionar con los tokens previos.
    for _ in range(2):
        residual = scan(redacted, mode)
        if not residual:
            return redacted, spans

        parts = []
        pos = 0
        for span in residual:
            parts.append(redacted[pos : span.start])
            parts.append(f"[REDACTED_{LABELS.get(span.type, 'DATO')}]")
            pos = span.end
        parts.append(redacted[pos:])
        redacted = "".join(parts)
        spans.extend(residual)

    if scan(redacted, mode):
        raise ResidualPII("quedó PII tras dos pasadas de redacción")

    return redacted, spans


def redact_many(
    texts: list[str], mode: str = "display"
) -> tuple[list[str], list[Span], dict[str, str]]:
    """Redacta varios textos con un registro de tokens compartido.

    Se usa para el texto agregado y sus bloques/segmentos: así un mismo valor
    recibe el mismo token en todos ellos y ninguno queda sin escanear.
    """
    if mode not in ("display", "egress"):
        raise ValueError("mode debe ser display o egress")

    state = _RedactionState(counters=Counter(), reverse={}, mapping={})
    redacted_texts: list[str] = []
    all_spans: list[Span] = []
    for text in texts:
        redacted, spans = _redact_once(text, mode, state)
        redacted_texts.append(redacted)
        all_spans.extend(spans)
    return redacted_texts, all_spans, state.mapping


def redact(text: str, mode: str = "display") -> tuple[str, list[Span], dict[str, str]]:
    redacted, spans, mapping = redact_many([text], mode)
    return redacted[0], spans, mapping


def entity_counts(spans: list[Span]) -> list[dict]:
    counts = Counter(s.type for s in spans)
    return [{"type": t, "count": c} for t, c in sorted(counts.items())]


def model_version() -> str:
    try:
        import spacy

        return f"spacy-{spacy.__version__}/{settings.spacy_model}"
    except Exception:  # pragma: no cover
        return "spacy/unknown"


def elapsed_ms(start: float) -> int:
    return int((time.perf_counter() - start) * 1000)
