import '../api/models.dart';

/// Validador y anonimizador determinista local (offline) para español clínico.
///
/// Replica la lógica de `spoken_numbers.py` + patrones de `deid.py` para
/// detectar cédulas y teléfonos dictados (dígito a dígito, en pares, en tríos
/// o en cifra completa hablada), correos, RIF, historias clínicas y nombres
/// introducidos por frases ("mi nombre es", "me llamo", "yo soy", "paciente:", "Dr.").
class LocalDeid {
  const LocalDeid._();

  static const Map<String, int> _units = {
    'cero': 0,
    'uno': 1,
    'un': 1,
    'una': 1,
    'dos': 2,
    'tres': 3,
    'cuatro': 4,
    'cinco': 5,
    'seis': 6,
    'siete': 7,
    'ocho': 8,
    'nueve': 9,
  };

  static const Map<String, int> _teensTwenties = {
    'diez': 10,
    'once': 11,
    'doce': 12,
    'trece': 13,
    'catorce': 14,
    'quince': 15,
    'dieciseis': 16,
    'diecisiete': 17,
    'dieciocho': 18,
    'diecinueve': 19,
    'veinte': 20,
    'veintiuno': 21,
    'veintiun': 21,
    'veintiuna': 21,
    'veintidos': 22,
    'veintitres': 23,
    'veinticuatro': 24,
    'veinticinco': 25,
    'veintiseis': 26,
    'veintisiete': 27,
    'veintiocho': 28,
    'veintinueve': 29,
  };

  static const Map<String, int> _tens = {
    'treinta': 30,
    'cuarenta': 40,
    'cincuenta': 50,
    'sesenta': 60,
    'setenta': 70,
    'ochenta': 80,
    'noventa': 90,
  };

  static const Map<String, int> _hundreds = {
    'cien': 100,
    'ciento': 100,
    'doscientos': 200,
    'doscientas': 200,
    'trescientos': 300,
    'trescientas': 300,
    'cuatrocientos': 400,
    'cuatrocientas': 400,
    'quinientos': 500,
    'quinientas': 500,
    'seiscientos': 600,
    'seiscientas': 600,
    'setecientos': 700,
    'setecientas': 700,
    'ochocientos': 800,
    'ochocientas': 800,
    'novecientos': 900,
    'novecientas': 900,
  };

  static const Map<String, int> _multipliers = {
    'mil': 1000,
    'millon': 1000000,
    'millones': 1000000,
  };

  static const Map<String, String> _labels = {
    'PERSON': 'PACIENTE',
    'CEDULA': 'CEDULA',
    'TELEFONO': 'TELEFONO',
    'EMAIL': 'EMAIL',
    'DIRECCION': 'DIRECCION',
    'ID': 'ID',
    'RIF': 'ID',
  };

  static const Map<String, int> _priority = {
    'RIF': 110,
    'CEDULA': 100,
    'EMAIL': 100,
    'TELEFONO': 95,
    'ID': 95,
    'DIRECCION': 90,
    'PERSON': 80,
  };

  /// Palabras que nunca son nombres propios tras "yo soy", "mi nombre es", etc.
  static const Set<String> _nonNameWords = {
    'el', 'la', 'los', 'las', 'un', 'una', 'unos', 'unas', 'de', 'del',
    'y', 'e', 'o', 'u', 'en', 'con', 'por', 'para', 'sin', 'que', 'es',
    'paciente', 'medico', 'medica', 'doctor', 'doctora', 'hombre', 'mujer',
    'nino', 'nina', 'adulto', 'mayor', 'joven', 'persona', 'familiar',
    'hipertenso', 'hipertensa', 'diabetico', 'diabetica', 'alergico', 'alergica',
    'asmatico', 'asmatica', 'venezolano', 'venezolana', 'colombiano', 'colombiana',
    'muy', 'mas', 'menos', 'tan', 'algo', 'todo', 'nada', 'aqui', 'voy', 'tengo',
    'vengo', 'estoy', 'siento', 'creo', 'quien', 'como', 'cuando', 'donde',
    'bueno', 'buena', 'malo', 'mala', 'nuevo', 'nueva', 'control', 'consulta',
  };

  static final RegExp _tokenRe = RegExp(
    r'\+?\d+(?:[.\-]\d+)*|[A-Za-zÁÉÍÓÚÑÜáéíóúñü]+',
  );
  // Solo separador simple: evita unir columnas de tabla ("  "), saltos o fechas ("/").
  static final RegExp _sepRe = RegExp(r'^(?: |, ?|\. ?|\-|\–|\—)$');
  static final RegExp _breakSepRe = RegExp(r'[,;\-–—\n]');
  static final RegExp _decimalMeasureRe = RegExp(r'^\d{1,3}\.\d{1,2}$');
  static final RegExp _dateRe =
      RegExp(r'^\d{1,2}[/\-]\d{1,2}[/\-]\d{2,4}$|^\d{4}-\d{2}-\d{2}$');
  static final RegExp _clinicalUnitRe = RegExp(
    r'^\s*(?:mg|g|kg|mcg|ug|µg|ml|dl|l|cc|mmhg|mm\s*hg|ui|u/l|iu|meq|mmol|'
    r'lpm|rpm|bpm|cm|mm|m|%|/mm3|/mm\^3|/ul|/µl|x10|cel|c[eé]lulas|'
    r'grados|°c|a[ñn]os?|d[ií]as?|horas?|minutos?|meses?|semanas?|'
    r'tabletas?|comprimidos?|c[aá]psulas?|gotas?|dosis)\b',
    caseSensitive: false,
  );
  static final RegExp _labCtxRe = RegExp(
    r'\b(?:hemat[ií]es|eritrocitos|gl[oó]bulos|plaquetas|leucocitos|'
    r'hemoglobina|hematocrito|glicemia|glucemia|creatinina|colesterol|'
    r'triglic[eé]ridos|urea|sodio|potasio|cloro|bilirrubina|referencia|'
    r'resultado|examen|rango|unidad|vcm|hcm|chcm|rdw|vsg|hba1c|tsh|pcr)\b',
    caseSensitive: false,
  );
  static final RegExp _phoneCtxRe = RegExp(
    r'\b(?:tel[eé]fono|tel\.?|celular|m[oó]vil|whatsapp|contacto|llamar|'
    r'n[uú]mero\s+de\s+(?:tel[eé]fono|contacto|celular)|mi\s+n[uú]mero)\b',
    caseSensitive: false,
  );
  static final RegExp _cedulaCtxRe = RegExp(
    r'\b(?:c[eé]dula(?:\s+de\s+identidad)?|c\.?i\.?|documento\s+de\s+identidad|'
    r'identidad|n[uú]mero\s+de\s+c[eé]dula)\b',
    caseSensitive: false,
  );
  static final RegExp _idPrefixRe = RegExp(
    r'(?:^|[\s,:(])([VEJP])(?:\s*[-–—.]\s*|\s+)$',
    caseSensitive: false,
  );
  static final RegExp _vePhone11Re =
      RegExp(r'^0(?:412|414|416|424|426|2[1-9]\d)\d{7}$');
  static final RegExp _vePhone10Re =
      RegExp(r'^(?:412|414|416|424|426|2[1-9]\d)\d{7}$');
  static final RegExp _vePhone12Re =
      RegExp(r'^58(?:412|414|416|424|426|2[1-9]\d)\d{7}$');

  // Nombres propios tras frase introductoria:
  // El prefijo es insensible a mayúsculas, pero el nombre EXIGE mayúscula inicial
  // real (evita comerse palabras comunes en minúsculas tras "mi nombre es ...").
  static final RegExp _personIntroRe = RegExp(
    r'\b(?:(?:[Mm]e|[Mm][Ee])\s+[Ll]lamo|'
    r'(?:[Mm]i|[Mm][Ii])\s+[Nn]ombre\s+[Ee]s|'
    r'(?:[Yy]o|[Yy][Oo])\s+[Ss]oy|'
    r'(?:[Pp]aciente|[Dd]r\.?|[Dd]ra\.?|[Dd]octor|[Dd]octora|'
    r'[Hh]ijos?|[Aa]compa[ñn]ante|[Ff]amiliar|[Cc][oó]nyuge|'
    r'[Rr]epresentante|[Tt]utor|[Pp]areja))\s*[:\-]?\s+'
    r'([A-ZÁÉÍÓÚÑÜ][a-záéíóúñü]{2,}(?:\s+(?:(?:de|del|la|las|los|y)\s+)?[A-ZÁÉÍÓÚÑÜ][a-záéíóúñü]{2,}){0,3})',
  );

  static final List<(String, RegExp, int)> _regexPatterns = [
    (
      'EMAIL',
      RegExp(r'\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}\b'),
      0,
    ),
    (
      'RIF',
      RegExp(r'\bRIF\s*[:#\-]?\s*[VEJP]-?\d{8,9}-?\d?\b', caseSensitive: false),
      0,
    ),
    (
      'ID',
      RegExp(
        r'\b(?:historia(?:\s+cl[ií]nica)?|h\.?c\.?l\.?|h\.?c\.?|mrn|expediente)'
        r'\s*(?:n[°º.]?|[:#\-])?\s*[A-Za-z]?-?\d{2,9}(?:-?\d{1,6})?\b',
        caseSensitive: false,
      ),
      0,
    ),
    (
      'DIRECCION',
      RegExp(
        r'\b(?:urb\.|urbanizaci[oó]n|av\.|avenida|calle|carrera|res\.|residencia|'
        r'sector|edificio|apto\.|c\.c\.|quinta)\s+[^\n,;]{1,60}',
        caseSensitive: false,
      ),
      0,
    ),
    (
      'DIRECCION',
      RegExp(
        r'\b(?:reside|vive|domicilio|direcci[oó]n)\s*(?:en\s+|:\s*)?'
        r'([^\n,;.]{1,80})',
        caseSensitive: false,
      ),
      1,
    ),
    (
      'LOC',
      RegExp(
        r'\bprocedente\s+de\s+([^\n,;.]{1,60})',
        caseSensitive: false,
      ),
      1,
    ),
  ];

  static String _stripAccents(String s) {
    const map = {
      'á': 'a',
      'é': 'e',
      'í': 'i',
      'ó': 'o',
      'ú': 'u',
      'ü': 'u',
      'ñ': 'n',
    };
    final lower = s.toLowerCase();
    final buf = StringBuffer();
    for (final code in lower.runes) {
      final ch = String.fromCharCode(code);
      buf.write(map[ch] ?? ch);
    }
    return buf.toString();
  }

  static int _lastMatchEnd(RegExp re, String s) {
    var last = -1;
    for (final m in re.allMatches(s)) {
      last = m.end;
    }
    return last;
  }

  static bool _isNumWord(String norm) =>
      _units.containsKey(norm) ||
      _teensTwenties.containsKey(norm) ||
      _tens.containsKey(norm) ||
      _hundreds.containsKey(norm) ||
      _multipliers.containsKey(norm);

  static bool _isNonNamePhrase(String value) {
    final words = RegExp(r'[A-Za-zÁÉÍÓÚÑÜáéíóúñü]+')
        .allMatches(value)
        .map((m) => _stripAccents(m.group(0)!))
        .toList();
    if (words.isEmpty) return true;
    // Si la primera palabra del presunto nombre es una stopword (ej. "Paciente", "Hipertenso"),
    // descartamos el match.
    if (_nonNameWords.contains(words.first)) return true;
    return words.every(_nonNameWords.contains);
  }

  static List<List<_Tok>> _tokenizeRuns(String text) {
    final all = <_Tok>[];
    for (final m in _tokenRe.allMatches(text)) {
      final raw = m.group(0)!;
      final first = raw.codeUnitAt(0);
      final isDigit = (first >= 48 && first <= 57) ||
          (raw.startsWith('+') && raw.length > 1);
      if (isDigit) {
        if (_decimalMeasureRe.hasMatch(raw)) continue;
        all.add(_Tok(raw, raw, m.start, m.end, 'digits'));
      } else {
        final norm = _stripAccents(raw);
        if (_isNumWord(norm)) {
          all.add(_Tok(raw, norm, m.start, m.end, 'word'));
        } else if (norm == 'y') {
          all.add(_Tok(raw, norm, m.start, m.end, 'y'));
        }
      }
    }

    final runs = <List<_Tok>>[];
    var cur = <_Tok>[];
    for (final tok in all) {
      if (cur.isEmpty) {
        if (tok.kind == 'y') continue;
        cur = [tok];
        continue;
      }
      final gap = text.substring(cur.last.end, tok.start);
      if (_sepRe.hasMatch(gap)) {
        cur.add(tok);
      } else {
        runs.add(cur);
        cur = tok.kind == 'y' ? <_Tok>[] : [tok];
      }
    }
    if (cur.isNotEmpty) runs.add(cur);

    final cleaned = <List<_Tok>>[];
    for (var run in runs) {
      while (run.isNotEmpty && run.first.kind == 'y') {
        run = run.sublist(1);
      }
      while (run.isNotEmpty && run.last.kind == 'y') {
        run = run.sublist(0, run.length - 1);
      }
      while (run.isNotEmpty &&
          run.first.kind == 'word' &&
          (run.first.norm == 'un' || run.first.norm == 'una')) {
        if (run.length >= 2 && _multipliers.containsKey(run[1].norm)) {
          break;
        }
        run = run.sublist(1);
        while (run.isNotEmpty && run.first.kind == 'y') {
          run = run.sublist(1);
        }
      }
      if (run.isNotEmpty) cleaned.add(run);
    }
    return cleaned;
  }

  static (String, bool) _composeRun(String text, List<_Tok> run) {
    final hasPlus = run.first.raw.startsWith('+');
    final out = <String>[];
    var totalAcc = 0;
    var groupAcc = 0;
    var hasAcc = false;
    var lastScale = 0;
    var sawY = false;

    void flush() {
      if (hasAcc) {
        out.add('${totalAcc + groupAcc}');
        totalAcc = 0;
        groupAcc = 0;
        hasAcc = false;
        lastScale = 0;
        sawY = false;
      }
    }

    for (var i = 0; i < run.length; i++) {
      final tok = run[i];
      if (i > 0) {
        final gap = text.substring(run[i - 1].end, tok.start);
        if (_breakSepRe.hasMatch(gap) && !_multipliers.containsKey(tok.norm)) {
          flush();
        }
      }

      if (tok.kind == 'y') {
        sawY = true;
        continue;
      }

      if (tok.kind == 'digits') {
        final digits = tok.raw.replaceAll(RegExp(r'\D'), '');
        if (digits.isEmpty) continue;
        final nextIsMult =
            i + 1 < run.length && _multipliers.containsKey(run[i + 1].norm);
        if (nextIsMult ||
            (hasAcc &&
                totalAcc > 0 &&
                groupAcc == 0 &&
                digits.length <= 3 &&
                !digits.startsWith('0'))) {
          groupAcc += int.parse(digits);
          hasAcc = true;
          lastScale = 1;
          sawY = false;
        } else {
          flush();
          out.add(digits);
        }
        continue;
      }

      final w = tok.norm;
      if (w == 'cero') {
        flush();
        out.add('0');
        continue;
      }
      if (_multipliers.containsKey(w)) {
        final mult = _multipliers[w]!;
        if (!hasAcc) {
          groupAcc = 1;
          hasAcc = true;
        }
        totalAcc += (groupAcc == 0 ? 1 : groupAcc) * mult;
        groupAcc = 0;
        lastScale = 4;
        sawY = false;
        continue;
      }
      if (_hundreds.containsKey(w)) {
        if (hasAcc && (lastScale == 1 || lastScale == 2 || lastScale == 3)) {
          flush();
        }
        groupAcc += _hundreds[w]!;
        hasAcc = true;
        lastScale = 3;
        sawY = false;
        continue;
      }
      if (_tens.containsKey(w)) {
        if (hasAcc && (lastScale == 1 || lastScale == 2)) flush();
        groupAcc += _tens[w]!;
        hasAcc = true;
        lastScale = 2;
        sawY = false;
        continue;
      }
      if (_teensTwenties.containsKey(w)) {
        if (hasAcc && (lastScale == 1 || lastScale == 2)) flush();
        groupAcc += _teensTwenties[w]!;
        hasAcc = true;
        lastScale = 1;
        sawY = false;
        continue;
      }
      if (_units.containsKey(w)) {
        final canAdd = hasAcc &&
            ((lastScale == 2 && sawY) || lastScale == 3 || lastScale == 4);
        if (!canAdd) flush();
        groupAcc += _units[w]!;
        hasAcc = true;
        lastScale = 1;
        sawY = false;
      }
    }

    flush();
    return (out.join(), hasPlus);
  }

  static List<_Span> _spokenSpans(String text) {
    final spans = <_Span>[];
    for (final run in _tokenizeRuns(text)) {
      final (digits, hasPlus) = _composeRun(text, run);
      if (digits.isEmpty) continue;
      final start = run.first.start;
      final end = run.last.end;
      final raw = text.substring(start, end).trim();
      if (_dateRe.hasMatch(raw)) continue;

      final n = digits.length;
      if (n < 6 || n > 14) continue;

      final prevStart = start > 75 ? start - 75 : 0;
      final prevWindow = text.substring(prevStart, start);
      final afterEnd = end + 30 < text.length ? end + 30 : text.length;
      final afterWindow = text.substring(end, afterEnd);
      final aroundStart = start > 50 ? start - 50 : 0;
      final aroundWindow = text.substring(aroundStart, afterEnd);

      final phonePos = _lastMatchEnd(_phoneCtxRe, prevWindow);
      final cedulaPos = _lastMatchEnd(_cedulaCtxRe, prevWindow);
      final hasPhoneCtx = phonePos >= 0;
      final hasCedulaCtx = cedulaPos >= 0;
      final phoneCloser =
          hasPhoneCtx && (!hasCedulaCtx || phonePos > cedulaPos);
      final cedulaCloser =
          hasCedulaCtx && (!hasPhoneCtx || cedulaPos > phonePos);

      final hasClinicalUnit = _clinicalUnitRe.hasMatch(afterWindow);
      final hasLabCtx = _labCtxRe.hasMatch(aroundWindow);
      final hasSpokenWords = run.any((t) => t.kind == 'word');
      final isMultiDigitBlocks = run.length > 1 && !hasSpokenWords;

      var adjStart = start;
      var hasLetterPrefix = false;
      final pMatch = _idPrefixRe.firstMatch(prevWindow);
      if (pMatch != null && !phoneCloser) {
        final letter = pMatch.group(1)!.toUpperCase();
        if (letter == 'V' ||
            letter == 'J' ||
            letter == 'P' ||
            cedulaCloser ||
            pMatch.group(0)!.contains('-')) {
          hasLetterPrefix = true;
          adjStart = prevStart +
              pMatch.start +
              pMatch.group(0)!.indexOf(pMatch.group(1)!);
        }
      }

      if ((n == 11 && _vePhone11Re.hasMatch(digits)) ||
          (n == 10 && _vePhone10Re.hasMatch(digits) && !cedulaCloser) ||
          (n == 12 && _vePhone12Re.hasMatch(digits)) ||
          (hasPlus && n >= 10 && n <= 13) ||
          (phoneCloser && n >= 7 && n <= 13 && !hasClinicalUnit)) {
        spans.add(
          _Span(start, end, 'TELEFONO', text.substring(start, end).trim()),
        );
        continue;
      }

      if ((hasClinicalUnit || hasLabCtx) &&
          !cedulaCloser &&
          !hasLetterPrefix) {
        continue;
      }

      if ((cedulaCloser || hasLetterPrefix) && n >= 6 && n <= 9) {
        spans.add(
          _Span(adjStart, end, 'CEDULA', text.substring(adjStart, end).trim()),
        );
        continue;
      }

      if (isMultiDigitBlocks) continue;

      if ((n == 7 || n == 8) &&
          !digits.startsWith('0') &&
          !hasClinicalUnit &&
          !hasLabCtx) {
        final val = int.tryParse(digits) ?? 0;
        if (val >= 1000000 && val <= 45000000) {
          spans.add(
            _Span(start, end, 'CEDULA', text.substring(start, end).trim()),
          );
        }
      }
    }
    return spans;
  }

  /// Detecta spans PII deterministas (capa 2) sin tokenizar.
  ///
  /// La capa 1 (paciente activo) y el gateway añaden/consumen estos spans.
  static List<LocalDeidSpan> detect(String text) => _mergedSpans(text)
      .map(
        (span) => LocalDeidSpan(
          start: span.start,
          end: span.end,
          type: span.type,
          value: span.value,
        ),
      )
      .toList(growable: false);

  static List<_Span> _mergedSpans(String text) {
    final spans = <_Span>[..._spokenSpans(text)];

    for (final (type, re, group) in _regexPatterns) {
      for (final m in re.allMatches(text)) {
        final val = m.group(group)?.trim() ?? '';
        if (val.length < 4) continue;
        final s = group == 0 ? m.start : text.indexOf(val, m.start);
        if (s >= 0) {
          spans.add(_Span(s, s + val.length, type, val));
        }
      }
    }

    for (final m in _personIntroRe.allMatches(text)) {
      final val = m.group(1)?.trim() ?? '';
      if (val.length < 3 || _isNonNamePhrase(val)) continue;
      final s = text.indexOf(val, m.start);
      if (s >= 0) {
        spans.add(_Span(s, s + val.length, 'PERSON', val));
      }
    }

    spans.sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      if (byStart != 0) return byStart;
      final byLen = (b.end - b.start).compareTo(a.end - a.start);
      if (byLen != 0) return byLen;
      return (_priority[b.type] ?? 0).compareTo(_priority[a.type] ?? 0);
    });

    final merged = <_Span>[];
    for (final s in spans) {
      if (merged.isEmpty || s.start >= merged.last.end) {
        merged.add(s);
      } else if ((_priority[s.type] ?? 0) > (_priority[merged.last.type] ?? 0)) {
        merged[merged.length - 1] = s;
      }
    }
    return merged;
  }

  static DeidScanResult scan(String text) {
    final merged = _mergedSpans(text);

    final counters = <String, int>{};
    final typeCounts = <String, int>{};
    final reverse = <String, String>{};
    final mapping = <String, String>{};
    final out = StringBuffer();
    var pos = 0;

    for (final span in merged) {
      out.write(text.substring(pos, span.start));
      var token = reverse[span.value];
      if (token == null) {
        final label = _labels[span.type] ?? span.type;
        final next = (counters[label] ?? 0) + 1;
        counters[label] = next;
        token = '[${label}_$next]';
        reverse[span.value] = token;
        mapping[token] = span.value;
      }
      typeCounts[span.type] = (typeCounts[span.type] ?? 0) + 1;
      out.write(token);
      pos = span.end;
    }
    out.write(text.substring(pos));

    final entities = typeCounts.entries
        .map((e) => EntityCount(type: e.key, count: e.value))
        .toList()
      ..sort((a, b) => a.type.compareTo(b.type));

    return DeidScanResult(
      text: out.toString(),
      entities: entities,
      mapping: mapping,
    );
  }
}

/// Span PII detectado por la capa determinista.
class LocalDeidSpan {
  const LocalDeidSpan({
    required this.start,
    required this.end,
    required this.type,
    required this.value,
  });

  final int start;
  final int end;
  final String type;
  final String value;
}

class _Tok {
  const _Tok(this.raw, this.norm, this.start, this.end, this.kind);
  final String raw;
  final String norm;
  final int start;
  final int end;
  final String kind;
}

class _Span {
  const _Span(this.start, this.end, this.type, this.value);
  final int start;
  final int end;
  final String type;
  final String value;
}
