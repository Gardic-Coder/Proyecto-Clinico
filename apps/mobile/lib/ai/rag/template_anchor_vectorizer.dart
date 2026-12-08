import 'dart:convert';
import 'dart:typed_data';

import '../../patients/models/patient.dart';
import '../../templates/models/template_anchor.dart';
import '../../templates/models/template_models.dart';
import '../field_mapping.dart';
import '../heuristic_field_mapper.dart';
import '../pii_filter.dart';

/// Backend abstracto de embeddings para vectorizar ejemplos de plantillas (#243).
///
/// - En Android/iOS nativo usa el modelo ONNX local del DLC.
/// - En PWA solo se habilita si el usuario otorgó consentimiento explícito para
///   vectorización en servidor con texto ya seudonimizado.
abstract class AnchorEmbeddingBackend {
  bool get isAvailable;

  Future<Float32List?> embedPassage(String redactedText);
}

/// Almacén en memoria/serializable de vectores de anclas de plantillas personalizadas.
///
/// No persiste texto crudo ni PHI; solo vectores numéricos y metadatos opacos
/// listos para guardarse cifrados junto con la plantilla (SQLCipher / ZK sync).
class AnchorVectorStore {
  final Map<String, Float32List> _vectors = {};

  Float32List? get(String vectorRef) => _vectors[vectorRef];

  bool contains(String vectorRef) => _vectors.containsKey(vectorRef);

  int get length => _vectors.length;

  void put(String vectorRef, Float32List vector) {
    _vectors[vectorRef] = Float32List.fromList(vector);
  }

  void remove(String vectorRef) {
    _vectors.remove(vectorRef);
  }

  Map<String, List<double>> toJson() => {
        for (final entry in _vectors.entries)
          entry.key: entry.value.toList(growable: false),
      };
}

/// Resultado de vectorizar las anclas de una plantilla al guardarla.
class AnchorVectorizationResult {
  const AnchorVectorizationResult({
    required this.anchors,
    required this.vectorizedCount,
    required this.skippedWithoutBackend,
  });

  final List<TemplateAnchor> anchors;
  final int vectorizedCount;
  final bool skippedWithoutBackend;
}

/// Sugerencia editable de objetivo (campo/sección) para un recuadro etiquetado.
class SuggestedAnchorTarget {
  const SuggestedAnchorTarget({
    this.fieldKey,
    this.sectionKey,
    required this.confidence,
  });

  final String? fieldKey;
  final String? sectionKey;
  final double confidence;
}

/// Servicio de asistencia para vectorizar ejemplos de plantillas personalizadas (#243).
///
/// - Aplica [PiiFilter] antes de vectorizar (cero PHI en embeddings o corpus).
/// - Nunca bloquea la creación/guardado si el DLC no está instalado.
/// - Permite recalcular al editar un ejemplo y limpiar el vector al eliminar un ancla.
class TemplateAnchorVectorizer {
  TemplateAnchorVectorizer({
    this.backend,
    AnchorVectorStore? store,
    PiiFilter? piiFilter,
  })  : store = store ?? AnchorVectorStore(),
        _piiFilter = piiFilter ?? PiiFilter();

  final AnchorEmbeddingBackend? backend;
  final AnchorVectorStore store;
  final PiiFilter _piiFilter;

  bool get isVectorizationAvailable => backend?.isAvailable ?? false;

  /// Vectoriza los `exampleText` de todas las anclas con texto de ejemplo.
  ///
  /// Si no hay DLC/backend disponible, devuelve las anclas intactas sin bloquear.
  Future<AnchorVectorizationResult> vectorizeAnchors({
    required String templateId,
    required List<TemplateAnchor> anchors,
    Patient? patient,
  }) async {
    if (!isVectorizationAvailable) {
      return AnchorVectorizationResult(
        anchors: List<TemplateAnchor>.unmodifiable(anchors),
        vectorizedCount: 0,
        skippedWithoutBackend: true,
      );
    }

    final updated = <TemplateAnchor>[];
    var vectorized = 0;

    for (final anchor in anchors) {
      final rawExample = anchor.exampleText?.trim() ?? '';
      if (rawExample.isEmpty) {
        if (anchor.vectorRef != null) {
          store.remove(anchor.vectorRef!);
        }
        updated.add(anchor.copyWith(clearVectorRef: true));
        continue;
      }

      // Redacción obligatoria (#210): cero datos de pacientes en embeddings.
      final redacted = _redactSafe(rawExample, patient: patient);
      if (redacted.isEmpty) {
        updated.add(anchor);
        continue;
      }

      final ref = _vectorRefFor(templateId, anchor.id, redacted);
      if (anchor.vectorRef == ref && store.contains(ref)) {
        updated.add(anchor);
        vectorized++;
        continue;
      }

      try {
        final vec = await backend!.embedPassage(redacted);
        if (vec != null && vec.isNotEmpty) {
          if (anchor.vectorRef != null && anchor.vectorRef != ref) {
            store.remove(anchor.vectorRef!);
          }
          store.put(ref, vec);
          updated.add(anchor.copyWith(vectorRef: ref));
          vectorized++;
          continue;
        }
      } catch (_) {
        // Nunca bloquear el guardado de la plantilla ante fallo de embeddings.
      }
      updated.add(anchor);
    }

    return AnchorVectorizationResult(
      anchors: List<TemplateAnchor>.unmodifiable(updated),
      vectorizedCount: vectorized,
      skippedWithoutBackend: false,
    );
  }

  /// Actualiza el texto de ejemplo de un ancla y recalcula su vector si hay backend.
  Future<TemplateAnchor> updateAnchorExample({
    required String templateId,
    required TemplateAnchor anchor,
    required String? newExampleText,
    Patient? patient,
  }) async {
    final trimmed = newExampleText?.trim() ?? '';
    if (trimmed.isEmpty) {
      if (anchor.vectorRef != null) {
        store.remove(anchor.vectorRef!);
      }
      return anchor.copyWith(clearExampleText: true, clearVectorRef: true);
    }

    final edited = anchor.copyWith(exampleText: trimmed);
    final res = await vectorizeAnchors(
      templateId: templateId,
      anchors: [edited],
      patient: patient,
    );
    return res.anchors.first;
  }

  /// Elimina un ancla de la lista y limpia su vector asociado del almacén.
  List<TemplateAnchor> removeAnchor(
    List<TemplateAnchor> anchors,
    String anchorId,
  ) {
    final result = <TemplateAnchor>[];
    for (final anchor in anchors) {
      if (anchor.id == anchorId) {
        if (anchor.vectorRef != null) {
          store.remove(anchor.vectorRef!);
        }
        continue;
      }
      result.add(anchor);
    }
    return List<TemplateAnchor>.unmodifiable(result);
  }

  /// Sugiere un campo o sección destino a partir del texto de ejemplo del recuadro.
  SuggestedAnchorTarget? suggestTarget(
    String exampleText,
    TemplateVersion template,
  ) {
    final trimmed = exampleText.trim();
    if (trimmed.isEmpty) return null;

    final spec = templateSpecFromVersion(template);
    final mapped = const HeuristicFieldMapper().mapText(
      text: trimmed,
      template: spec,
    );
    if (mapped.suggestions.isNotEmpty) {
      final best = mapped.suggestions.values.reduce(
        (a, b) => a.confidence >= b.confidence ? a : b,
      );
      return SuggestedAnchorTarget(
        fieldKey: best.fieldKey,
        confidence: best.confidence,
      );
    }

    final norm = HeuristicFieldMapper.normalize(trimmed);
    for (final section in template.orderedSections) {
      final normTitle = HeuristicFieldMapper.normalize(section.title);
      if (normTitle.isNotEmpty && norm.contains(normTitle)) {
        return SuggestedAnchorTarget(
          sectionKey: section.key,
          confidence: 0.72,
        );
      }
    }
    return null;
  }

  String _redactSafe(String raw, {Patient? patient}) {
    try {
      return _piiFilter.redact(raw, patient: patient).text.trim();
    } catch (_) {
      return '';
    }
  }

  String _vectorRefFor(String templateId, String anchorId, String redacted) {
    // Hash determinista ligero (FNV-1a 32-bit) sobre el texto ya redactado.
    final bytes = utf8.encode(redacted);
    var hash = 0x811c9dc5;
    for (final b in bytes) {
      hash ^= b;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return 'vec:$templateId:$anchorId:${hash.toRadixString(16)}';
  }
}
