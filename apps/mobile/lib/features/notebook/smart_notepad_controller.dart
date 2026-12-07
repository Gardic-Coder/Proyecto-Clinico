import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../ai/field_mapping.dart';
import '../../ai/heuristic_field_mapper.dart';
import '../../ai/rag/offline_rag_engine.dart';
import '../../platform/export/pdf_exporter.dart';
import '../../storage/uuid_v7.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/section_definition.dart';
import '../../templates/models/template_models.dart';

/// Resaltador disponible en la barra superior del bloc de notas.
class NotepadHighlighter {
  const NotepadHighlighter({
    required this.fieldKey,
    required this.label,
    required this.color,
    this.sectionKey,
    this.isCustom = false,
    this.anchors = const [],
  });

  final String fieldKey;
  final String label;
  final Color color;
  final String? sectionKey;
  final bool isCustom;
  final List<String> anchors;
}

/// Rango `[start, end)` del texto asignado a un campo de la plantilla.
class HighlightSpan {
  const HighlightSpan({
    required this.start,
    required this.end,
    required this.fieldKey,
    this.isManual = false,
    this.confidence = 1.0,
    this.source = NoteFragmentSource.manual,
  });

  final int start;
  final int end;
  final String fieldKey;
  final bool isManual;
  final double confidence;
  final NoteFragmentSource source;

  HighlightSpan copyWith({
    int? start,
    int? end,
    String? fieldKey,
    bool? isManual,
    double? confidence,
    NoteFragmentSource? source,
  }) {
    return HighlightSpan(
      start: start ?? this.start,
      end: end ?? this.end,
      fieldKey: fieldKey ?? this.fieldKey,
      isManual: isManual ?? this.isManual,
      confidence: confidence ?? this.confidence,
      source: source ?? this.source,
    );
  }
}

/// Rango `[start, end)` subrayado en azul (estilo Word) con sugerencias CIE-10.
class Cie10UnderlineSpan {
  const Cie10UnderlineSpan({
    required this.start,
    required this.end,
    required this.rawTerm,
    required this.suggestions,
  });

  final int start;
  final int end;
  final String rawTerm;
  final List<Cie10Suggestion> suggestions;

  Cie10UnderlineSpan copyWith({int? start, int? end}) {
    return Cie10UnderlineSpan(
      start: start ?? this.start,
      end: end ?? this.end,
      rawTerm: rawTerm,
      suggestions: suggestions,
    );
  }
}

/// Controlador de edición libre para el bloc de notas inteligente:
/// - Renderiza resaltados por color de campo y subrayado azul CIE-10 en vivo.
/// - Permite ocultar/mostrar resaltados sin alterar el texto.
/// - Sincroniza offsets cuando el usuario escribe o reemplaza texto.
/// - Ejecuta mapeo automático (Lite heurístico o Pro `e5-small` + anclas propias).
class SmartNotepadController extends TextEditingController {
  SmartNotepadController({
    required this.template,
    String initialText = '',
    List<HighlightSpan> initialSpans = const [],
  })  : _spans = List<HighlightSpan>.from(initialSpans),
        super(text: initialText) {
    _previousText = initialText;
    _initHighlightersFromTemplate();
  }

  /// Paleta clínica legible en claro y oscuro para los resaltadores.
  static const List<Color> palette = [
    Color(0xFF0F62FE), // Azul clínico
    Color(0xFF0E8A5F), // Verde esmeralda
    Color(0xFFD97706), // Ámbar
    Color(0xFF7C3AED), // Violeta
    Color(0xFFDB2777), // Magenta
    Color(0xFF0891B2), // Cian
    Color(0xFFDC2626), // Rojo alerta
    Color(0xFF4F46E5), // Índigo
    Color(0xFF65A30D), // Lima
    Color(0xFFEA580C), // Naranja
  ];

  TemplateVersion template;
  final List<NotepadHighlighter> _highlighters = [];
  List<HighlightSpan> _spans = [];
  List<Cie10UnderlineSpan> _cie10Spans = [];
  String _previousText = '';
  bool _showHighlights = true;
  bool _analyzing = false;
  bool _scanningCie10 = false;
  String? _activeFieldKey;
  String? _lastBackendId;

  List<NotepadHighlighter> get highlighters =>
      List.unmodifiable(_highlighters);
  List<HighlightSpan> get spans => List.unmodifiable(_spans);
  List<Cie10UnderlineSpan> get cie10Spans => List.unmodifiable(_cie10Spans);
  bool get showHighlights => _showHighlights;
  bool get analyzing => _analyzing;
  bool get scanningCie10 => _scanningCie10;
  String? get activeFieldKey => _activeFieldKey;
  String? get lastBackendId => _lastBackendId;

  void _initHighlightersFromTemplate() {
    _highlighters.clear();
    final fields = template.orderedFields;
    for (var i = 0; i < fields.length; i++) {
      final f = fields[i];
      _highlighters.add(
        NotepadHighlighter(
          fieldKey: f.key,
          label: f.label,
          color: palette[i % palette.length],
          sectionKey: f.sectionKey,
          anchors: f.aiHints,
        ),
      );
    }
    if (_highlighters.isNotEmpty) {
      _activeFieldKey = _highlighters.first.fieldKey;
    }
  }

  /// Cambia la plantilla activa de la libreta, reconstruye los resaltadores
  /// y vuelve a mapear automáticamente todo el texto con el backend actual.
  Future<void> switchTemplate(
    TemplateVersion nextTemplate, {
    required FieldMapBackend backend,
  }) async {
    if (template.id == nextTemplate.id &&
        template.templateId == nextTemplate.templateId) {
      return;
    }
    final customHighlighters =
        _highlighters.where((h) => h.isCustom).toList(growable: false);
    template = nextTemplate;
    _initHighlightersFromTemplate();
    for (final custom in customHighlighters) {
      if (highlighterFor(custom.fieldKey) == null) {
        _highlighters.add(custom);
      }
    }
    _spans = const [];
    notifyListeners();
    if (text.trim().isNotEmpty) {
      await runAutoMap(backend: backend);
    }
  }

  NotepadHighlighter? highlighterFor(String fieldKey) {
    for (final h in _highlighters) {
      if (h.fieldKey == fieldKey) return h;
    }
    return null;
  }

  List<Color> availableColorsForNewHighlighter() {
    final used = {for (final h in _highlighters) h.color.toARGB32()};
    final unused = [
      for (final c in palette)
        if (!used.contains(c.toARGB32())) c,
    ];
    return unused.isNotEmpty ? unused : palette;
  }

  void setShowHighlights(bool visible) {
    if (_showHighlights == visible) return;
    _showHighlights = visible;
    notifyListeners();
  }

  void toggleHighlights() => setShowHighlights(!_showHighlights);

  void setActiveFieldKey(String? fieldKey) {
    _activeFieldKey = fieldKey;
    notifyListeners();
  }

  @override
  set value(TextEditingValue newValue) {
    final oldText = _previousText;
    final newText = newValue.text;
    if (oldText != newText) {
      _shiftSpansOnEdit(oldText, newText);
      _previousText = newText;
    }
    super.value = newValue;
  }

  void _shiftSpansOnEdit(String oldText, String newText) {
    if (_spans.isEmpty && _cie10Spans.isEmpty) return;

    // Encontrar prefijo y sufijo común para calcular el rango editado exacto.
    var prefix = 0;
    final minLen = math.min(oldText.length, newText.length);
    while (prefix < minLen && oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
      prefix++;
    }
    var oldSuffix = oldText.length;
    var newSuffix = newText.length;
    while (oldSuffix > prefix &&
        newSuffix > prefix &&
        oldText.codeUnitAt(oldSuffix - 1) == newText.codeUnitAt(newSuffix - 1)) {
      oldSuffix--;
      newSuffix--;
    }

    final delta = newText.length - oldText.length;
    final editStart = prefix;
    final editEnd = oldSuffix;

    final updated = <HighlightSpan>[];
    for (final s in _spans) {
      if (s.end <= editStart) {
        updated.add(s);
      } else if (s.start >= editEnd) {
        updated.add(s.copyWith(start: s.start + delta, end: s.end + delta));
      } else {
        // Edición dentro o solapada al span: ajustar si sobrevive contenido.
        final nextStart = math.min(s.start, editStart);
        final nextEnd = math.max(nextStart, s.end + delta);
        if (nextEnd > nextStart && nextEnd <= newText.length) {
          updated.add(s.copyWith(start: nextStart, end: nextEnd));
        }
      }
    }
    _spans = updated;

    // Los subrayados CIE-10 que fueron editados se invalidan hasta el próximo escaneo.
    final updatedCie = <Cie10UnderlineSpan>[];
    for (final c in _cie10Spans) {
      if (c.end <= editStart) {
        updatedCie.add(c);
      } else if (c.start >= editEnd) {
        updatedCie.add(c.copyWith(start: c.start + delta, end: c.end + delta));
      }
    }
    _cie10Spans = updatedCie;
  }

  /// Inserta texto extraído (p. ej. de fotos OCR o PDF) en la posición del
  /// cursor o al final, preservando los saltos de línea.
  void appendOrInsertText(String incoming) {
    final clean = incoming.trim();
    if (clean.isEmpty) return;

    final current = text;
    if (current.trim().isEmpty) {
      value = TextEditingValue(
        text: clean,
        selection: TextSelection.collapsed(offset: clean.length),
      );
      return;
    }

    final sel = selection;
    final insertAt = sel.isValid && sel.start >= 0 && sel.start <= current.length
        ? sel.start
        : current.length;
    final before = current.substring(0, insertAt);
    final after = current.substring(insertAt);
    final needLeadingNl = before.isNotEmpty && !before.endsWith('\n');
    final needTrailingNl = after.isNotEmpty && !after.startsWith('\n');
    final insertion =
        '${needLeadingNl ? '\n' : ''}$clean${needTrailingNl ? '\n' : ''}';
    final nextText = '$before$insertion$after';
    final cursor = before.length + insertion.length;
    value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: cursor),
    );
  }

  /// Crea un resaltador personalizado (y campo asociado en la plantilla en curso),
  /// registrando sus anclas y aplicando el resaltado si hay texto seleccionado.
  Future<NotepadHighlighter> addCustomHighlighter({
    required String label,
    required Color color,
    required List<String> anchors,
    OfflineRagEngine? ragEngine,
  }) async {
    final cleanLabel = label.trim();
    final slug = HeuristicFieldMapper.normalize(cleanLabel)
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final baseKey = slug.isEmpty ? 'campo_personalizado' : slug;
    var key = baseKey;
    var suffix = 2;
    while (highlighterFor(key) != null) {
      key = '${baseKey}_$suffix';
      suffix++;
    }

    final cleanAnchors = [
      for (final a in anchors)
        if (a.trim().isNotEmpty) a.trim(),
    ];

    final newField = FieldDefinition(
      key: key,
      sectionKey: template.orderedSections.isNotEmpty
          ? template.orderedSections.last.key
          : null,
      label: cleanLabel,
      type: FieldType.multiline,
      order: template.fields.length,
      aiHints: cleanAnchors,
    );
    template = TemplateVersion(
      id: template.id,
      templateId: template.templateId,
      version: template.version,
      contractVersion: template.contractVersion,
      slug: template.slug,
      language: template.language,
      title: template.title,
      description: template.description,
      sections: template.sections,
      fields: [...template.fields, newField],
      anchors: template.anchors,
      layout: template.layout,
      sourceImageRef: template.sourceImageRef,
      sourceText: template.sourceText,
      createdAt: template.createdAt,
    );

    final highlighter = NotepadHighlighter(
      fieldKey: key,
      label: cleanLabel,
      color: color,
      sectionKey: newField.sectionKey,
      isCustom: true,
      anchors: cleanAnchors,
    );
    _highlighters.add(highlighter);
    _activeFieldKey = key;

    if (ragEngine != null) {
      for (final anchor in cleanAnchors) {
        await ragEngine.recordUserVocabularyCorrection(
          templateId: template.templateId,
          fieldKey: key,
          fragmentText: anchor,
        );
      }
    }

    // Si el usuario tenía un texto seleccionado al crear el resaltador, subrayarlo ya.
    if (selection.isValid && !selection.isCollapsed) {
      await assignSelectionToField(key, ragEngine: ragEngine);
    } else {
      notifyListeners();
    }
    return highlighter;
  }

  /// Asigna el rango seleccionado (o el párrafo donde está el cursor) a [fieldKey].
  /// Si [fieldKey] es `null`, quita el resaltado de ese rango.
  Future<bool> assignSelectionToField(
    String? fieldKey, {
    OfflineRagEngine? ragEngine,
  }) async {
    final range = _resolveTargetRange();
    if (range == null) return false;

    _applySpan(
      start: range.start,
      end: range.end,
      fieldKey: fieldKey,
      isManual: true,
      confidence: 1.0,
    );
    _activeFieldKey = fieldKey;
    notifyListeners();

    if (fieldKey != null && ragEngine != null) {
      final snippet = text.substring(range.start, range.end).trim();
      if (snippet.length >= 4) {
        await ragEngine.recordUserVocabularyCorrection(
          templateId: template.templateId,
          fieldKey: fieldKey,
          fragmentText: snippet,
        );
      }
    }
    return true;
  }

  /// Reasigna un span existente a otro campo (o lo elimina si [newFieldKey] es `null`).
  Future<void> reassignSpan(
    HighlightSpan span,
    String? newFieldKey, {
    OfflineRagEngine? ragEngine,
  }) async {
    _applySpan(
      start: span.start,
      end: span.end,
      fieldKey: newFieldKey,
      isManual: true,
      confidence: 1.0,
      source: span.source,
    );
    notifyListeners();
    if (newFieldKey != null && ragEngine != null) {
      final snippet = text.substring(span.start, span.end).trim();
      if (snippet.length >= 4) {
        await ragEngine.recordUserVocabularyCorrection(
          templateId: template.templateId,
          fieldKey: newFieldKey,
          fragmentText: snippet,
        );
      }
    }
  }

  ({int start, int end})? _resolveTargetRange() {
    if (text.trim().isEmpty) return null;
    final sel = selection;
    if (sel.isValid && !sel.isCollapsed) {
      var s = sel.start.clamp(0, text.length);
      var e = sel.end.clamp(0, text.length);
      while (s < e && text[s].trim().isEmpty) {
        s++;
      }
      while (e > s && text[e - 1].trim().isEmpty) {
        e--;
      }
      if (e > s) return (start: s, end: e);
    }

    // Si el cursor está colapsado, tomar la línea actual no vacía.
    final cursor = (sel.isValid ? sel.baseOffset : text.length).clamp(0, text.length);
    var start = cursor;
    while (start > 0 && text[start - 1] != '\n') {
      start--;
    }
    var end = cursor;
    while (end < text.length && text[end] != '\n') {
      end++;
    }
    while (start < end && text[start].trim().isEmpty) {
      start++;
    }
    while (end > start && text[end - 1].trim().isEmpty) {
      end--;
    }
    if (end <= start) return null;
    return (start: start, end: end);
  }

  void _applySpan({
    required int start,
    required int end,
    required String? fieldKey,
    required bool isManual,
    required double confidence,
    NoteFragmentSource source = NoteFragmentSource.manual,
  }) {
    if (end <= start) return;
    final next = <HighlightSpan>[];
    for (final existing in _spans) {
      if (existing.end <= start || existing.start >= end) {
        next.add(existing);
      } else {
        if (existing.start < start) {
          next.add(existing.copyWith(end: start));
        }
        if (existing.end > end) {
          next.add(existing.copyWith(start: end));
        }
      }
    }
    if (fieldKey != null) {
      next.add(
        HighlightSpan(
          start: start,
          end: end,
          fieldKey: fieldKey,
          isManual: isManual,
          confidence: confidence,
          source: source,
        ),
      );
    }
    next.sort((a, b) => a.start.compareTo(b.start));
    _spans = _mergeAdjacentSameField(next);
  }

  static List<HighlightSpan> _mergeAdjacentSameField(List<HighlightSpan> spans) {
    if (spans.length < 2) return spans;
    final out = <HighlightSpan>[spans.first];
    for (var i = 1; i < spans.length; i++) {
      final cur = spans[i];
      final prev = out.last;
      if (prev.fieldKey == cur.fieldKey &&
          prev.end == cur.start &&
          prev.isManual == cur.isManual) {
        out[out.length - 1] = prev.copyWith(end: cur.end);
      } else {
        out.add(cur);
      }
    }
    return out;
  }

  /// Ejecuta el mapeo automático (heurístico en Lite o `e5-small` en Pro) sobre
  /// las líneas del bloc de notas que no tengan asignación manual, propagando
  /// encabezados de sección (`EXAMEN FUNCIONAL:`, `EXAMEN FÍSICO:`, etc.).
  Future<void> runAutoMap({
    required FieldMapBackend backend,
    NoteFragmentSource defaultSource = NoteFragmentSource.manual,
  }) async {
    if (_analyzing) return;
    _analyzing = true;
    notifyListeners();

    try {
      final raw = text;
      if (raw.trim().isEmpty) {
        _spans = const [];
        return;
      }

      // Conservar asignaciones manuales vigentes.
      final manualSpans = _spans.where((s) => s.isManual).toList();
      final lineRanges = _splitLinesWithOffsets(raw);

      final autoSpans = <HighlightSpan>[];
      final fallbackLines = <({int start, int end, String text})>[];
      String? activeSectionFieldKey;

      for (final lr in lineRanges) {
        final overlapsManual = manualSpans.any(
          (m) => m.end > lr.start && m.start < lr.end,
        );
        if (overlapsManual) continue;

        final normTrim = HeuristicFieldMapper.normalize(lr.text);
        if (normTrim.startsWith('signos vitales') &&
            (highlighterFor('ta_sistolica') != null ||
                highlighterFor('temperatura') != null)) {
          activeSectionFieldKey = null;
          fallbackLines.add(lr);
          continue;
        }

        final detectedHeader = _detectSectionHeaderField(lr.text);
        if (detectedHeader != null) {
          activeSectionFieldKey = detectedHeader;
          autoSpans.add(
            HighlightSpan(
              start: lr.start,
              end: lr.end,
              fieldKey: detectedHeader,
              isManual: false,
              confidence: 0.96,
              source: defaultSource,
            ),
          );
          continue;
        }

        // Coincidencia directa con líneas demográficas, narrativa o sub-ítems de ingreso.
        // Se evalúa ANTES de heredar `activeSectionFieldKey` para que p. ej.
        // "SE TRATA DE PACIENTE..." cambie de `datos_paciente` a `enfermedad_actual`
        // incluso sin encabezado explícito.
        final directField = _detectDirectAdmissionField(lr.text);
        if (directField != null) {
          if (directField == 'enfermedad_actual' ||
              directField == 'antecedentes_personales' ||
              directField == 'antecedentes_familiares' ||
              directField == 'paraclinicos' ||
              directField == 'plan_trabajo') {
            activeSectionFieldKey = directField;
          }
          autoSpans.add(
            HighlightSpan(
              start: lr.start,
              end: lr.end,
              fieldKey: directField,
              isManual: false,
              confidence: 0.92,
              source: defaultSource,
            ),
          );
          continue;
        }

        // Si estamos dentro de una sección explícita (p. ej. ANTECEDENTES PERSONALES,
        // EXAMEN FUNCIONAL, EXAMEN FÍSICO, PLAN DE TRABAJO), heredarla para sub-ítems.
        if (activeSectionFieldKey != null) {
          autoSpans.add(
            HighlightSpan(
              start: lr.start,
              end: lr.end,
              fieldKey: activeSectionFieldKey,
              isManual: false,
              confidence: 0.90,
              source: defaultSource,
            ),
          );
          continue;
        }

        fallbackLines.add(lr);
      }

      if (fallbackLines.isNotEmpty) {
        final now = DateTime.now().toUtc();
        final fragments = <NoteFragment>[];
        final rangeByFragId = <String, ({int start, int end})>{};
        final concatStartByFragId = <String, int>{};
        var concatCursor = 0;
        for (var i = 0; i < fallbackLines.length; i++) {
          final lr = fallbackLines[i];
          final fragId = 'np-$i';
          rangeByFragId[fragId] = (start: lr.start, end: lr.end);
          concatStartByFragId[fragId] = concatCursor;
          concatCursor += lr.text.length + 1;
          fragments.add(
            NoteFragment(
              id: fragId,
              noteId: 'notepad-live',
              text: lr.text,
              startOffset: lr.start,
              endOffset: lr.end,
              source: defaultSource,
              orderIndex: i,
              createdAt: now,
              updatedAt: now,
            ),
          );
        }

        final result = await backend.map(
          FieldMapRequest(fragments: fragments, template: template),
        );
        _lastBackendId = result.backendId;

        const vitalSubfields = {
          'ta_sistolica',
          'ta_diastolica',
          'frecuencia_cardiaca',
          'frecuencia_respiratoria',
          'saturacion_o2',
          'temperatura',
          'fc',
          'fr',
          'temp',
          'spo2',
          'peso',
          'talla',
        };
        final fragTextById = <String, String>{
          for (final f in fragments) f.id: f.text,
        };
        final bestByFrag = <String, FieldMapSuggestion>{};
        final vitalSpans = <HighlightSpan>[];

        for (final suggestion in result.suggestions) {
          final fragId = suggestion.fragmentId;
          if (fragId == null || !rangeByFragId.containsKey(fragId)) continue;
          final fragText = fragTextById[fragId] ?? '';
          final fragTrim = fragText.trim();
          final isVital = vitalSubfields.contains(suggestion.fieldKey);
          final looksLikeVitalsLine =
              fragTrim.toLowerCase().contains('signos vitales') ||
                  RegExp(r'\b(?:ta|fc|fr|sato2|spo2|temp)\b', caseSensitive: false)
                      .hasMatch(fragTrim);

          if (isVital) {
            if (fragTrim.length > 120 ||
                (fragTrim.length > 55 && !looksLikeVitalsLine)) {
              continue;
            }
            // Extraer el sub-span exacto del signo vital dentro de la línea
            // para no duplicar la línea entera ni solapar TA sistólica/diastólica.
            final src = suggestion.sourceSpan;
            final concatStart = concatStartByFragId[fragId];
            final lr = rangeByFragId[fragId]!;
            if (src != null && concatStart != null) {
              var localStart = src.start - concatStart;
              var localEnd = src.end - concatStart;
              if (localStart >= 0 &&
                  localEnd > localStart &&
                  localEnd <= fragText.length) {
                final slice = fragText.substring(localStart, localEnd);
                final slashIdx = slice.indexOf('/');
                if (slashIdx != -1) {
                  if (suggestion.fieldKey == 'ta_sistolica') {
                    localEnd = localStart + slashIdx;
                  } else if (suggestion.fieldKey == 'ta_diastolica') {
                    localStart = localStart + slashIdx + 1;
                  }
                }
                final absStart = lr.start + localStart;
                final absEnd = lr.start + localEnd;
                if (absEnd > absStart) {
                  vitalSpans.add(
                    HighlightSpan(
                      start: absStart,
                      end: absEnd,
                      fieldKey: _resolveHighlighterKey(suggestion.fieldKey),
                      isManual: false,
                      confidence: suggestion.confidence,
                      source: defaultSource,
                    ),
                  );
                  continue;
                }
              }
            }
          }

          final prev = bestByFrag[fragId];
          if (prev == null || suggestion.confidence > prev.confidence) {
            bestByFrag[fragId] = suggestion;
          }
        }

        // Si una línea tuvo múltiples vitales puntuales con sub-span, priorizarlos;
        // si no, asignar la sugerencia ganadora única de la línea.
        for (final vs in vitalSpans) {
          final overlaps = autoSpans.any(
            (s) => s.end > vs.start && s.start < vs.end,
          );
          if (!overlaps) {
            autoSpans.add(vs);
          }
        }

        for (final entry in bestByFrag.entries) {
          final lr = rangeByFragId[entry.key];
          if (lr == null) continue;
          final alreadyCovered = autoSpans.any(
            (s) => s.end > lr.start && s.start < lr.end,
          );
          if (alreadyCovered) continue;
          final resolvedKey = _resolveHighlighterKey(entry.value.fieldKey);
          autoSpans.add(
            HighlightSpan(
              start: lr.start,
              end: lr.end,
              fieldKey: resolvedKey,
              isManual: false,
              confidence: entry.value.confidence,
              source: defaultSource,
            ),
          );
        }
      }

      _spans = _mergeAdjacentSameField(
        [...manualSpans, ...autoSpans]..sort((a, b) => a.start.compareTo(b.start)),
      );
    } finally {
      _analyzing = false;
      notifyListeners();
    }
  }

  String _resolveHighlighterKey(String fieldKey) {
    if (highlighterFor(fieldKey) != null) return fieldKey;
    // Si el mapeador heurístico detectó un campo numérico de vitales (p. ej.
    // ta_sistolica) pero la plantilla agrupa vitales en examen_fisico, redirigir.
    if (fieldKey.startsWith('ta_') ||
        fieldKey.contains('frecuencia') ||
        fieldKey.contains('saturacion') ||
        fieldKey == 'temperatura' ||
        fieldKey == 'fiebre') {
      if (highlighterFor('examen_fisico') != null) return 'examen_fisico';
      if (highlighterFor('hallazgos') != null) return 'hallazgos';
    }
    return fieldKey;
  }

  String? _firstAvailableField(List<String> keys) {
    for (final k in keys) {
      if (highlighterFor(k) != null) return k;
    }
    return null;
  }

  String? _detectSectionHeaderField(String line) {
    final norm = HeuristicFieldMapper.normalize(line);
    if (norm.startsWith('resumen de ingreso') ||
        norm.startsWith('datos del paciente') ||
        norm.startsWith('identificacion del paciente') ||
        norm.startsWith('historia clinica')) {
      return _firstAvailableField(['datos_paciente']);
    }
    if (norm.startsWith('motivo de consulta') ||
        norm.startsWith('motivo de ingreso') ||
        RegExp(r'^mc\s*[:\-]').hasMatch(norm)) {
      return _firstAvailableField(['motivo_consulta', 'motivo_ingreso']);
    }
    if (norm.startsWith('enfermedad actual') ||
        norm.startsWith('historia de la enfermedad actual') ||
        RegExp(r'^(?:h?ea)\s*[:\-]').hasMatch(norm)) {
      return _firstAvailableField(['enfermedad_actual']);
    }
    if (norm.startsWith('antecedentes personales') ||
        norm.startsWith('antecedentes patologicos') ||
        norm.startsWith('antecedentes epidemiologicos') ||
        norm.startsWith('habitos psicobiologicos') ||
        RegExp(r'^ap\s*[:\-]').hasMatch(norm)) {
      return _firstAvailableField(['antecedentes_personales', 'antecedentes']);
    }
    if (norm.startsWith('antecedentes familiares') ||
        norm.startsWith('historia familiar') ||
        RegExp(r'^af\s*[:\-]').hasMatch(norm)) {
      return _firstAvailableField(['antecedentes_familiares', 'antecedentes']);
    }
    if (norm.startsWith('examen funcional') ||
        norm.startsWith('interrogatorio por aparatos') ||
        norm.startsWith('revision por sistemas')) {
      return _firstAvailableField(['examen_funcional', 'enfermedad_actual']);
    }
    if (norm.startsWith('examen fisico') ||
        norm.startsWith('exploracion fisica') ||
        norm.startsWith('al examen fisico') ||
        RegExp(r'^ef\s*[:\-]').hasMatch(norm)) {
      return _firstAvailableField(['examen_fisico', 'hallazgos']);
    }
    if (norm.startsWith('paraclinicos') ||
        norm.startsWith('laboratorios') ||
        norm.startsWith('estudios complementarios') ||
        norm.startsWith('rx de torax') ||
        norm.startsWith('electrocardiograma') ||
        norm.startsWith('ecocardiograma') ||
        norm.startsWith('tomografia') ||
        RegExp(r'^labs?\s*[:\-]').hasMatch(norm)) {
      return _firstAvailableField(['paraclinicos', 'plan_trabajo', 'indicaciones']);
    }
    if (norm.startsWith('impresion diagnostica') ||
        norm.startsWith('diagnosticos presuntivos') ||
        norm.startsWith('diagnosticos de ingreso') ||
        norm.startsWith('diagnostico presuntivo') ||
        RegExp(r'^i?dx\s*[:\-]').hasMatch(norm)) {
      return _firstAvailableField([
        'diagnosticos_presuntivos',
        'impresion_diagnostica',
        'diagnosticos_ingreso',
      ]);
    }
    if (norm.startsWith('tendencia clinica')) {
      return _firstAvailableField(['tendencia_clinica']);
    }
    if (RegExp(r'^indicaciones\s*[:\-]').hasMatch(norm)) {
      return _firstAvailableField([
        'indicaciones',
        'plan_trabajo',
        'plan_terapeutico',
        'conducta',
      ]);
    }
    if (RegExp(r'^conducta\s*[:\-]').hasMatch(norm)) {
      return _firstAvailableField([
        'conducta',
        'plan_trabajo',
        'plan_terapeutico',
        'indicaciones',
      ]);
    }
    if (norm.startsWith('plan de trabajo') ||
        norm.startsWith('plan terapeutico') ||
        norm.startsWith('ordenes medicas') ||
        RegExp(r'^plan\s*[:\-]').hasMatch(norm)) {
      return _firstAvailableField([
        'plan_trabajo',
        'plan_terapeutico',
        'ordenes_medicas',
        'conducta',
        'indicaciones',
      ]);
    }
    return null;
  }

  String? _detectDirectAdmissionField(String line) {
    final norm = HeuristicFieldMapper.normalize(line);
    if (RegExp(
      r'^(?:apellidos|nombres|edad|sexo|c\.?i\b|cedula|fecha de nacimiento|'
      r'lugar de nacimiento|procedencia|direccion|telefono|ocupacion|'
      r'grado de instruccion|religion|estado civil|fecha de ingreso|hora de ingreso)\b',
    ).hasMatch(norm)) {
      return _firstAvailableField(['datos_paciente']);
    }
    // Línea demográfica en prosa libre (sin narrativa de enfermedad actual)
    if (RegExp(r'^(?:paciente|masculino|femenino)\b.*\b\d{1,3}\s*anos\b')
            .hasMatch(norm) &&
        !norm.contains('se trata de paciente') &&
        !norm.contains('con antecedente') &&
        !norm.contains('acude por') &&
        !norm.contains('quien presenta') &&
        !norm.contains('desde hace')) {
      return _firstAvailableField(['datos_paciente']);
    }
    if (RegExp(r'^(?:acude|consulta|traido|remitido)\s+por\b').hasMatch(norm)) {
      return _firstAvailableField(
          ['motivo_consulta', 'motivo_ingreso', 'enfermedad_actual']);
    }
    if (norm.startsWith('se trata de paciente') ||
        norm.startsWith('paciente refiere') ||
        norm.startsWith('familiar refiere') ||
        norm.startsWith('inicio de enfermedad actual')) {
      return _firstAvailableField(['enfermedad_actual', 'motivo_consulta']);
    }
    if (RegExp(
      r'^(?:antecedentes?(?:\s+personales?)?\s+de\b|niega\s+alergias?|'
      r'alergic[oa]\s+a\b|fumador\b|extabaquista\b|etilico\b|'
      r'cardiovasculares|endocrinometabolicos|endrocrinometabolicos|'
      r'infectocontagioso|infectocontagiosos|quirurgicos|traumaticos|'
      r'gineco\s*obstetricos|ginecoobstetricos|alergias?|alergia a medicamentos|'
      r'hospitalizaciones recientes|inmunizaciones|alimentacion|tabaquicos|'
      r'etilicos|cafe|sueno|sexualidad)\b',
    ).hasMatch(norm)) {
      return _firstAvailableField(['antecedentes_personales', 'antecedentes']);
    }
    if (RegExp(
      r'^(?:madre|padre|hermanos?|hijos?|abuelos?|conyuge)\s*(?::|fallecid|viv[oa]|con\s|san[oa])',
    ).hasMatch(norm)) {
      return _firstAvailableField(['antecedentes_familiares', 'antecedentes']);
    }
    if (RegExp(
      r'^(?:ecg|ekg|tac|rx|troponina|dimero\s*d|procalcitonina|pcr|'
      r'hemograma|biometria|quimica|glicemia|creatinina|ecografia|tomografia)\b',
    ).hasMatch(norm)) {
      return _firstAvailableField(['paraclinicos', 'plan_trabajo']);
    }
    if (RegExp(r'^(?:solicitar|pedir|indicar|ordenar)\b').hasMatch(norm)) {
      return _firstAvailableField(
          ['plan_trabajo', 'plan_terapeutico', 'conducta', 'indicaciones']);
    }
    return null;
  }

  /// Extiende un span existente para incluir la línea siguiente (ajuste con 1 toque).
  void expandSpanToNextLine(HighlightSpan span) {
    if (span.end >= text.length) return;
    var nextEnd = span.end;
    while (nextEnd < text.length && text[nextEnd] == '\n') {
      nextEnd++;
    }
    while (nextEnd < text.length && text[nextEnd] != '\n') {
      nextEnd++;
    }
    if (nextEnd <= span.end) return;
    _applySpan(
      start: span.start,
      end: nextEnd,
      fieldKey: span.fieldKey,
      isManual: true,
      confidence: 1.0,
      source: span.source,
    );
    notifyListeners();
  }

  /// Escanea términos médicos puntuales reemplazables por CIE-10
  /// (subrayado azul estilo Word en Modo Pro).
  Future<void> scanCie10Terms(OfflineRagEngine? engine) async {
    if (engine == null || !engine.isProActive || _scanningCie10) return;
    _scanningCie10 = true;
    notifyListeners();

    try {
      final raw = text;
      if (raw.trim().length < 4) {
        _cie10Spans = const [];
        return;
      }
      final hits = await engine.findCie10TermsInText(raw);
      _cie10Spans = [
        for (final h in hits)
          Cie10UnderlineSpan(
            start: h.start,
            end: h.end,
            rawTerm: h.term,
            suggestions: h.suggestions,
          ),
      ];
    } finally {
      _scanningCie10 = false;
      notifyListeners();
    }
  }

  /// Reemplaza un término subrayado en azul por el código/descripción CIE-10 elegido.
  void replaceCie10Span(Cie10UnderlineSpan span, Cie10Suggestion chosen) {
    if (span.start < 0 || span.end > text.length || span.start >= span.end) {
      return;
    }
    final replacement = '${chosen.description} (${chosen.code})';
    final nextText =
        '${text.substring(0, span.start)}$replacement${text.substring(span.end)}';
    _cie10Spans = _cie10Spans.where((s) => s != span).toList();
    value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: span.start + replacement.length),
    );
  }

  HighlightSpan? spanAtOffset(int offset) {
    for (final s in _spans) {
      if (offset >= s.start && offset <= s.end) return s;
    }
    return null;
  }

  Cie10UnderlineSpan? cie10AtOffset(int offset) {
    for (final c in _cie10Spans) {
      if (offset >= c.start && offset <= c.end) return c;
    }
    return null;
  }

  /// Construye las secciones ordenadas como documento Word/PDF según la plantilla
  /// (respetando secciones y `SectionStyle`: narrative, table, bullets).
  List<DocumentSectionEntry> buildOrderedDocumentSections() {
    final grouped = <String, List<String>>{};
    for (final s in _spans) {
      if (s.start < 0 || s.end > text.length || s.start >= s.end) continue;
      final chunk = text.substring(s.start, s.end).trim();
      if (chunk.isEmpty) continue;
      grouped.putIfAbsent(s.fieldKey, () => <String>[]).add(chunk);
    }

    final sectionsByKey = <String, SectionDefinition>{
      for (final sec in template.orderedSections) sec.key: sec,
    };

    final entries = <DocumentSectionEntry>[];
    for (final h in _highlighters) {
      final rawParts = grouped[h.fieldKey];
      if (rawParts == null || rawParts.isEmpty) continue;
      final sec = h.sectionKey != null ? sectionsByKey[h.sectionKey] : null;
      final cleanedParts = <String>[];
      for (final chunk in rawParts) {
        final keptLines = <String>[];
        for (final line in chunk.split('\n')) {
          if (_isPureSectionHeadingLine(
            line,
            fieldLabel: h.label,
            sectionTitle: sec?.title,
          )) {
            continue;
          }
          keptLines.add(line);
        }
        final joined = keptLines.join('\n').trim();
        if (joined.isNotEmpty) {
          cleanedParts.add(joined);
        }
      }
      if (cleanedParts.isEmpty) continue;
      entries.add(
        DocumentSectionEntry(
          label: h.label,
          body: cleanedParts.join('\n'),
          sectionTitle: sec?.title,
          style: sec?.style ?? SectionStyle.narrative,
        ),
      );
    }

    // Texto no resaltado: añadir al final como notas libres si existe.
    final unhighlighted = _extractUnhighlightedText();
    if (unhighlighted.isNotEmpty) {
      entries.add(
        DocumentSectionEntry(
          label: 'Observaciones adicionales',
          body: unhighlighted,
          sectionTitle: 'Observaciones',
          style: SectionStyle.narrative,
        ),
      );
    }
    return entries;
  }

  static bool _isPureSectionHeadingLine(
    String line, {
    required String fieldLabel,
    String? sectionTitle,
  }) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return true;
    // Si tiene contenido significativo después de `:`, no es un título vacío.
    final colonIdx = trimmed.indexOf(':');
    if (colonIdx != -1) {
      final afterColon = trimmed.substring(colonIdx + 1).trim();
      if (afterColon.isNotEmpty) return false;
    }
    final norm = HeuristicFieldMapper.normalize(
      trimmed.replaceAll(RegExp(r'[:.\-]+$'), '').trim(),
    );
    if (norm.isEmpty) return true;
    final normLabel = HeuristicFieldMapper.normalize(fieldLabel);
    if (norm == normLabel) return true;
    if (sectionTitle != null &&
        norm == HeuristicFieldMapper.normalize(sectionTitle)) {
      return true;
    }
    const pureHeadings = {
      'resumen de ingreso',
      'datos del paciente',
      'identificacion del paciente',
      'historia clinica',
      'motivo de consulta',
      'motivo de ingreso',
      'enfermedad actual',
      'antecedentes personales',
      'antecedentes patologicos',
      'antecedentes epidemiologicos',
      'antecedentes familiares',
      'examen funcional',
      'interrogatorio por aparatos',
      'revision por sistemas',
      'examen fisico',
      'exploracion fisica',
      'impresion diagnostica',
      'diagnosticos presuntivos',
      'diagnosticos de ingreso',
      'paraclinicos',
      'paraclinicos de ingreso',
      'plan de trabajo',
      'plan terapeutico',
      'ordenes medicas',
    };
    return pureHeadings.contains(norm);
  }

  String _extractUnhighlightedText() {
    if (text.trim().isEmpty) return '';
    if (_spans.isEmpty) return text.trim();
    final covered = List<bool>.filled(text.length, false);
    for (final s in _spans) {
      final a = s.start.clamp(0, text.length);
      final b = s.end.clamp(0, text.length);
      for (var i = a; i < b; i++) {
        covered[i] = true;
      }
    }
    final buf = StringBuffer();
    var i = 0;
    while (i < text.length) {
      if (covered[i]) {
        i++;
        continue;
      }
      final start = i;
      while (i < text.length && !covered[i]) {
        i++;
      }
      final chunk = text.substring(start, i).trim();
      if (chunk.isNotEmpty) {
        if (buf.isNotEmpty) buf.writeln();
        buf.write(chunk);
      }
    }
    return buf.toString();
  }

  /// Convierte el estado actual del bloc en [Note] + [NoteFragment]s para guardar
  /// en el almacenamiento local cifrado.
  ({Note note, List<NoteFragment> fragments}) buildNoteBundle({
    String? existingNoteId,
    required String title,
    required String patientId,
    required NoteStatus status,
  }) {
    final now = DateTime.now().toUtc();
    final noteId = existingNoteId ?? UuidV7.generate();

    final grouped = <String, List<String>>{};
    final fragments = <NoteFragment>[];
    var order = 0;

    for (final s in _spans) {
      if (s.start < 0 || s.end > text.length || s.start >= s.end) continue;
      final slice = text.substring(s.start, s.end).trim();
      if (slice.isEmpty) continue;
      grouped.putIfAbsent(s.fieldKey, () => <String>[]).add(slice);
      fragments.add(
        NoteFragment(
          id: '$noteId-frag-${order.toString().padLeft(4, '0')}',
          noteId: noteId,
          text: slice,
          startOffset: s.start,
          endOffset: s.end,
          source: s.source,
          fieldKey: s.fieldKey,
          confidence: s.confidence,
          orderIndex: order,
          createdAt: now,
          updatedAt: now,
        ),
      );
      order++;
    }

    final extra = _extractUnhighlightedText();
    if (extra.isNotEmpty) {
      fragments.add(
        NoteFragment(
          id: '$noteId-frag-${order.toString().padLeft(4, '0')}',
          noteId: noteId,
          text: extra,
          startOffset: 0,
          endOffset: extra.length,
          source: NoteFragmentSource.manual,
          orderIndex: order,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }

    final values = <NoteFieldValue>[];
    for (final field in template.orderedFields) {
      final parts = grouped[field.key];
      if (parts == null || parts.isEmpty) continue;
      values.add(
        NoteFieldValue(
          fieldKey: field.key,
          fieldType: field.type,
          value: parts.join('\n'),
          source: NoteValueSource.manual,
        ),
      );
    }

    final note = Note(
      id: noteId,
      patientId: patientId,
      templateId: template.templateId,
      templateVersion: template.version,
      contractVersion: kNoteContractVersion,
      title: title.trim().isEmpty ? template.title : title.trim(),
      status: status,
      values: values,
      createdAt: now,
      updatedAt: now,
    );
    return (note: note, fragments: fragments);
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final baseStyle = style ?? DefaultTextStyle.of(context).style;
    if (!_showHighlights ||
        text.isEmpty ||
        (_spans.isEmpty && _cie10Spans.isEmpty)) {
      return super.buildTextSpan(
        context: context,
        style: baseStyle,
        withComposing: withComposing,
      );
    }

    // Construir cortes en todos los límites de resaltado y subrayado azul CIE-10.
    final cuts = <int>{0, text.length};
    for (final s in _spans) {
      cuts.add(s.start.clamp(0, text.length));
      cuts.add(s.end.clamp(0, text.length));
    }
    for (final c in _cie10Spans) {
      cuts.add(c.start.clamp(0, text.length));
      cuts.add(c.end.clamp(0, text.length));
    }
    final sortedCuts = cuts.toList()..sort();

    final children = <InlineSpan>[];
    for (var i = 0; i < sortedCuts.length - 1; i++) {
      final start = sortedCuts[i];
      final end = sortedCuts[i + 1];
      if (end <= start) continue;

      HighlightSpan? activeHighlight;
      for (final s in _spans) {
        if (s.start <= start && s.end >= end) {
          activeHighlight = s;
          break;
        }
      }
      Cie10UnderlineSpan? activeCie;
      for (final c in _cie10Spans) {
        if (c.start <= start && c.end >= end) {
          activeCie = c;
          break;
        }
      }

      var segStyle = baseStyle;
      if (activeHighlight != null) {
        final color = highlighterFor(activeHighlight.fieldKey)?.color ??
            const Color(0xFF0F62FE);
        segStyle = segStyle.copyWith(
          backgroundColor: color.withValues(alpha: 0.18),
          decoration: activeCie == null ? TextDecoration.underline : null,
          decorationColor: activeCie == null ? color : null,
          decorationThickness: activeCie == null ? 1.8 : null,
        );
      }
      if (activeCie != null) {
        // Subrayado azul estilo Word para sugerencias CIE-10.
        segStyle = segStyle.copyWith(
          decoration: TextDecoration.underline,
          decorationStyle: TextDecorationStyle.wavy,
          decorationColor: const Color(0xFF1565C0),
          decorationThickness: 2.2,
        );
      }

      children.add(TextSpan(text: text.substring(start, end), style: segStyle));
    }

    return TextSpan(style: baseStyle, children: children);
  }

  static List<({int start, int end, String text})> _splitLinesWithOffsets(
    String raw,
  ) {
    final out = <({int start, int end, String text})>[];
    var i = 0;
    while (i < raw.length) {
      final nl = raw.indexOf('\n', i);
      final lineEnd = nl < 0 ? raw.length : nl;
      var s = i;
      var e = lineEnd;
      while (s < e && raw[s].trim().isEmpty) {
        s++;
      }
      while (e > s && raw[e - 1].trim().isEmpty) {
        e--;
      }
      if (e > s) {
        out.add((start: s, end: e, text: raw.substring(s, e)));
      }
      if (nl < 0) break;
      i = nl + 1;
    }
    return out;
  }
}
