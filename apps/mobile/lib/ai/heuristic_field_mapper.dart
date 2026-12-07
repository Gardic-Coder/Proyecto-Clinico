import 'dart:math' as math;

/// Tipos de campo soportados por el Contrato v1 del ADR 0006.
enum TemplateFieldType {
  text,
  multiline,
  number,
  date,
  select,
  boolean,
  multiselect;

  static TemplateFieldType fromContract(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'text':
        return TemplateFieldType.text;
      case 'multiline':
        return TemplateFieldType.multiline;
      case 'number':
        return TemplateFieldType.number;
      case 'date':
        return TemplateFieldType.date;
      case 'select':
        return TemplateFieldType.select;
      case 'boolean':
        return TemplateFieldType.boolean;
      case 'multiselect':
        return TemplateFieldType.multiselect;
      default:
        return TemplateFieldType.text;
    }
  }
}

/// Opción válida para campos `select` y `multiselect`.
class FieldOptionSpec {
  const FieldOptionSpec({
    required this.value,
    required this.label,
    this.synonyms = const [],
  });

  final String value;
  final String label;
  final List<String> synonyms;

  factory FieldOptionSpec.fromJson(Map<String, dynamic> json) {
    return FieldOptionSpec(
      value: '${json['value'] ?? ''}',
      label: '${json['label'] ?? ''}',
      synonyms: (json['synonyms'] as List<dynamic>?)
              ?.map((e) => '$e')
              .toList(growable: false) ??
          const [],
    );
  }
}

/// Definición ligera de un campo de plantilla (ADR 0006 Contrato v1).
class TemplateFieldSpec {
  const TemplateFieldSpec({
    required this.key,
    required this.label,
    required this.type,
    this.sectionKey,
    this.unit,
    this.options = const [],
    this.min,
    this.max,
    this.aiHints = const [],
  });

  final String key;
  final String label;
  final TemplateFieldType type;
  final String? sectionKey;
  final String? unit;
  final List<FieldOptionSpec> options;
  final double? min;
  final double? max;
  final List<String> aiHints;

  factory TemplateFieldSpec.fromContractJson(Map<String, dynamic> json) {
    final validation = json['validation'] as Map<String, dynamic>?;
    return TemplateFieldSpec(
      key: '${json['key'] ?? ''}',
      label: '${json['label'] ?? ''}',
      type: TemplateFieldType.fromContract('${json['type'] ?? 'text'}'),
      sectionKey: json['section_key'] as String?,
      unit: json['unit'] as String?,
      options: (json['options'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(FieldOptionSpec.fromJson)
              .toList(growable: false) ??
          const [],
      min: (validation?['min'] as num?)?.toDouble(),
      max: (validation?['max'] as num?)?.toDouble(),
      aiHints: (json['ai_hints'] as List<dynamic>?)
              ?.map((e) => '$e')
              .toList(growable: false) ??
          const [],
    );
  }
}

/// Definición ligera de plantilla usada por el mapeador heurístico.
class TemplateSpec {
  const TemplateSpec({
    required this.id,
    required this.title,
    required this.fields,
    this.sections = const {},
  });

  final String id;
  final String title;
  final List<TemplateFieldSpec> fields;

  /// Mapa `section_key -> título legible` (opcional).
  final Map<String, String> sections;

  /// Construye una [TemplateSpec] desde un objeto `TemplateVersion` del contrato v1.
  factory TemplateSpec.fromVersionJson(Map<String, dynamic> versionJson) {
    final sections = <String, String>{};
    for (final s in (versionJson['sections'] as List<dynamic>? ?? const [])) {
      if (s is Map<String, dynamic>) {
        final key = s['key'] as String?;
        final title = s['title'] as String?;
        if (key != null && title != null) {
          sections[key] = title;
        }
      }
    }
    final fields = (versionJson['fields'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(TemplateFieldSpec.fromContractJson)
        .toList(growable: false);

    return TemplateSpec(
      id: '${versionJson['template_id'] ?? versionJson['id'] ?? 'custom'}',
      title: '${versionJson['title'] ?? 'Plantilla'}',
      fields: fields,
      sections: sections,
    );
  }
}

/// Ubicación exacta en el texto fuente de donde provino una sugerencia.
class SourceSpan {
  const SourceSpan({
    required this.start,
    required this.end,
    required this.rawText,
  });

  final int start;
  final int end;
  final String rawText;
}

/// Sugerencia de valor para un campo concreto de una plantilla.
class FieldSuggestion {
  const FieldSuggestion({
    required this.fieldKey,
    required this.fieldType,
    required this.value,
    required this.confidence,
    required this.sourceSpan,
    required this.strategy,
  });

  final String fieldKey;
  final TemplateFieldType fieldType;

  /// Valor tipado según ADR 0006 (`String`, `num`, `bool` o `List<String>`).
  final Object value;

  /// Puntuación determinista en `[0.0, 1.0]`.
  final double confidence;

  final SourceSpan sourceSpan;

  /// Estrategia que produjo la sugerencia (auditable).
  final String strategy;

  /// Confianza por debajo de este umbral exige revisión visual destacada.
  static const double reviewThreshold = 0.70;

  bool get needsReview => confidence < reviewThreshold;
}

/// Resultado completo del mapeo heurístico sobre un texto OCR/ASR/manual.
class HeuristicMappingResult {
  const HeuristicMappingResult({
    required this.suggestions,
    required this.unmappedLines,
    required this.latencyUs,
  });

  /// Mapa indexado por `fieldKey` con la mejor sugerencia por campo.
  final Map<String, FieldSuggestion> suggestions;

  /// Líneas no asignadas a ningún campo (útiles para revisión o volcado libre).
  final List<String> unmappedLines;

  /// Latencia de ejecución en microsegundos.
  final int latencyUs;

  double get latencyMs => latencyUs / 1000.0;
}

/// Mapeador heurístico determinista **texto → campos de plantilla** (100 % offline).
///
/// Reglas de seguridad clínica:
/// - Nunca inventa valores ni muta dígitos en campos numéricos (solo normaliza
///   separadores decimales/de miles y valida rangos `min`/`max`).
/// - Maneja negación clínica en español (`afebril`, `sin disnea`, `niega náuseas`).
/// - Devuelve `confidence` y `sourceSpan` auditables para cada sugerencia.
class HeuristicFieldMapper {
  const HeuristicFieldMapper();

  static const Map<String, int> _spanishMonths = {
    'enero': 1,
    'ene': 1,
    'febrero': 2,
    'feb': 2,
    'marzo': 3,
    'mar': 3,
    'abril': 4,
    'abr': 4,
    'mayo': 5,
    'may': 5,
    'junio': 6,
    'jun': 6,
    'julio': 7,
    'jul': 7,
    'agosto': 8,
    'ago': 8,
    'septiembre': 9,
    'setiembre': 9,
    'sep': 9,
    'sept': 9,
    'octubre': 10,
    'oct': 10,
    'noviembre': 11,
    'nov': 11,
    'diciembre': 12,
    'dic': 12,
  };

  static final RegExp _isoDateRe = RegExp(r'\b(20\d{2}|19\d{2})-(\d{1,2})-(\d{1,2})\b');
  static final RegExp _dmyDateRe = RegExp(r'\b(\d{1,2})[/\-](\d{1,2})[/\-](\d{2,4})\b');
  static final RegExp _textDateRe = RegExp(
    r'\b(\d{1,2})\s+de\s+([a-záéíóú]+)\s+(?:de|del)\s+(20\d{2}|19\d{2})\b',
    caseSensitive: false,
  );
  static final RegExp _bpRe = RegExp(
    r'(?:\b(?:ta|t\.?a\.?|pa|p\.?a\.?|tension\s+arterial|presion\s+arterial)\b\s*[:\-=]?\s*)(\d{2,3})\s*/\s*(\d{2,3})(?:\s*mm\s*hg)?',
    caseSensitive: false,
  );
  static final RegExp _numberRe = RegExp(r'(?<![A-Za-z0-9_])(\d+(?:[.,]\d+)?)(?![A-Za-z0-9_])');
  static final RegExp _negationRe = RegExp(
    r'\b(?:sin|no|niega|ausencia\s+de|ausente|negativo\s+para|libre\s+de)\b',
    caseSensitive: false,
  );
  static final RegExp _feverPositiveRe = RegExp(
    r'\b(?:febril|fiebre\s+(?:presente|positiva|alta|persistente|de)|hipertermia|pico\s+febril)\b',
    caseSensitive: false,
  );
  static final RegExp _feverNegativeRe = RegExp(
    r'\b(?:afebril|sin\s+fiebre|niega\s+fiebre|no\s+(?:presenta|refiere|tiene)?\s*fiebre|normotermic[oa])\b',
    caseSensitive: false,
  );
  static final RegExp _tempValueRe = RegExp(
    r'\b(3[5-9]|4[0-2])(?:[.,](\d))?\s*(?:°\s*c|c°|grados)\b',
    caseSensitive: false,
  );
  static final RegExp _boolYesRe = RegExp(r'\b(?:si|presente|positivo|positiva|true|x)\b');
  static final RegExp _boolNoRe = RegExp(r'\b(?:no|ausente|negativo|negativa|false|niega)\b');

  /// Ejecuta el mapeo heurístico de [text] contra todos los campos de [template].
  HeuristicMappingResult mapText({
    required String text,
    required TemplateSpec template,
  }) {
    final watch = Stopwatch()..start();
    final lines = _splitLinesWithOffsets(text);
    final suggestions = <String, FieldSuggestion>{};
    final claimedLineIndices = <int>{};

    final fieldMatchers = <String, List<_FieldKeyword>>{
      for (final f in template.fields) f.key: _buildKeywords(f, template.sections),
    };

    // 1. Identificar qué líneas son encabezados explícitos de campo o sección.
    final lineHeaderField = <int, _HeaderHit>{};
    for (var i = 0; i < lines.length; i++) {
      final hit = _matchLineHeader(lines[i], template.fields, fieldMatchers);
      if (hit != null) {
        lineHeaderField[i] = hit;
      }
    }

    // 2. Extraer por encabezados/filas explícitas (`label: valor` o fila tabular).
    for (var i = 0; i < lines.length; i++) {
      final hit = lineHeaderField[i];
      if (hit == null) continue;
      final field = hit.field;
      if (suggestions.containsKey(field.key) &&
          suggestions[field.key]!.confidence >= hit.baseConfidence) {
        continue;
      }

      final line = lines[i];
      var inlineRest = line.raw.substring(hit.valueStartInLine).trim();
      var spanStart = line.start + hit.valueStartInLine;
      var spanEnd = line.end;

      // Si es campo multilínea (o texto cuyo contenido continúa en la siguiente línea),
      // recolectamos las líneas siguientes hasta el próximo encabezado reconocido.
      final collected = <String>[];
      if (inlineRest.isNotEmpty) {
        collected.add(inlineRest);
      }
      claimedLineIndices.add(i);

      if (field.type == TemplateFieldType.multiline ||
          (field.type == TemplateFieldType.text && inlineRest.isEmpty)) {
        var j = i + 1;
        while (j < lines.length) {
          if (lineHeaderField.containsKey(j)) break;
          final nextTrim = lines[j].raw.trim();
          if (nextTrim.isEmpty) {
            if (collected.isNotEmpty) break;
            j++;
            continue;
          }
          if (_looksLikeGenericHeader(nextTrim) && collected.isNotEmpty) break;
          collected.add(nextTrim);
          spanEnd = lines[j].end;
          claimedLineIndices.add(j);
          if (field.type == TemplateFieldType.text) break;
          j++;
        }
      }

      final rawBlock = collected.join('\n').trim();
      if (rawBlock.isEmpty) continue;

      final parsed = _parseValueForField(
        field: field,
        rawText: rawBlock,
        spanStart: spanStart,
        spanEnd: spanEnd,
        baseConfidence: hit.baseConfidence,
        strategy: hit.strategy,
      );
      if (parsed != null) {
        _putIfBetter(suggestions, parsed);
      }
    }

    // 3. Fallback semántico sobre texto completo para campos tipados aún vacíos.
    for (final field in template.fields) {
      if (suggestions.containsKey(field.key)) continue;

      FieldSuggestion? fallback;
      switch (field.type) {
        case TemplateFieldType.number:
          fallback = _fallbackNumber(field, text, lines, fieldMatchers[field.key]!);
          break;
        case TemplateFieldType.date:
          fallback = _fallbackDate(field, text, lines);
          break;
        case TemplateFieldType.boolean:
          fallback = _fallbackBoolean(field, text);
          break;
        case TemplateFieldType.select:
          fallback = _fallbackSelect(field, text);
          break;
        case TemplateFieldType.multiselect:
          fallback = _fallbackMultiselect(field, text);
          break;
        case TemplateFieldType.text:
        case TemplateFieldType.multiline:
          fallback = _fallbackInlineCue(field, lines, fieldMatchers[field.key]!);
          break;
      }

      if (fallback != null) {
        _putIfBetter(suggestions, fallback);
      }
    }

    // 4. Registrar líneas no mapeadas (solo líneas con contenido útil).
    final unmapped = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final t = lines[i].raw.trim();
      if (t.isEmpty) continue;
      if (!claimedLineIndices.contains(i)) {
        unmapped.add(t);
      }
    }

    watch.stop();
    return HeuristicMappingResult(
      suggestions: suggestions,
      unmappedLines: unmapped,
      latencyUs: watch.elapsedMicroseconds,
    );
  }

  static void _putIfBetter(
    Map<String, FieldSuggestion> map,
    FieldSuggestion candidate,
  ) {
    final existing = map[candidate.fieldKey];
    if (existing == null || candidate.confidence > existing.confidence) {
      map[candidate.fieldKey] = candidate;
    }
  }

  static List<_FieldKeyword> _buildKeywords(
    TemplateFieldSpec field,
    Map<String, String> sections,
  ) {
    final out = <_FieldKeyword>[];
    final seen = <String>{};

    void add(String raw, double baseConfidence, String strategy) {
      final norm = normalize(raw);
      if (norm.length < 2 || !seen.add(norm)) return;
      out.add(_FieldKeyword(norm: norm, confidence: baseConfidence, strategy: strategy));
    }

    add(field.label, 0.93, 'label_match');
    add(field.key.replaceAll('_', ' '), 0.88, 'key_match');
    for (final hint in field.aiHints) {
      add(hint, 0.84, 'ai_hint_match');
    }

    // Pistas clínicas estándar para campos frecuentes del MVP (SOAP / Evolución).
    final normKey = normalize(field.key);
    final normLabel = normalize(field.label);

    if (normKey.contains('motivo') || normLabel.contains('motivo')) {
      add('mc', 0.85, 'clinical_abbr');
      add('motivo de consulta', 0.93, 'label_match');
      add('motivo', 0.86, 'ai_hint_match');
    }
    if (normKey.contains('enfermedad_actual') || normLabel.contains('enfermedad actual')) {
      add('ea', 0.84, 'clinical_abbr');
      add('hea', 0.84, 'clinical_abbr');
      add('subjetivo', 0.82, 'section_header');
      add('historia de enfermedad actual', 0.90, 'label_match');
    }
    if (normKey.contains('impresion_diagnostica') || normLabel.contains('diagnost')) {
      add('idx', 0.88, 'clinical_abbr');
      add('dx', 0.86, 'clinical_abbr');
      add('diagnostico', 0.90, 'label_match');
      add('impresion diagnostica', 0.93, 'label_match');
      add('analisis', 0.80, 'section_header');
    }
    if (normKey == 'conducta' || normLabel.contains('conducta')) {
      add('plan', 0.82, 'section_header');
      add('manejo', 0.82, 'ai_hint_match');
      add('destino', 0.80, 'ai_hint_match');
    }
    if (normKey.contains('ta_sistolica') || normLabel.contains('sistolica')) {
      add('ta', 0.88, 'clinical_abbr');
      add('pa', 0.85, 'clinical_abbr');
      add('tension arterial', 0.90, 'label_match');
      add('presion arterial', 0.90, 'label_match');
    }
    if (normKey == 'fiebre' || normLabel.contains('fiebre')) {
      add('fiebre', 0.90, 'label_match');
      add('temperatura', 0.80, 'ai_hint_match');
    }
    if (normKey.contains('sintomas_asociados')) {
      add('sintomas', 0.85, 'ai_hint_match');
      add('sintomas asociados', 0.92, 'label_match');
    }
    if (normKey.contains('fecha_inicio')) {
      add('fecha inicio', 0.90, 'label_match');
      add('inicio de sintomas', 0.88, 'label_match');
      add('inicio', 0.78, 'ai_hint_match');
    }
    if (normKey.contains('evolucion_general')) {
      add('evolucion', 0.86, 'label_match');
      add('estado general', 0.84, 'ai_hint_match');
    }
    if (normKey.contains('hallazgos')) {
      add('hallazgos', 0.90, 'label_match');
      add('examen fisico', 0.84, 'ai_hint_match');
      add('objetivo', 0.80, 'section_header');
    }
    if (normKey.contains('indicaciones')) {
      add('indicaciones', 0.92, 'label_match');
      add('pendientes', 0.84, 'ai_hint_match');
      add('plan', 0.82, 'section_header');
      add('tratamiento', 0.82, 'ai_hint_match');
    }

    // Ordenar más largo primero para evitar que un alias corto eclipse a la etiqueta completa.
    out.sort((a, b) => b.norm.length.compareTo(a.norm.length));
    return out;
  }

  static _HeaderHit? _matchLineHeader(
    _LineSlice line,
    List<TemplateFieldSpec> fields,
    Map<String, List<_FieldKeyword>> fieldMatchers,
  ) {
    final raw = line.raw;
    final trimmedLeft = raw.trimLeft();
    if (trimmedLeft.isEmpty) return null;
    final leadingSpaces = raw.length - trimmedLeft.length;
    final normLine = normalize(trimmedLeft);

    // 1. Formato explícito con delimitador `Etiqueta: valor` o `Etiqueta - valor`
    final colonIdx = trimmedLeft.indexOf(':');
    if (colonIdx > 0 && colonIdx <= 48) {
      final rawLeft = trimmedLeft.substring(0, colonIdx).trim();
      final normLeft = normalize(rawLeft);

      // Encabezados SOAP de 1 letra (`S:`, `O:`, `A:`, `P:`)
      final soapTarget = _matchSoapSingleLetter(normLeft, fields);
      if (soapTarget != null) {
        return _HeaderHit(
          field: soapTarget,
          valueStartInLine: leadingSpaces + colonIdx + 1,
          baseConfidence: 0.83,
          strategy: 'soap_section_header',
        );
      }

      _HeaderHit? best;
      var bestScore = 0;
      for (final f in fields) {
        for (final kw in fieldMatchers[f.key]!) {
          if (normLeft == kw.norm ||
              (kw.norm.length >= 4 &&
                  (normLeft.startsWith('${kw.norm} ') ||
                      normLeft.endsWith(' ${kw.norm}') ||
                      normLeft.contains(kw.norm)))) {
            final score = (normLeft == kw.norm ? 1000 : 500) + kw.norm.length;
            if (score > bestScore) {
              bestScore = score;
              best = _HeaderHit(
                field: f,
                valueStartInLine: leadingSpaces + colonIdx + 1,
                baseConfidence: normLeft == kw.norm
                    ? kw.confidence
                    : math.max(0.75, kw.confidence - 0.06),
                strategy: kw.strategy,
              );
            }
          }
        }
      }
      if (best != null) return best;
    }

    // 2. Fila tabular (ej. `Hemoglobina    12.5    g/dL    12.0 - 16.0`)
    _HeaderHit? bestRow;
    var bestRowLen = 0;
    for (final f in fields) {
      if (f.type != TemplateFieldType.number &&
          f.type != TemplateFieldType.date &&
          f.type != TemplateFieldType.text) {
        continue;
      }
      for (final kw in fieldMatchers[f.key]!) {
        if (kw.norm.length < 3) continue;
        if (_startsWithToken(normLine, kw.norm) && kw.norm.length > bestRowLen) {
          final afterNormIdx = _findRawOffsetAfterPrefix(trimmedLeft, kw.norm);
          if (afterNormIdx == null || afterNormIdx >= trimmedLeft.length) {
            continue;
          }
          final remainder = trimmedLeft.substring(afterNormIdx).trim();
          // Exigir separación clara (espacio/tab/dos puntos) y contenido útil tras la etiqueta.
          if (remainder.isEmpty) continue;
          if (f.type == TemplateFieldType.number && !_numberRe.hasMatch(remainder)) {
            continue;
          }
          if (f.type == TemplateFieldType.date &&
              !_isoDateRe.hasMatch(remainder) &&
              !_dmyDateRe.hasMatch(remainder) &&
              !_textDateRe.hasMatch(remainder)) {
            continue;
          }
          bestRowLen = kw.norm.length;
          bestRow = _HeaderHit(
            field: f,
            valueStartInLine: leadingSpaces + afterNormIdx,
            baseConfidence: math.min(0.92, kw.confidence),
            strategy: 'lab_row',
          );
        }
      }
    }
    return bestRow;
  }

  static TemplateFieldSpec? _matchSoapSingleLetter(
    String normLeft,
    List<TemplateFieldSpec> fields,
  ) {
    if (normLeft.length != 1) return null;
    if (normLeft == 's') {
      return _firstFieldMatching(
        fields,
        (f) => f.key == 'enfermedad_actual' || f.sectionKey == 's',
      );
    }
    if (normLeft == 'o') {
      return _firstFieldMatching(
        fields,
        (f) =>
            f.key == 'hallazgos' ||
            (f.sectionKey == 'o' && f.type == TemplateFieldType.multiline),
      );
    }
    if (normLeft == 'a') {
      return _firstFieldMatching(
        fields,
        (f) => f.key == 'impresion_diagnostica' || f.sectionKey == 'a',
      );
    }
    if (normLeft == 'p') {
      return _firstFieldMatching(
        fields,
        (f) =>
            f.key == 'indicaciones' ||
            f.key == 'conducta' ||
            f.sectionKey == 'p',
      );
    }
    return null;
  }

  static TemplateFieldSpec? _firstFieldMatching(
    List<TemplateFieldSpec> fields,
    bool Function(TemplateFieldSpec) predicate,
  ) {
    for (final f in fields) {
      if (predicate(f)) return f;
    }
    return null;
  }

  static FieldSuggestion? _parseValueForField({
    required TemplateFieldSpec field,
    required String rawText,
    required int spanStart,
    required int spanEnd,
    required double baseConfidence,
    required String strategy,
  }) {
    switch (field.type) {
      case TemplateFieldType.text:
      case TemplateFieldType.multiline:
        final cleaned = rawText.trim();
        if (cleaned.isEmpty) return null;
        return FieldSuggestion(
          fieldKey: field.key,
          fieldType: field.type,
          value: cleaned,
          confidence: baseConfidence,
          sourceSpan: SourceSpan(start: spanStart, end: spanEnd, rawText: cleaned),
          strategy: strategy,
        );

      case TemplateFieldType.number:
        final numHit = _extractNumberFromSegment(field, rawText);
        if (numHit == null) return null;
        return FieldSuggestion(
          fieldKey: field.key,
          fieldType: field.type,
          value: numHit.value,
          confidence: math.min(0.97, baseConfidence + (numHit.unitMatched ? 0.03 : 0.0)),
          sourceSpan: SourceSpan(
            start: spanStart + numHit.localStart,
            end: spanStart + numHit.localEnd,
            rawText: numHit.rawToken,
          ),
          strategy: strategy,
        );

      case TemplateFieldType.date:
        final dateHit = _extractDate(rawText);
        if (dateHit == null) return null;
        return FieldSuggestion(
          fieldKey: field.key,
          fieldType: field.type,
          value: dateHit.isoDate,
          confidence: math.min(0.96, baseConfidence + 0.02),
          sourceSpan: SourceSpan(
            start: spanStart + dateHit.localStart,
            end: spanStart + dateHit.localEnd,
            rawText: dateHit.rawToken,
          ),
          strategy: strategy,
        );

      case TemplateFieldType.boolean:
        final boolHit = _extractBoolean(field, rawText);
        if (boolHit == null) return null;
        return FieldSuggestion(
          fieldKey: field.key,
          fieldType: field.type,
          value: boolHit.value,
          confidence: math.min(0.95, baseConfidence),
          sourceSpan: SourceSpan(
            start: spanStart + boolHit.localStart,
            end: spanStart + boolHit.localEnd,
            rawText: boolHit.rawToken,
          ),
          strategy: strategy,
        );

      case TemplateFieldType.select:
        final selHit = _extractSelect(field, rawText);
        if (selHit == null) return null;
        return FieldSuggestion(
          fieldKey: field.key,
          fieldType: field.type,
          value: selHit.value,
          confidence: math.min(0.95, baseConfidence),
          sourceSpan: SourceSpan(
            start: spanStart + selHit.localStart,
            end: spanStart + selHit.localEnd,
            rawText: selHit.rawToken,
          ),
          strategy: strategy,
        );

      case TemplateFieldType.multiselect:
        final multiHit = _extractMultiselect(field, rawText);
        if (multiHit == null || multiHit.values.isEmpty) return null;
        return FieldSuggestion(
          fieldKey: field.key,
          fieldType: field.type,
          value: multiHit.values,
          confidence: math.min(0.93, baseConfidence),
          sourceSpan: SourceSpan(
            start: spanStart + multiHit.localStart,
            end: spanStart + multiHit.localEnd,
            rawText: multiHit.rawToken,
          ),
          strategy: strategy,
        );
    }
  }

  static FieldSuggestion? _fallbackNumber(
    TemplateFieldSpec field,
    String text,
    List<_LineSlice> lines,
    List<_FieldKeyword> keywords,
  ) {
    final normKey = normalize(field.key);

    // Caso especial TA sistólica / diastólica (`TA 145/90 mmHg`, `PA: 130/80`)
    if (normKey.contains('sistolica') || normKey.contains('diastolica')) {
      final m = _bpRe.firstMatch(text);
      if (m != null) {
        final rawNum = normKey.contains('sistolica') ? m.group(1)! : m.group(2)!;
        final val = int.tryParse(rawNum);
        if (val != null && _inRange(field, val.toDouble())) {
          return FieldSuggestion(
            fieldKey: field.key,
            fieldType: field.type,
            value: val,
            confidence: 0.90,
            sourceSpan: SourceSpan(
              start: m.start,
              end: m.end,
              rawText: m.group(0)!.trim(),
            ),
            strategy: 'bp_pattern',
          );
        }
      }
    }

    // Buscar cualquier línea que mencione un keyword del campo y contenga un número válido.
    for (final line in lines) {
      final normLine = normalize(line.raw);
      for (final kw in keywords) {
        final idx = normLine.indexOf(kw.norm);
        if (idx < 0) continue;
        final rawOffset = _findRawOffsetAtNormalizedIndex(line.raw, idx + kw.norm.length);
        final after = rawOffset < line.raw.length
            ? line.raw.substring(rawOffset)
            : line.raw;
        final hit = _extractNumberFromSegment(field, after);
        if (hit != null) {
          return FieldSuggestion(
            fieldKey: field.key,
            fieldType: field.type,
            value: hit.value,
            confidence: hit.unitMatched ? 0.84 : 0.76,
            sourceSpan: SourceSpan(
              start: line.start + rawOffset + hit.localStart,
              end: line.start + rawOffset + hit.localEnd,
              rawText: hit.rawToken,
            ),
            strategy: 'inline_keyword_number',
          );
        }
      }
    }

    // Último recurso: unidad explícita única (ej. `mmHg`) cuando no hubo etiqueta.
    if (field.unit != null && field.unit!.trim().isNotEmpty) {
      final unitEscaped = RegExp.escape(field.unit!.trim());
      final unitRe = RegExp(
        r'(\d+(?:[.,]\d+)?)\s*' + unitEscaped,
        caseSensitive: false,
      );
      final m = unitRe.firstMatch(text);
      if (m != null) {
        final parsed = _parsePreservingDigits(field, m.group(1)!);
        if (parsed != null && _inRange(field, parsed.toDouble())) {
          return FieldSuggestion(
            fieldKey: field.key,
            fieldType: field.type,
            value: parsed,
            confidence: 0.64,
            sourceSpan: SourceSpan(
              start: m.start,
              end: m.end,
              rawText: m.group(0)!,
            ),
            strategy: 'unit_only_fallback',
          );
        }
      }
    }
    return null;
  }

  static FieldSuggestion? _fallbackDate(
    TemplateFieldSpec field,
    String text,
    List<_LineSlice> lines,
  ) {
    // Priorizar líneas que contengan "fecha" o "inicio".
    for (final line in lines) {
      final normLine = normalize(line.raw);
      if (normLine.contains('fecha') || normLine.contains('inicio')) {
        final hit = _extractDate(line.raw);
        if (hit != null) {
          return FieldSuggestion(
            fieldKey: field.key,
            fieldType: field.type,
            value: hit.isoDate,
            confidence: 0.86,
            sourceSpan: SourceSpan(
              start: line.start + hit.localStart,
              end: line.start + hit.localEnd,
              rawText: hit.rawToken,
            ),
            strategy: 'date_keyword_line',
          );
        }
      }
    }

    final hit = _extractDate(text);
    if (hit == null) return null;
    return FieldSuggestion(
      fieldKey: field.key,
      fieldType: field.type,
      value: hit.isoDate,
      confidence: 0.65,
      sourceSpan: SourceSpan(
        start: hit.localStart,
        end: hit.localEnd,
        rawText: hit.rawToken,
      ),
      strategy: 'date_pattern_fallback',
    );
  }

  static FieldSuggestion? _fallbackBoolean(
    TemplateFieldSpec field,
    String text,
  ) {
    final hit = _extractBoolean(field, text);
    if (hit == null) return null;
    return FieldSuggestion(
      fieldKey: field.key,
      fieldType: field.type,
      value: hit.value,
      confidence: hit.confidence,
      sourceSpan: SourceSpan(
        start: hit.localStart,
        end: hit.localEnd,
        rawText: hit.rawToken,
      ),
      strategy: hit.strategy,
    );
  }

  static FieldSuggestion? _fallbackSelect(
    TemplateFieldSpec field,
    String text,
  ) {
    final hit = _extractSelect(field, text);
    if (hit == null) return null;
    return FieldSuggestion(
      fieldKey: field.key,
      fieldType: field.type,
      value: hit.value,
      confidence: 0.78,
      sourceSpan: SourceSpan(
        start: hit.localStart,
        end: hit.localEnd,
        rawText: hit.rawToken,
      ),
      strategy: 'option_match',
    );
  }

  static FieldSuggestion? _fallbackMultiselect(
    TemplateFieldSpec field,
    String text,
  ) {
    final hit = _extractMultiselect(field, text);
    if (hit == null || hit.values.isEmpty) return null;
    return FieldSuggestion(
      fieldKey: field.key,
      fieldType: field.type,
      value: hit.values,
      confidence: 0.80,
      sourceSpan: SourceSpan(
        start: hit.localStart,
        end: hit.localEnd,
        rawText: hit.rawToken,
      ),
      strategy: 'multiselect_option_match',
    );
  }

  static FieldSuggestion? _fallbackInlineCue(
    TemplateFieldSpec field,
    List<_LineSlice> lines,
    List<_FieldKeyword> keywords,
  ) {
    for (final line in lines) {
      final normLine = normalize(line.raw);
      for (final kw in keywords) {
        if (kw.norm.length < 5) continue;
        final idx = normLine.indexOf(kw.norm);
        if (idx >= 0) {
          final value = line.raw.trim();
          if (value.isEmpty) continue;
          return FieldSuggestion(
            fieldKey: field.key,
            fieldType: field.type,
            value: value,
            confidence: 0.64,
            sourceSpan: SourceSpan(
              start: line.start,
              end: line.end,
              rawText: value,
            ),
            strategy: 'inline_hint_fallback',
          );
        }
      }
    }
    return null;
  }

  static _NumberHit? _extractNumberFromSegment(
    TemplateFieldSpec field,
    String segment,
  ) {
    final normKey = normalize(field.key);
    if (normKey.contains('sistolica') || normKey.contains('diastolica')) {
      final bpSimple = RegExp(r'\b(\d{2,3})\s*/\s*(\d{2,3})\b').firstMatch(segment);
      if (bpSimple != null) {
        final rawNum = normKey.contains('sistolica')
            ? bpSimple.group(1)!
            : bpSimple.group(2)!;
        final val = int.tryParse(rawNum);
        if (val != null && _inRange(field, val.toDouble())) {
          return _NumberHit(
            value: val,
            localStart: bpSimple.start,
            localEnd: bpSimple.end,
            rawToken: bpSimple.group(0)!,
            unitMatched: segment.toLowerCase().contains('mmhg'),
          );
        }
      }
    }

    final normUnit = field.unit == null ? null : normalize(field.unit!);
    for (final m in _numberRe.allMatches(segment)) {
      final rawToken = m.group(1)!;
      var parsed = _parsePreservingDigits(field, rawToken);
      if (parsed == null) continue;
      final after = segment.substring(m.end, math.min(segment.length, m.end + 16));
      final normAfter = normalize(after);
      if (!_inRange(field, parsed.toDouble())) {
        // Conversión segura de /mm3 a x10^3/uL (p. ej. 12800 /mm3 -> 12.8, 245000 /mm3 -> 245)
        if (normUnit != null &&
            normUnit.contains('10') &&
            parsed >= 1000 &&
            (normAfter.contains('mm3') || normAfter.contains('ul'))) {
          final scaled = parsed / 1000;
          if (_inRange(field, scaled)) {
            parsed = scaled == scaled.roundToDouble() ? scaled.round() : scaled;
          } else {
            continue;
          }
        } else {
          continue;
        }
      }

      final unitMatched =
          normUnit != null && normUnit.isNotEmpty && normAfter.contains(normUnit);

      return _NumberHit(
        value: parsed,
        localStart: m.start,
        localEnd: m.end,
        rawToken: rawToken,
        unitMatched: unitMatched,
      );
    }
    return null;
  }

  /// Normaliza formato numérico sin mutar ningún dígito (`12,5` -> `12.5`;
  /// `7.800` -> `7800` cuando el campo opera en miles, ej. leucocitos/plaquetas).
  static num? _parsePreservingDigits(TemplateFieldSpec field, String rawToken) {
    final trimmed = rawToken.trim();
    if (trimmed.isEmpty) return null;

    // Patrón de separador de miles (ej. `7.800` o `245.000` en reportes latam)
    if (RegExp(r'^\d{1,3}(?:\.\d{3})+$').hasMatch(trimmed)) {
      final asThousands = int.tryParse(trimmed.replaceAll('.', ''));
      final asDecimal = double.tryParse(trimmed);
      final preferThousands = _countContext(field);
      if (asThousands != null &&
          _inRange(field, asThousands.toDouble()) &&
          (preferThousands ||
              asDecimal == null ||
              !_inRange(field, asDecimal))) {
        return asThousands;
      }
    }

    final normalized = trimmed.replaceAll(',', '.');
    if (normalized.contains('.')) {
      return double.tryParse(normalized);
    }
    return int.tryParse(normalized);
  }

  /// Campos de conteo (leucocitos, plaquetas, células) usan el punto como
  /// separador de miles en reportes latinos.
  static bool _countContext(TemplateFieldSpec field) {
    final key = normalize('${field.key} ${field.label}');
    final unit = normalize(field.unit ?? '');
    return RegExp(
      r'(leucocitos|plaquetas|eritrocitos|globulos|celulas|conteo|recuento)',
    ).hasMatch(key) ||
        unit.contains('/mm3') ||
        unit.contains('/ul') ||
        unit.contains('/µl') ||
        unit.contains('x10') ||
        unit.contains('cel');
  }

  static bool _inRange(TemplateFieldSpec field, double value) {
    if (field.min != null && value < field.min!) return false;
    if (field.max != null && value > field.max!) return false;
    return true;
  }

  static _DateHit? _extractDate(String text) {
    final iso = _isoDateRe.firstMatch(text);
    if (iso != null) {
      final y = int.parse(iso.group(1)!);
      final mo = int.parse(iso.group(2)!);
      final d = int.parse(iso.group(3)!);
      if (_validDate(y, mo, d)) {
        return _DateHit(
          isoDate: _formatIso(y, mo, d),
          localStart: iso.start,
          localEnd: iso.end,
          rawToken: iso.group(0)!,
        );
      }
    }

    final dmy = _dmyDateRe.firstMatch(text);
    if (dmy != null) {
      final d = int.parse(dmy.group(1)!);
      final mo = int.parse(dmy.group(2)!);
      var y = int.parse(dmy.group(3)!);
      if (y < 100) y += 2000;
      if (_validDate(y, mo, d)) {
        return _DateHit(
          isoDate: _formatIso(y, mo, d),
          localStart: dmy.start,
          localEnd: dmy.end,
          rawToken: dmy.group(0)!,
        );
      }
    }

    final txt = _textDateRe.firstMatch(text);
    if (txt != null) {
      final d = int.parse(txt.group(1)!);
      final mo = _spanishMonths[normalize(txt.group(2)!)];
      final y = int.parse(txt.group(3)!);
      if (mo != null && _validDate(y, mo, d)) {
        return _DateHit(
          isoDate: _formatIso(y, mo, d),
          localStart: txt.start,
          localEnd: txt.end,
          rawToken: txt.group(0)!,
        );
      }
    }

    return null;
  }

  static bool _validDate(int year, int month, int day) {
    if (year < 1900 || year > 2100) return false;
    if (month < 1 || month > 12) return false;
    if (day < 1 || day > 31) return false;
    final dt = DateTime.utc(year, month, day);
    return dt.year == year && dt.month == month && dt.day == day;
  }

  static String _formatIso(int y, int m, int d) =>
      '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';

  static _BoolHit? _extractBoolean(TemplateFieldSpec field, String text) {
    final normKey = normalize(field.key);
    final normLabel = normalize(field.label);
    final normText = normalize(text);

    // Respuestas directas tipo `Sí` / `No` cuando ya estamos en el valor de una etiqueta
    if (normText.length <= 24) {
      final noM = _boolNoRe.firstMatch(normText);
      if (noM != null) {
        return _BoolHit(
          value: false,
          confidence: 0.92,
          localStart: 0,
          localEnd: text.length,
          rawToken: text.trim(),
          strategy: 'explicit_boolean',
        );
      }
      final yesM = _boolYesRe.firstMatch(normText);
      if (yesM != null) {
        return _BoolHit(
          value: true,
          confidence: 0.92,
          localStart: 0,
          localEnd: text.length,
          rawToken: text.trim(),
          strategy: 'explicit_boolean',
        );
      }
    }

    // Heurística clínica específica para fiebre / temperatura
    if (normKey.contains('fiebre') || normLabel.contains('fiebre')) {
      final neg = _feverNegativeRe.firstMatch(normText);
      if (neg != null) {
        return _BoolHit(
          value: false,
          confidence: 0.90,
          localStart: neg.start,
          localEnd: neg.end,
          rawToken: _safeSubstring(text, neg.start, neg.end),
          strategy: 'clinical_boolean_negation',
        );
      }
      final pos = _feverPositiveRe.firstMatch(normText);
      if (pos != null) {
        return _BoolHit(
          value: true,
          confidence: 0.88,
          localStart: pos.start,
          localEnd: pos.end,
          rawToken: _safeSubstring(text, pos.start, pos.end),
          strategy: 'clinical_boolean_positive',
        );
      }
      final temp = _tempValueRe.firstMatch(text);
      if (temp != null) {
        final whole = int.parse(temp.group(1)!);
        final dec = temp.group(2) != null ? int.parse(temp.group(2)!) : 0;
        final t = whole + dec / 10.0;
        return _BoolHit(
          value: t >= 38.0,
          confidence: 0.82,
          localStart: temp.start,
          localEnd: temp.end,
          rawToken: temp.group(0)!,
          strategy: 'temperature_threshold',
        );
      }
    }

    return null;
  }

  static _SelectHit? _extractSelect(TemplateFieldSpec field, String text) {
    final normText = normalize(text);
    _SelectHit? best;
    var bestLen = 0;

    for (final opt in field.options) {
      final candidates = <String>[opt.label, opt.value, ...opt.synonyms];
      for (final cand in candidates) {
        final normCand = normalize(cand);
        if (normCand.length < 3) continue;
        final re = RegExp('(?<![a-z0-9])${RegExp.escape(normCand)}(?![a-z0-9])');
        for (final m in re.allMatches(normText)) {
          if (_isNegated(normText, m.start)) continue;
          if (normCand.length > bestLen) {
            bestLen = normCand.length;
            best = _SelectHit(
              value: opt.value,
              localStart: m.start,
              localEnd: m.end,
              rawToken: _safeSubstring(text, m.start, m.end),
            );
          }
        }
      }
    }
    if (best != null) return best;

    // Fallback por coincidencia de todas las palabras clave de candidatos compuestos
    // (p. ej. "evolución favorable" coincide con "evolución clínica favorable").
    for (final opt in field.options) {
      final candidates = <String>[opt.label, ...opt.synonyms];
      for (final cand in candidates) {
        final tokens = normalize(cand)
            .split(RegExp(r'\s+'))
            .where((t) => t.length >= 4)
            .toList();
        if (tokens.length < 2) continue;
        final allPresent = tokens.every(
          (t) => RegExp('(?<![a-z0-9])${RegExp.escape(t)}(?![a-z0-9])')
              .hasMatch(normText),
        );
        if (allPresent && !_isNegated(normText, 0)) {
          return _SelectHit(
            value: opt.value,
            localStart: 0,
            localEnd: text.length,
            rawToken: text.trim(),
          );
        }
      }
    }
    return null;
  }

  static _MultiselectHit? _extractMultiselect(
    TemplateFieldSpec field,
    String text,
  ) {
    final normText = normalize(text);
    final matchedValues = <String>[];
    var minStart = text.length;
    var maxEnd = 0;

    for (final opt in field.options) {
      final candidates = <String>[opt.label, opt.value, ...opt.synonyms];
      var foundPositive = false;
      for (final cand in candidates) {
        final normCand = normalize(cand);
        if (normCand.length < 3) continue;
        final re = RegExp('(?<![a-z0-9])${RegExp.escape(normCand)}(?![a-z0-9])');
        for (final m in re.allMatches(normText)) {
          if (_isNegated(normText, m.start)) continue;
          foundPositive = true;
          minStart = math.min(minStart, m.start);
          maxEnd = math.max(maxEnd, m.end);
          break;
        }
        if (foundPositive) break;
      }
      if (foundPositive && !matchedValues.contains(opt.value)) {
        matchedValues.add(opt.value);
      }
    }

    if (matchedValues.isEmpty) return null;
    final safeStart = math.min(minStart, text.length);
    final safeEnd = math.min(math.max(maxEnd, safeStart), text.length);
    return _MultiselectHit(
      values: matchedValues,
      localStart: safeStart,
      localEnd: safeEnd,
      rawToken: _safeSubstring(text, safeStart, safeEnd),
    );
  }

  /// Determina si una mención en [matchStart] está bajo el alcance de una
  /// negación clínica dentro de la misma cláusula (incluyendo `sin A ni B`).
  static bool _isNegated(String normText, int matchStart) {
    final windowStart = math.max(0, matchStart - 45);
    var prefix = normText.substring(windowStart, matchStart);
    // Cortar en puntuación fuerte o saltos de línea que cierran la cláusula previa.
    final lastBoundary = prefix.lastIndexOf(RegExp(r'[.;:\n]'));
    if (lastBoundary >= 0) {
      prefix = prefix.substring(lastBoundary + 1);
    }
    // Si aparece una conjunción adversativa (`pero`, `aunque`, `con`), la negación previa no aplica.
    final positiveReset = prefix.lastIndexOf(RegExp(r'\b(?:pero|aunque|con|presenta|refiere)\b'));
    final negMatches = _negationRe.allMatches(prefix).toList(growable: false);
    if (negMatches.isEmpty) return false;
    final lastNegEnd = negMatches.last.end;
    if (positiveReset > lastNegEnd) return false;

    final between = prefix.substring(lastNegEnd).trim();
    if (between.isEmpty) return true;
    // Permitir listas negadas cortas: `sin disnea, cefalea ni ...`
    final words = between.split(RegExp(r'[\s,]+')).where((w) => w.isNotEmpty).length;
    return words <= 4;
  }

  static bool _looksLikeGenericHeader(String trimmedLine) {
    final colon = trimmedLine.indexOf(':');
    if (colon <= 0 || colon > 32) return false;
    final left = trimmedLine.substring(0, colon).trim();
    return left.split(RegExp(r'\s+')).length <= 4;
  }

  static bool _startsWithToken(String normLine, String normPrefix) {
    if (!normLine.startsWith(normPrefix)) return false;
    if (normLine.length == normPrefix.length) return true;
    final next = normLine.codeUnitAt(normPrefix.length);
    final isAlphaNum = (next >= 97 && next <= 122) || (next >= 48 && next <= 57);
    return !isAlphaNum;
  }

  static int? _findRawOffsetAfterPrefix(String rawLine, String normPrefix) {
    final buf = StringBuffer();
    for (var i = 0; i < rawLine.length; i++) {
      final ch = normalizeChar(rawLine[i]);
      if (ch.isNotEmpty) {
        if (ch == ' ') {
          final current = buf.toString();
          if (current.isNotEmpty && !current.endsWith(' ')) {
            buf.write(' ');
          }
        } else {
          buf.write(ch);
        }
      }
      if (buf.toString().trim() == normPrefix) {
        var next = i + 1;
        while (next < rawLine.length &&
            (rawLine[next] == ':' || rawLine[next] == '-' || rawLine[next] == ' ')) {
          next++;
        }
        return next;
      }
    }
    return null;
  }

  static int _findRawOffsetAtNormalizedIndex(String rawLine, int normTarget) {
    var normCount = 0;
    var prevSpace = true;
    for (var i = 0; i < rawLine.length; i++) {
      final ch = normalizeChar(rawLine[i]);
      if (ch == ' ') {
        if (!prevSpace) {
          normCount++;
          prevSpace = true;
        }
      } else if (ch.isNotEmpty) {
        normCount++;
        prevSpace = false;
      }
      if (normCount >= normTarget) {
        return i + 1;
      }
    }
    return rawLine.length;
  }

  static String _safeSubstring(String s, int start, int end) {
    final a = start.clamp(0, s.length);
    final b = end.clamp(a, s.length);
    return s.substring(a, b).trim();
  }

  static List<_LineSlice> _splitLinesWithOffsets(String text) {
    final out = <_LineSlice>[];
    var start = 0;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 10) {
        var end = i;
        if (end > start && text.codeUnitAt(end - 1) == 13) {
          end--;
        }
        out.add(_LineSlice(raw: text.substring(start, end), start: start, end: end));
        start = i + 1;
      }
    }
    if (start <= text.length) {
      out.add(_LineSlice(raw: text.substring(start), start: start, end: text.length));
    }
    return out;
  }

  /// Normaliza una cadena para matching tolerante a tildes, mayúsculas y espacios.
  static String normalize(String input) {
    final buf = StringBuffer();
    var lastWasSpace = true;
    for (final rune in input.toLowerCase().runes) {
      final mapped = normalizeChar(String.fromCharCode(rune));
      if (mapped == ' ') {
        if (!lastWasSpace) {
          buf.write(' ');
          lastWasSpace = true;
        }
      } else if (mapped.isNotEmpty) {
        buf.write(mapped);
        lastWasSpace = false;
      }
    }
    return buf.toString().trim();
  }

  /// Normaliza un carácter individual (conservando letras ASCII, dígitos y separadores).
  static String normalizeChar(String ch) {
    switch (ch.toLowerCase()) {
      case 'á':
      case 'à':
      case 'ä':
      case 'â':
        return 'a';
      case 'é':
      case 'è':
      case 'ë':
      case 'ê':
        return 'e';
      case 'í':
      case 'ì':
      case 'ï':
      case 'î':
        return 'i';
      case 'ó':
      case 'ò':
      case 'ö':
      case 'ô':
        return 'o';
      case 'ú':
      case 'ù':
      case 'ü':
      case 'û':
        return 'u';
      case 'ñ':
        return 'n';
      case '\t':
      case '\r':
      case '\n':
      case ' ':
        return ' ';
      default:
        return ch.toLowerCase();
    }
  }
}

/// Plantillas de referencia embebidas para el spike on-device y pruebas.
class SpikeTemplates {
  const SpikeTemplates._();

  static const TemplateSpec soap = TemplateSpec(
    id: '01950f3a-0000-7000-8000-000000000001',
    title: 'Nota SOAP',
    sections: {
      's': 'Subjetivo',
      'o': 'Objetivo',
      'a': 'Análisis',
      'p': 'Plan',
    },
    fields: [
      TemplateFieldSpec(
        key: 'motivo_consulta',
        label: 'Motivo de consulta',
        sectionKey: 's',
        type: TemplateFieldType.text,
        aiHints: ['motivo', 'consulta por'],
      ),
      TemplateFieldSpec(
        key: 'enfermedad_actual',
        label: 'Enfermedad actual',
        sectionKey: 's',
        type: TemplateFieldType.multiline,
        aiHints: ['refiere', 'inicia hace', 'evolución'],
      ),
      TemplateFieldSpec(
        key: 'ta_sistolica',
        label: 'TA Sistólica',
        sectionKey: 'o',
        type: TemplateFieldType.number,
        unit: 'mmHg',
        min: 40,
        max: 300,
      ),
      TemplateFieldSpec(
        key: 'fiebre',
        label: 'Presenta fiebre',
        sectionKey: 'o',
        type: TemplateFieldType.boolean,
      ),
      TemplateFieldSpec(
        key: 'sintomas_asociados',
        label: 'Síntomas asociados',
        sectionKey: 'o',
        type: TemplateFieldType.multiselect,
        options: [
          FieldOptionSpec(value: 'cefalea', label: 'Cefalea'),
          FieldOptionSpec(value: 'disnea', label: 'Disnea'),
          FieldOptionSpec(value: 'nauseas', label: 'Náuseas'),
          FieldOptionSpec(value: 'astenia', label: 'Astenia'),
        ],
      ),
      TemplateFieldSpec(
        key: 'fecha_inicio',
        label: 'Fecha de inicio de síntomas',
        sectionKey: 's',
        type: TemplateFieldType.date,
      ),
      TemplateFieldSpec(
        key: 'impresion_diagnostica',
        label: 'Impresión diagnóstica',
        sectionKey: 'a',
        type: TemplateFieldType.multiline,
      ),
      TemplateFieldSpec(
        key: 'conducta',
        label: 'Conducta',
        sectionKey: 'p',
        type: TemplateFieldType.select,
        options: [
          FieldOptionSpec(
            value: 'ambulatorio',
            label: 'Manejo ambulatorio',
            synonyms: ['ambulatorio', 'egreso'],
          ),
          FieldOptionSpec(
            value: 'observacion',
            label: 'Observación',
            synonyms: ['sala de observacion'],
          ),
          FieldOptionSpec(
            value: 'hospitalizacion',
            label: 'Hospitalización',
            synonyms: ['ingreso', 'hospitalizar'],
          ),
        ],
      ),
    ],
  );

  static const TemplateSpec evolucion = TemplateSpec(
    id: '01950f3a-0000-7000-8000-000000000002',
    title: 'Nota de Evolución',
    sections: {
      'estado': 'Estado actual',
      'plan': 'Ajustes y plan',
    },
    fields: [
      TemplateFieldSpec(
        key: 'evolucion_general',
        label: 'Evolución general',
        sectionKey: 'estado',
        type: TemplateFieldType.select,
        options: [
          FieldOptionSpec(value: 'favorable', label: 'Favorable'),
          FieldOptionSpec(value: 'estacionaria', label: 'Estacionaria'),
          FieldOptionSpec(value: 'torpida', label: 'Tórpida'),
        ],
      ),
      TemplateFieldSpec(
        key: 'hallazgos',
        label: 'Hallazgos relevantes',
        sectionKey: 'estado',
        type: TemplateFieldType.multiline,
      ),
      TemplateFieldSpec(
        key: 'indicaciones',
        label: 'Indicaciones y pendientes',
        sectionKey: 'plan',
        type: TemplateFieldType.multiline,
      ),
    ],
  );

  static const TemplateSpec laboratorio = TemplateSpec(
    id: 'spike-lab-panel-v1',
    title: 'Panel de Laboratorio',
    fields: [
      TemplateFieldSpec(
        key: 'fecha',
        label: 'Fecha',
        type: TemplateFieldType.date,
      ),
      TemplateFieldSpec(
        key: 'hemoglobina',
        label: 'Hemoglobina',
        type: TemplateFieldType.number,
        unit: 'g/dL',
        min: 3,
        max: 25,
        aiHints: ['hb'],
      ),
      TemplateFieldSpec(
        key: 'hematocrito',
        label: 'Hematocrito',
        type: TemplateFieldType.number,
        unit: '%',
        min: 10,
        max: 70,
        aiHints: ['hto', 'hct'],
      ),
      TemplateFieldSpec(
        key: 'leucocitos',
        label: 'Leucocitos',
        type: TemplateFieldType.number,
        unit: '/mm3',
        min: 500,
        max: 100000,
        aiHints: ['globulos blancos', 'wbc'],
      ),
      TemplateFieldSpec(
        key: 'plaquetas',
        label: 'Plaquetas',
        type: TemplateFieldType.number,
        unit: '/mm3',
        min: 10000,
        max: 1500000,
      ),
      TemplateFieldSpec(
        key: 'glicemia',
        label: 'Glicemia en ayunas',
        type: TemplateFieldType.number,
        unit: 'mg/dL',
        min: 20,
        max: 900,
        aiHints: ['glicemia', 'glucemia', 'glucosa'],
      ),
      TemplateFieldSpec(
        key: 'creatinina',
        label: 'Creatinina',
        type: TemplateFieldType.number,
        unit: 'mg/dL',
        min: 0.1,
        max: 30,
      ),
      TemplateFieldSpec(
        key: 'urea',
        label: 'Urea',
        type: TemplateFieldType.number,
        unit: 'mg/dL',
        min: 2,
        max: 400,
      ),
      TemplateFieldSpec(
        key: 'sodio',
        label: 'Sodio',
        type: TemplateFieldType.number,
        unit: 'mEq/L',
        min: 100,
        max: 180,
      ),
      TemplateFieldSpec(
        key: 'potasio',
        label: 'Potasio',
        type: TemplateFieldType.number,
        unit: 'mEq/L',
        min: 1.5,
        max: 10,
      ),
      TemplateFieldSpec(
        key: 'cloro',
        label: 'Cloro',
        type: TemplateFieldType.number,
        unit: 'mEq/L',
        min: 60,
        max: 140,
      ),
      TemplateFieldSpec(
        key: 'hba1c',
        label: 'HbA1c',
        type: TemplateFieldType.number,
        unit: '%',
        min: 3,
        max: 20,
      ),
      TemplateFieldSpec(
        key: 'tsh',
        label: 'TSH',
        type: TemplateFieldType.number,
        unit: 'mUI/L',
        min: 0.01,
        max: 100,
      ),
      TemplateFieldSpec(
        key: 'pcr',
        label: 'PCR',
        type: TemplateFieldType.number,
        unit: 'mg/L',
        min: 0,
        max: 500,
      ),
      TemplateFieldSpec(
        key: 'trigliceridos',
        label: 'Triglicéridos',
        type: TemplateFieldType.number,
        unit: 'mg/dL',
        min: 20,
        max: 3000,
      ),
      TemplateFieldSpec(
        key: 'bilirrubina_total',
        label: 'Bilirrubina total',
        type: TemplateFieldType.number,
        unit: 'mg/dL',
        min: 0.05,
        max: 40,
      ),
    ],
  );

  static const List<TemplateSpec> all = [soap, evolucion, laboratorio];
}

class _LineSlice {
  const _LineSlice({
    required this.raw,
    required this.start,
    required this.end,
  });

  final String raw;
  final int start;
  final int end;
}

class _FieldKeyword {
  const _FieldKeyword({
    required this.norm,
    required this.confidence,
    required this.strategy,
  });

  final String norm;
  final double confidence;
  final String strategy;
}

class _HeaderHit {
  const _HeaderHit({
    required this.field,
    required this.valueStartInLine,
    required this.baseConfidence,
    required this.strategy,
  });

  final TemplateFieldSpec field;
  final int valueStartInLine;
  final double baseConfidence;
  final String strategy;
}

class _NumberHit {
  const _NumberHit({
    required this.value,
    required this.localStart,
    required this.localEnd,
    required this.rawToken,
    required this.unitMatched,
  });

  final num value;
  final int localStart;
  final int localEnd;
  final String rawToken;
  final bool unitMatched;
}

class _DateHit {
  const _DateHit({
    required this.isoDate,
    required this.localStart,
    required this.localEnd,
    required this.rawToken,
  });

  final String isoDate;
  final int localStart;
  final int localEnd;
  final String rawToken;
}

class _BoolHit {
  const _BoolHit({
    required this.value,
    required this.confidence,
    required this.localStart,
    required this.localEnd,
    required this.rawToken,
    required this.strategy,
  });

  final bool value;
  final double confidence;
  final int localStart;
  final int localEnd;
  final String rawToken;
  final String strategy;
}

class _SelectHit {
  const _SelectHit({
    required this.value,
    required this.localStart,
    required this.localEnd,
    required this.rawToken,
  });

  final String value;
  final int localStart;
  final int localEnd;
  final String rawToken;
}

class _MultiselectHit {
  const _MultiselectHit({
    required this.values,
    required this.localStart,
    required this.localEnd,
    required this.rawToken,
  });

  final List<String> values;
  final int localStart;
  final int localEnd;
  final String rawToken;
}
