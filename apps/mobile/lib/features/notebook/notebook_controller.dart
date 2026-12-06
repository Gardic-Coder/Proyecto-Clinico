import 'package:flutter/foundation.dart';

import '../../ai/field_mapping.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../../notes/services/note_fragment_service.dart';

/// Estado de la libreta inteligente: fragmentos, mapeo, reasignación y
/// undo/redo. No conoce widgets ni almacenamiento; la pantalla inyecta el
/// backend heurístico y persiste con los contratos de `clinical_storage`.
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
  final FieldMapBackend _backend;
  final NoteFragmentService _service;
  final Map<String, FieldMapSuggestion> _suggestions = {};
  final Set<String> _manualAssignments = {};

  FieldMapResult? _lastMap;
  bool _busy = false;
  bool _dirty = false;
  bool _disposed = false;
  String? _error;

  List<NoteFragment> get fragments => _service.fragments;
  Note get note => _service.note;
  Set<String> get needsReview => _service.needsReview;
  FieldMapResult? get lastMap => _lastMap;
  bool get busy => _busy;
  bool get dirty => _dirty;
  String? get error => _error;
  bool get canUndo => _service.canUndo;
  bool get canRedo => _service.canRedo;

  int get assignedCount =>
      fragments.where((f) => !f.isDeleted && f.fieldKey != null).length;

  int get reviewCount {
    var count = 0;
    for (final fragment in fragments) {
      if (fragment.isDeleted) continue;
      if (fragmentNeedsReview(fragment)) count++;
    }
    return count;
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

  bool fragmentNeedsReview(NoteFragment fragment) {
    if (fragment.fieldKey == null) return true;
    if (_manualAssignments.contains(fragment.id)) return false;
    final suggestion = _suggestions[fragment.id];
    if (suggestion != null) return suggestion.needsReview;
    return needsReview.contains(fragment.fieldKey);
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

  /// Ejecuta el mapeo sobre los fragmentos actuales y asigna automáticamente
  /// las sugerencias que superan el umbral de revisión.
  Future<void> analyze() async {
    if (_busy) return;
    _busy = true;
    _error = null;
    _notify();
    try {
      final result = await _service.suggestFields(backend: _backend);
      _lastMap = result;
      _suggestions.clear();
      final assignments = <String, String?>{};
      for (final suggestion in result.suggestions) {
        final fragmentId = suggestion.fragmentId;
        if (fragmentId == null) continue;
        final previous = _suggestions[fragmentId];
        if (previous == null || suggestion.confidence > previous.confidence) {
          _suggestions[fragmentId] = suggestion;
        }
        if (suggestion.confidence >= FieldMapSuggestion.reviewThreshold) {
          assignments[fragmentId] = suggestion.fieldKey;
        }
      }
      if (assignments.isNotEmpty) {
        assignments.removeWhere(
          (fragmentId, _) => _manualAssignments.contains(fragmentId),
        );
      }
      if (assignments.isNotEmpty) {
        _service.applyFieldAssignments(assignments);
        _dirty = true;
      }
    } catch (e) {
      _error = 'No se pudo ejecutar el mapeo: $e';
    } finally {
      _busy = false;
      _notify();
    }
  }

  void reassign(String fragmentId, String? fieldKey) {
    NoteFragment? fragment;
    for (final item in fragments) {
      if (item.id == fragmentId) {
        fragment = item;
        break;
      }
    }
    if (fragment == null) return;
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
