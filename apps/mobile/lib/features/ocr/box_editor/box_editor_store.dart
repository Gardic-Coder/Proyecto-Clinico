import 'dart:convert';

import '../../../platform/secure/secure_store.dart';
import 'editable_box.dart';

/// Persistencia de las coordenadas normalizadas del editor de recuadros.
abstract interface class BoxEditorStore {
  Future<void> save(String documentId, List<EditableBox> boxes);

  Future<List<EditableBox>?> load(String documentId);

  Future<void> delete(String documentId);
}

/// Guarda el estado en el almacén seguro de la plataforma (Keystore/Keychain).
///
/// El texto OCR es potencialmente clínico, por eso no se usa
/// `SharedPreferences` ni `localStorage`. En web el almacén por defecto es
/// efímero hasta que #250/#256 habiliten la persistencia no extraíble.
class SecureBoxEditorStore implements BoxEditorStore {
  SecureBoxEditorStore(this._keyValueStore);

  static const String keyPrefix = 'mednexo.ocr.boxes.v1.';

  final SecretKeyValueStore _keyValueStore;

  static String storageKeyFor(String documentId) => '$keyPrefix$documentId';

  @override
  Future<void> save(String documentId, List<EditableBox> boxes) {
    final payload = jsonEncode({
      'version': 1,
      'boxes': boxes.map((box) => box.toJson()).toList(growable: false),
    });
    return _keyValueStore.write(storageKeyFor(documentId), payload);
  }

  @override
  Future<List<EditableBox>?> load(String documentId) async {
    final raw = await _keyValueStore.read(storageKeyFor(documentId));
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final boxesRaw = decoded['boxes'];
      if (boxesRaw is! List) return null;
      return boxesRaw
          .whereType<Map>()
          .map((rawBox) => EditableBox.fromJson(
                Map<String, dynamic>.from(rawBox),
              ))
          .toList(growable: false);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  @override
  Future<void> delete(String documentId) =>
      _keyValueStore.delete(storageKeyFor(documentId));
}

/// Implementación en memoria para tests y previsualizaciones.
class InMemoryBoxEditorStore implements BoxEditorStore {
  final Map<String, List<EditableBox>> _boxes = {};

  @override
  Future<void> save(String documentId, List<EditableBox> boxes) async {
    _boxes[documentId] = List<EditableBox>.of(boxes);
  }

  @override
  Future<List<EditableBox>?> load(String documentId) async {
    final boxes = _boxes[documentId];
    return boxes == null ? null : List<EditableBox>.of(boxes);
  }

  @override
  Future<void> delete(String documentId) async {
    _boxes.remove(documentId);
  }
}
