// ignore_for_file: prefer_initializing_formals

import '../../ai/field_mapping.dart';
import '../../storage/uuid_v7.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../../templates/validation/template_validator.dart';

/// Sesión de edición de la libreta con undo/redo.
///
/// `NoteFieldValue` sigue siendo el valor canónico. Para campos `text` y
/// `multiline`, el servicio reconstruye el valor concatenando los fragmentos
/// asignados. Para campos tipados, el fragmento queda como procedencia y solo
/// se actualiza el valor si el texto valida contra el tipo.
class NoteFragmentService {
  NoteFragmentService({
    required Note note,
    required TemplateVersion version,
    required List<NoteFragment> fragments,
  })  : _note = note,
        _version = version,
        _fragments = List<NoteFragment>.from(fragments) {
    _ensureManualFragments();
    _rebuildFields();
  }

  static const int _maxHistory = 50;

  Note _note;
  final TemplateVersion _version;
  List<NoteFragment> _fragments;
  final List<_FragmentSnapshot> _undoStack = [];
  final List<_FragmentSnapshot> _redoStack = [];
  final Set<String> _needsReview = {};

  Note get note => _note;
  List<NoteFragment> get fragments => List.unmodifiable(_fragments);

  /// Sugiere valores de campo a partir de los fragmentos actuales usando el
  /// backend heurístico on-device (#29).
  Future<FieldMapResult> suggestFields({FieldMapBackend? backend}) {
    return (backend ?? const HeuristicFieldMapBackend()).map(
      FieldMapRequest(fragments: fragments, template: _version),
    );
  }
  Set<String> get needsReview => Set.unmodifiable(_needsReview);
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  void assignToField(String fragmentId, String? fieldKey) {
    final index = _indexOf(fragmentId);
    _pushSnapshot();
    _fragments[index] = _fragments[index].copyWith(
      fieldKey: fieldKey,
      clearFieldKey: fieldKey == null,
      revision: _fragments[index].revision + 1,
      updatedAt: _now(),
    );
    _rebuildFields();
  }

  void clearField(String fragmentId) => assignToField(fragmentId, null);

  void editText(String fragmentId, String text) {
    if (text.trim().isEmpty) {
      throw ArgumentError('El texto del fragmento no puede estar vacío.');
    }
    final index = _indexOf(fragmentId);
    _pushSnapshot();
    _fragments[index] = _fragments[index].copyWith(
      text: text,
      revision: _fragments[index].revision + 1,
      updatedAt: _now(),
    );
    _rebuildFields();
  }

  void reorder(List<String> fragmentIds) {
    if (fragmentIds.length != _fragments.length) {
      throw ArgumentError('reorder requiere todos los fragmentos de la nota.');
    }
    final byId = {for (final f in _fragments) f.id: f};
    if (fragmentIds.any((id) => !byId.containsKey(id))) {
      throw ArgumentError('reorder contiene un fragmento desconocido.');
    }
    _pushSnapshot();
    final now = _now();
    _fragments = [
      for (var i = 0; i < fragmentIds.length; i++)
        byId[fragmentIds[i]]!.copyWith(
          orderIndex: i,
          revision: byId[fragmentIds[i]]!.revision + 1,
          updatedAt: now,
        ),
    ];
    _rebuildFields();
  }

  void merge(List<String> fragmentIds) {
    if (fragmentIds.length < 2) {
      throw ArgumentError('merge requiere al menos dos fragmentos.');
    }
    final selected = [
      for (final id in fragmentIds) _fragments[_indexOf(id)],
    ]..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));

    final sameField = selected.every((f) => f.fieldKey == selected.first.fieldKey);
    final sameSource = selected.every((f) => f.source == selected.first.source);
    final minOrder = selected.map((f) => f.orderIndex).reduce(
          (a, b) => a < b ? a : b,
        );
    final merged = NoteFragment(
      id: UuidV7.generate(),
      noteId: _note.id,
      text: selected.map((f) => f.text).join('\n'),
      startOffset: selected.first.startOffset,
      endOffset: selected.last.endOffset,
      source: sameSource ? selected.first.source : NoteFragmentSource.manual,
      confidence: 1.0,
      fieldKey: sameField ? selected.first.fieldKey : null,
      bbox: selected.first.bbox,
      page: selected.first.page,
      orderIndex: minOrder,
      revision: 1,
      createdAt: _now(),
      updatedAt: _now(),
    );

    _pushSnapshot();
    final ids = selected.map((f) => f.id).toSet();
    _fragments = [
      for (final f in _fragments)
        if (!ids.contains(f.id)) f,
      merged,
    ]..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
    _reindex();
    _rebuildFields();
  }

  void split(String fragmentId, int offset) {
    final index = _indexOf(fragmentId);
    final original = _fragments[index];
    if (original.text.length < 2) {
      throw ArgumentError('El fragmento es demasiado corto para dividirlo.');
    }
    final clamped = offset.clamp(1, original.text.length - 1).toInt();
    final firstText = original.text.substring(0, clamped).trim();
    final secondText = original.text.substring(clamped).trim();
    if (firstText.isEmpty || secondText.isEmpty) {
      throw ArgumentError('El punto de división deja una mitad vacía.');
    }

    final now = _now();
    final second = NoteFragment(
      id: UuidV7.generate(),
      noteId: _note.id,
      text: secondText,
      startOffset: original.startOffset == null
          ? null
          : original.startOffset! + clamped,
      endOffset: original.endOffset,
      source: original.source,
      confidence: original.confidence,
      fieldKey: original.fieldKey,
      bbox: original.bbox,
      page: original.page,
      orderIndex: original.orderIndex + 1,
      revision: 1,
      createdAt: now,
      updatedAt: now,
    );

    _pushSnapshot();
    _fragments[index] = original.copyWith(
      text: firstText,
      endOffset: original.startOffset == null
          ? null
          : original.startOffset! + clamped,
      revision: original.revision + 1,
      updatedAt: now,
    );
    _fragments.insert(index + 1, second);
    _reindex();
    _rebuildFields();
  }

  bool undo() {
    if (_undoStack.isEmpty) return false;
    final current = _snapshot();
    final previous = _undoStack.removeLast();
    _redoStack.add(current);
    _restore(previous);
    return true;
  }

  bool redo() {
    if (_redoStack.isEmpty) return false;
    final current = _snapshot();
    final next = _redoStack.removeLast();
    _undoStack.add(current);
    _restore(next);
    return true;
  }

  void _restore(_FragmentSnapshot snapshot) {
    _note = snapshot.note;
    _fragments = List<NoteFragment>.from(snapshot.fragments);
    _needsReview
      ..clear()
      ..addAll(snapshot.needsReview);
  }

  _FragmentSnapshot _snapshot() => _FragmentSnapshot(
        note: _note,
        fragments: List<NoteFragment>.from(_fragments),
        needsReview: Set<String>.from(_needsReview),
      );

  void _pushSnapshot() {
    _undoStack.add(_snapshot());
    if (_undoStack.length > _maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  int _indexOf(String fragmentId) {
    final index = _fragments.indexWhere((f) => f.id == fragmentId);
    if (index < 0) {
      throw ArgumentError('Fragmento desconocido: $fragmentId');
    }
    return index;
  }

  void _reindex() {
    final now = _now();
    for (var i = 0; i < _fragments.length; i++) {
      if (_fragments[i].orderIndex != i) {
        _fragments[i] = _fragments[i].copyWith(
          orderIndex: i,
          revision: _fragments[i].revision + 1,
          updatedAt: now,
        );
      }
    }
  }

  /// Asegura que cada valor de texto existente tenga un fragmento manual.
  void _ensureManualFragments() {
    final now = _now();
    var nextOrder = _fragments.isEmpty
        ? 0
        : _fragments.map((f) => f.orderIndex).reduce((a, b) => a > b ? a : b) + 1;

    for (final value in _note.values) {
      final text = value.value;
      if (text is! String || text.trim().isEmpty) continue;
      final exists = _fragments.any(
        (f) =>
            f.fieldKey == value.fieldKey &&
            !f.isDeleted &&
            f.text.trim() == text.trim(),
      );
      if (exists) continue;
      _fragments.add(
        NoteFragment(
          id: UuidV7.generate(),
          noteId: _note.id,
          text: text,
          source: _fragmentSourceFor(value.source),
          confidence: 1.0,
          fieldKey: value.fieldKey,
          orderIndex: nextOrder++,
          revision: 0,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
  }

  void _rebuildFields() {
    final fieldsByKey = {for (final f in _version.fields) f.key: f};
    final fragmentsByField = <String, List<NoteFragment>>{};
    for (final fragment in _fragments) {
      if (fragment.isDeleted || fragment.fieldKey == null) continue;
      fragmentsByField.putIfAbsent(fragment.fieldKey!, () => []).add(fragment);
    }
    for (final list in fragmentsByField.values) {
      list.sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
    }

    final updatedValues = <NoteFieldValue>[];
    final seen = <String>{};
    for (final value in _note.values) {
      final field = fieldsByKey[value.fieldKey];
      final assigned = fragmentsByField[value.fieldKey] ?? const [];
      seen.add(value.fieldKey);

      if (field == null) {
        updatedValues.add(value);
        continue;
      }

      if (field.type == FieldType.text || field.type == FieldType.multiline) {
        if (assigned.isEmpty) {
          updatedValues.add(value);
          continue;
        }
        final text = assigned
            .map((f) => f.text.trim())
            .where((t) => t.isNotEmpty)
            .join(field.type == FieldType.multiline ? '\n' : ' ');
        updatedValues.add(
          NoteFieldValue(
            fieldKey: field.key,
            fieldType: field.type,
            value: text,
            source: _valueSourceFor(assigned),
          ),
        );
        continue;
      }

      if (assigned.length == 1) {
        final parsed = _parseTyped(field, assigned.single.text);
        if (parsed != null) {
          updatedValues.add(
            NoteFieldValue(
              fieldKey: field.key,
              fieldType: field.type,
              value: parsed,
              source: _valueSourceFor(assigned),
            ),
          );
          _needsReview.remove(field.key);
          continue;
        }
        _needsReview.add(field.key);
      } else if (assigned.length > 1) {
        _needsReview.add(field.key);
      }
      updatedValues.add(value);
    }

    // Campos con fragmentos pero sin valor previo en la nota.
    for (final entry in fragmentsByField.entries) {
      if (seen.contains(entry.key)) continue;
      final field = fieldsByKey[entry.key];
      if (field == null) continue;
      if (field.type == FieldType.text || field.type == FieldType.multiline) {
        final text = entry.value
            .map((f) => f.text.trim())
            .where((t) => t.isNotEmpty)
            .join(field.type == FieldType.multiline ? '\n' : ' ');
        if (text.isNotEmpty) {
          updatedValues.add(
            NoteFieldValue(
              fieldKey: field.key,
              fieldType: field.type,
              value: text,
              source: _valueSourceFor(entry.value),
            ),
          );
        }
      }
    }

    _note = _note.copyWith(
      values: updatedValues,
      updatedAt: _now(),
    );
  }

  Object? _parseTyped(FieldDefinition field, String raw) {
    final text = raw.trim();
    switch (field.type) {
      case FieldType.number:
        final parsed = num.tryParse(text.replaceAll(',', '.'));
        if (parsed == null) return null;
        return NoteValidator.validateTypedValue(field, parsed) == null
            ? parsed
            : null;
      case FieldType.date:
      case FieldType.datetime:
      case FieldType.select:
        return NoteValidator.validateTypedValue(field, text) == null
            ? text
            : null;
      case FieldType.boolean:
        final normalized = text.toLowerCase();
        if (normalized == 'si' || normalized == 'sí' || normalized == 'true') {
          return true;
        }
        if (normalized == 'no' || normalized == 'false') return false;
        return null;
      case FieldType.text:
      case FieldType.multiline:
      case FieldType.multiselect:
        return null;
    }
  }

  NoteFragmentSource _fragmentSourceFor(NoteValueSource source) {
    switch (source) {
      case NoteValueSource.manual:
        return NoteFragmentSource.manual;
      case NoteValueSource.asr:
        return NoteFragmentSource.asr;
      case NoteValueSource.ocr:
        return NoteFragmentSource.ocr;
      case NoteValueSource.pdfImport:
        return NoteFragmentSource.pdfImport;
    }
  }

  NoteValueSource _valueSourceFor(List<NoteFragment> fragments) {
    final sources = fragments.map((f) => f.source).toSet();
    if (sources.length != 1) return NoteValueSource.manual;
    switch (sources.single) {
      case NoteFragmentSource.manual:
        return NoteValueSource.manual;
      case NoteFragmentSource.asr:
        return NoteValueSource.asr;
      case NoteFragmentSource.ocr:
        return NoteValueSource.ocr;
      case NoteFragmentSource.pdfImport:
      case NoteFragmentSource.docxImport:
        return NoteValueSource.pdfImport;
    }
  }

  DateTime _now() => DateTime.now().toUtc();
}

class _FragmentSnapshot {
  const _FragmentSnapshot({
    required this.note,
    required this.fragments,
    required this.needsReview,
  });

  final Note note;
  final List<NoteFragment> fragments;
  final Set<String> needsReview;
}
