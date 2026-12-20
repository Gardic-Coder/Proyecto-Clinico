import 'package:flutter/foundation.dart';

import '../../ai/field_mapping.dart';
import '../../notes/services/note_fragment_service.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';

/// Filtro visual de fragmentos en la libreta (#30).
enum NotebookFragmentFilter {
  all,
  needsReview,
  unassigned,
}

/// Estado de la libreta inteligente: fragmentos, mapeo, revisión por campo,
/// procedencia (`local` / `server`), reasignación y undo/redo (#215, #30).
///
/// No conoce widgets ni almacenamiento; la pantalla inyecta el backend de
/// mapeo y persiste con los contratos de `clinical_storage`.
class NotebookController extends ChangeNotifier {
  NotebookController({
    required Note note,
    required TemplateVersion template,
    required List<NoteFragment> fragments,
    FieldMapBackend? backend,
  })  : template = template,
        _backend = backend ?? const HeuristicFieldMapBackend(),
        _service = NoteFragmentService(
          note: note,
          version: template,
          fragments: fragments,
        );

  final TemplateVersion template;
  FieldMapBackend _backend;
  final NoteFragmentService _service;

  FieldMapBackend get backend => _backend;

  void updateBackend(FieldMapBackend next) {
    _backend = next;
  }
  final Map<String, FieldMapSuggestion> _suggestions = {};
  final Set<String> _manualAssignments = {};
  final Map<String, bool> _serverProvenanceByFragment = {};

  FieldMapResult? _lastMap;
  NotebookFragmentFilter _filter = NotebookFragmentFilter.all;
  bool _busy = false;
  bool _dirty = false;
  bool _disposed = false;
  String? _error;

  List<NoteFragment> get fragments => _service.fragments;
  Note get note => _service.note;
  Set<String> get needsReview => _service.needsReview;
  FieldMapResult? get lastMap => _lastMap;
  NotebookFragmentFilter get filter => _filter;
  bool get busy => _busy;
  bool get dirty => _dirty;
  String? get error => _error;
  bool get canUndo => _service.canUndo;
  bool get canRedo => _service.canRedo;

  int get assignedCount =>
      fragments.where((f) => !f.isDeleted && f.fieldKey != null).length;

  int get unassignedCount =>
      fragments.where((f) => !f.isDeleted && f.fieldKey == null).length;

  int get reviewCount {
    var count = 0;
    for (final fragment in fragments) {
      if (fragment.isDeleted) continue;
      if (fragmentNeedsReview(fragment)) count++;
    }
    return count;
  }

  List<NoteFragment> get filteredFragments {
    return switch (_filter) {
      NotebookFragmentFilter.all => fragments,
      NotebookFragmentFilter.needsReview => fragments
          .where((f) => !f.isDeleted && fragmentNeedsReview(f))
          .toList(growable: false),
      NotebookFragmentFilter.unassigned => fragments
          .where((f) => !f.isDeleted && f.fieldKey == null)
          .toList(growable: false),
    };
  }

  void setFilter(NotebookFragmentFilter next) {
    if (_filter == next) return;
    _filter = next;
    _notify();
  }

  FieldMapSuggestion? suggestionFor(String fragmentId) =>
      _suggestions[fragmentId];

  String? suggestedFieldFor(String fragmentId) =>
      _suggestions[fragmentId]?.fieldKey;

  double confidenceFor(NoteFragment fragment) {
    if (_manualAssignments.contains(fragment.id)) return 1.0;
    final suggestion = _suggestions[fragment.id];
    if (suggestion != null) return suggestion.confidence;
    if (fragment.fieldKey != null) return 1.0;
    return 0.0;
  }

  bool isManual(String fragmentId) => _manualAssignments.contains(fragmentId);

  bool isServerProvenance(String fragmentId) =>
      _serverProvenanceByFragment[fragmentId] ?? false;

  /// Etiqueta legible y accesible de procedencia (`Local` / `Servidor` + fuente).
  String provenanceLabelFor(NoteFragment fragment) {
    final origin = isServerProvenance(fragment.id) ? 'Servidor' : 'Local';
    final source = switch (fragment.source) {
      NoteFragmentSource.ocr => 'OCR',
      NoteFragmentSource.asr => 'Dictado',
      NoteFragmentSource.pdfImport => 'PDF',
      NoteFragmentSource.docxImport => 'DOCX',
      NoteFragmentSource.manual => 'Manual',
    };
    return '$origin · $source';
  }

  bool fragmentNeedsReview(NoteFragment fragment) {
    if (fragment.fieldKey == null) return true;
    if (_manualAssignments.contains(fragment.id)) return false;
    final suggestion = _suggestions[fragment.id];
    if (suggestion != null) return suggestion.needsReview;
    return needsReview.contains(fragment.fieldKey);
  }

  /// Restaura tokens de seudonimización PII **solo en RAM** usando un mapping
  /// efímero (nunca se persiste en disco ni en caché web).
  static String rehydratePiiInRam(
    String text,
    Map<String, String>? piiMapping,
  ) {
    if (piiMapping == null || piiMapping.isEmpty) return text;
    var result = text;
    for (final entry in piiMapping.entries) {
      result = result.replaceAll(entry.key, entry.value);
    }
    return result;
  }

  /// Añade texto libre como fragmentos y ejecuta el mapeo heurístico.
  Future<void> importText(String text) async {
    final added = _service.addTextFragments(text);
    if (added.isEmpty) {
      _setError('No hay texto que analizar.');
      return;
    }
    _dirty = true;
    await analyze();
  }

  /// Ingesta fragmentos externos (tren de fotos OCR, PDF/DOCX, dictado) de
  /// forma idempotente por `fragment.id`. Si [piiMapping] viene poblado,
  /// rehidrata los tokens solo en RAM antes de mostrar/aplicar.
  Future<int> ingestFragments(
    List<NoteFragment> incoming, {
    FieldMapResult? precomputedMap,
    Map<String, String>? piiMapping,
    bool usedServer = false,
    bool runAnalysis = true,
  }) async {
    if (incoming.isEmpty) {
      _setError('No se extrajeron fragmentos para añadir.');
      return 0;
    }
    final prepared = [
      for (final fragment in incoming)
        piiMapping == null || piiMapping.isEmpty
            ? fragment
            : fragment.copyWith(
                text: rehydratePiiInRam(fragment.text, piiMapping),
              ),
    ];

    final added = _service.addExternalFragments(prepared);
    if (added.isEmpty) {
      // Idempotente: todos los fragmentos ya estaban incorporados.
      _notify();
      return 0;
    }
    for (final fragment in added) {
      _serverProvenanceByFragment[fragment.id] = usedServer;
    }
    _dirty = true;
    _error = null;

    if (precomputedMap != null) {
      _applyFieldMapResult(
        precomputedMap,
        piiMapping: piiMapping,
        fromServer: usedServer,
      );
      _notify();
    } else if (runAnalysis) {
      await analyze();
    } else {
      _notify();
    }
    return added.length;
  }

  /// Ejecuta el mapeo sobre los fragmentos actuales y asigna automáticamente
  /// las sugerencias que superan el umbral de revisión.
  Future<void> analyze() async {
    if (_busy) return;
    _busy = true;
    _error = null;
    _notify();
    try {
      final result = await _service.suggestFields(backend: _backend);
      _applyFieldMapResult(result, fromServer: _backend.requiresNetwork);
    } catch (e) {
      _error = 'No se pudo ejecutar el mapeo: $e';
    } finally {
      _busy = false;
      _notify();
    }
  }

  void _applyFieldMapResult(
    FieldMapResult result, {
    Map<String, String>? piiMapping,
    bool fromServer = false,
  }) {
    _lastMap = result;
    _suggestions.clear();
    final isServer = fromServer || result.backendId.contains('server');
    final fieldsByKey = {for (final f in template.fields) f.key: f};
    final assignments = <String, String?>{};
    final typedOverrides = <String, Object?>{};

    for (final rawSuggestion in result.suggestions) {
      final suggestion = _rehydrateSuggestion(rawSuggestion, piiMapping);
      final fragmentId = suggestion.fragmentId;
      if (fragmentId == null) continue;
      if (isServer) {
        _serverProvenanceByFragment[fragmentId] = true;
      }
      final previous = _suggestions[fragmentId];
      if (previous == null || suggestion.confidence > previous.confidence) {
        _suggestions[fragmentId] = suggestion;
      }
      if (suggestion.confidence >= FieldMapSuggestion.reviewThreshold &&
          !_manualAssignments.contains(fragmentId)) {
        assignments[fragmentId] = suggestion.fieldKey;
        final field = fieldsByKey[suggestion.fieldKey];
        if (field != null &&
            field.type != FieldType.text &&
            field.type != FieldType.multiline) {
          var normalized = suggestion.value;
          if (field.type == FieldType.number &&
              field.validation?.integer == true &&
              normalized is num &&
              normalized == normalized.roundToDouble()) {
            normalized = normalized.toInt();
          }
          typedOverrides[suggestion.fieldKey] = normalized;
        }
      }
    }

    if (assignments.isNotEmpty) {
      _service.applyFieldAssignments(assignments);
      _dirty = true;
    }
    if (typedOverrides.isNotEmpty) {
      _service.setFieldValues(
        typedOverrides,
        source: _valueSourceForFragments(assignments.keys),
      );
      _dirty = true;
    }
  }

  FieldMapSuggestion _rehydrateSuggestion(
    FieldMapSuggestion suggestion,
    Map<String, String>? piiMapping,
  ) {
    if (piiMapping == null || piiMapping.isEmpty) return suggestion;
    final value = suggestion.value;
    final restoredValue = value is String
        ? rehydratePiiInRam(value, piiMapping)
        : value;
    return FieldMapSuggestion(
      fieldKey: suggestion.fieldKey,
      value: restoredValue,
      confidence: suggestion.confidence,
      strategy: suggestion.strategy,
      fragmentId: suggestion.fragmentId,
      sourceSpan: suggestion.sourceSpan,
    );
  }

  NoteValueSource _valueSourceForFragments(Iterable<String> fragmentIds) {
    final idSet = fragmentIds.toSet();
    final matched = fragments.where((f) => idSet.contains(f.id));
    if (matched.any((f) => f.source == NoteFragmentSource.ocr)) {
      return NoteValueSource.ocr;
    }
    if (matched.any(
      (f) =>
          f.source == NoteFragmentSource.pdfImport ||
          f.source == NoteFragmentSource.docxImport,
    )) {
      return NoteValueSource.pdfImport;
    }
    if (matched.any((f) => f.source == NoteFragmentSource.asr)) {
      return NoteValueSource.asr;
    }
    return NoteValueSource.manual;
  }

  /// Acepta explícitamente la sugerencia (o confirma la asignación actual) de
  /// un fragmento, marcándolo como revisado por el médico (#30).
  void acceptSuggestion(String fragmentId) {
    final fragment = _findFragment(fragmentId);
    if (fragment == null) return;
    final suggestion = _suggestions[fragmentId];
    final targetField = suggestion?.fieldKey ?? fragment.fieldKey;
    if (targetField == null) return;

    if (fragment.fieldKey != targetField) {
      _service.assignToField(fragmentId, targetField);
    }
    final fieldsByKey = {for (final f in template.fields) f.key: f};
    final field = fieldsByKey[targetField];
    if (field != null &&
        field.type != FieldType.text &&
        field.type != FieldType.multiline &&
        suggestion?.value != null) {
      _service.setFieldValues(
        {targetField: suggestion!.value},
        source: NoteValueSource.manual,
      );
    }
    _manualAssignments.add(fragmentId);
    _dirty = true;
    _notify();
  }

  /// Edita el texto de un fragmento (p. ej. para corregir OCR) con soporte
  /// de undo/redo y recálculo inmediato del documento (#30).
  void editFragmentText(String fragmentId, String newText) {
    final trimmed = newText.trim();
    if (trimmed.isEmpty) return;
    if (_findFragment(fragmentId) == null) return;
    _service.editText(fragmentId, trimmed);
    _manualAssignments.add(fragmentId);
    _dirty = true;
    _notify();
  }

  /// Descarta un fragmento de la libreta con soporte de undo/redo (#30).
  void discardFragment(String fragmentId) {
    if (_findFragment(fragmentId) == null) return;
    _service.removeFragment(fragmentId);
    _suggestions.remove(fragmentId);
    _manualAssignments.remove(fragmentId);
    _serverProvenanceByFragment.remove(fragmentId);
    _dirty = true;
    _notify();
  }

  /// Aplica cambios hechos en la pantalla de vista previa/corrección (#217)
  /// sin perder los fragmentos ni las asignaciones de la libreta.
  void applyFieldOverrides(Map<String, Object?> overrides) {
    if (overrides.isEmpty) return;
    _service.setFieldValues(overrides, source: NoteValueSource.manual);
    _dirty = true;
    _notify();
  }

  void reassign(String fragmentId, String? fieldKey) {
    if (_findFragment(fragmentId) == null) return;
    _service.assignToField(fragmentId, fieldKey);
    if (fieldKey == null) {
      _manualAssignments.remove(fragmentId);
    } else {
      _manualAssignments.add(fragmentId);
    }
    _dirty = true;
    _notify();
  }

  bool undo() {
    final changed = _service.undo();
    if (changed) {
      _suggestions.clear();
      _manualAssignments.clear();
      _dirty = true;
      _notify();
    }
    return changed;
  }

  bool redo() {
    final changed = _service.redo();
    if (changed) {
      _suggestions.clear();
      _manualAssignments.clear();
      _dirty = true;
      _notify();
    }
    return changed;
  }

  NoteFragment? _findFragment(String fragmentId) {
    for (final item in fragments) {
      if (item.id == fragmentId) return item;
    }
    return null;
  }

  NoteAutosaveDraft buildDraft({
    required String title,
    required String patientId,
    String? encounterId,
    required NoteStatus status,
    bool includeSourceNoteId = true,
  }) {
    final now = DateTime.now().toUtc();
    return NoteAutosaveDraft(
      sourceNoteId: includeSourceNoteId ? note.id : null,
      patientId: patientId,
      encounterId: encounterId,
      templateId: template.templateId,
      templateVersion: template.version,
      title: title.trim(),
      status: status,
      values: note.values,
      fragments: fragments,
      updatedAt: now,
    );
  }

  Future<void> save({
    required NoteRepository repository,
    required NoteDraftStore? draftStore,
    required String title,
    required String patientId,
    String? encounterId,
    required NoteStatus status,
  }) async {
    final now = DateTime.now().toUtc();
    final updated = note.copyWith(
      title: title.trim(),
      patientId: patientId,
      encounterId: encounterId,
      status: status,
      values: note.values,
      updatedAt: now,
    );
    await repository.saveNoteWithFragments(updated, fragments);
    await draftStore?.clearDraft();
    _dirty = false;
  }

  void _setError(String message) {
    _error = message;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
