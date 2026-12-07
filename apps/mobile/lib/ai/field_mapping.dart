import '../patients/models/patient.dart';
import '../templates/models/field_type.dart';
import '../templates/models/note_fragment.dart';
import '../templates/models/template_models.dart';
import 'heuristic_field_mapper.dart';
import 'local_deid.dart';

/// Capacidades de un backend de mapeo de campos.
///
/// La selección por capacidad permite que #58 elija el backend disponible en
/// cada plataforma: heurístico siempre, semántico local si hay modelos y
/// servidor solo con texto ya seudonimizado (#210/#230).
enum FieldMapCapability { heuristic, semanticLocal, server }

/// Fragmentos de una nota y plantilla sobre los que ejecutar el mapeo.
class FieldMapRequest {
  const FieldMapRequest({
    required this.fragments,
    required this.template,
    this.patientId,
    this.patient,
  });

  final List<NoteFragment> fragments;
  final TemplateVersion template;
  final String? patientId;
  final Patient? patient;
}

/// Sugerencia de valor para un campo, con procedencia y confianza.
///
/// El `sourceSpan` es global al texto concatenado de los fragmentos. Si la
/// sugerencia cae dentro de un fragmento, `fragmentId` indica cuál.
class FieldMapSuggestion {
  const FieldMapSuggestion({
    required this.fieldKey,
    required this.value,
    required this.confidence,
    required this.strategy,
    this.fragmentId,
    this.sourceSpan,
  });

  final String fieldKey;
  final Object value;
  final double confidence;
  final String strategy;
  final String? fragmentId;
  final SourceSpan? sourceSpan;

  static const double reviewThreshold = 0.70;

  bool get needsReview => confidence < reviewThreshold;
}

/// Resultado completo del mapeo por fragmentos.
class FieldMapResult {
  const FieldMapResult({
    required this.suggestions,
    required this.unmappedFragments,
    required this.latencyUs,
    required this.backendId,
  });

  final List<FieldMapSuggestion> suggestions;
  final List<NoteFragment> unmappedFragments;
  final int latencyUs;
  final String backendId;

  double get latencyMs => latencyUs / 1000.0;

  Map<String, FieldMapSuggestion> get byField => {
        for (final suggestion in suggestions) suggestion.fieldKey: suggestion,
      };
}

/// Contrato común para los backends de mapeo (heurístico, semántico o servidor).
///
/// #216 puede implementar esta interfaz para el clasificador en cascada y #58
/// para la selección por catálogo de capacidades.
abstract class FieldMapBackend {
  String get id;

  Set<FieldMapCapability> get capabilities;

  /// `true` si el backend envía texto fuera del dispositivo.
  bool get requiresNetwork;

  Future<FieldMapResult> map(FieldMapRequest request);
}

/// Mapeador determinista on-device. Es el backend por defecto en Android, iOS y
/// PWA: no usa modelos, red ni APIs nativas.
class HeuristicFieldMapBackend implements FieldMapBackend {
  const HeuristicFieldMapBackend();

  @override
  String get id => 'heuristic-v1';

  @override
  Set<FieldMapCapability> get capabilities => const {FieldMapCapability.heuristic};

  @override
  bool get requiresNetwork => false;

  @override
  Future<FieldMapResult> map(FieldMapRequest request) async {
    final watch = Stopwatch()..start();
    final ordered = request.fragments
        .where((f) => !f.isDeleted && f.text.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));

    final buffer = StringBuffer();
    final ranges = <_FragmentRange>[];
    for (var i = 0; i < ordered.length; i++) {
      if (i > 0) buffer.write('\n');
      final start = buffer.length;
      buffer.write(ordered[i].text);
      ranges.add(_FragmentRange(ordered[i], start, buffer.length));
    }
    final text = buffer.toString();

    final spec = templateSpecFromVersion(request.template);
    final mapped = const HeuristicFieldMapper().mapText(
      text: text,
      template: spec,
    );

    final suggestions = <FieldMapSuggestion>[];
    final claimed = <String>{};

    for (final suggestion in mapped.suggestions.values) {
      final range = _rangeFor(ranges, suggestion.sourceSpan);
      suggestions.add(
        FieldMapSuggestion(
          fieldKey: suggestion.fieldKey,
          value: suggestion.value,
          confidence: suggestion.confidence,
          strategy: suggestion.strategy,
          fragmentId: range?.fragment.id,
          sourceSpan: suggestion.sourceSpan,
        ),
      );
      claimed.add(suggestion.fieldKey);
    }

    _addIdentityFallbacks(
      text: text,
      ranges: ranges,
      fields: spec.fields,
      claimed: claimed,
      suggestions: suggestions,
    );

    final covered = <String>{};
    for (final suggestion in suggestions) {
      final span = suggestion.sourceSpan;
      if (span == null) continue;
      for (final range in ranges) {
        if (span.end > range.start && span.start < range.end) {
          covered.add(range.fragment.id);
        }
      }
    }
    final unmapped = [
      for (final range in ranges)
        if (!covered.contains(range.fragment.id)) range.fragment,
    ];

    watch.stop();
    return FieldMapResult(
      suggestions: suggestions,
      unmappedFragments: unmapped,
      latencyUs: watch.elapsedMicroseconds,
      backendId: id,
    );
  }

  void _addIdentityFallbacks({
    required String text,
    required List<_FragmentRange> ranges,
    required List<TemplateFieldSpec> fields,
    required Set<String> claimed,
    required List<FieldMapSuggestion> suggestions,
  }) {
    if (text.trim().isEmpty) return;
    final detected = LocalDeid.detect(text);
    if (detected.isEmpty) return;

    final usedStarts = <int>{};
    for (final field in fields) {
      if (claimed.contains(field.key)) continue;
      final role = _identityRoleFor(field);
      if (role == null) continue;

      for (final span in detected) {
        if (usedStarts.contains(span.start)) continue;
        if (!role.types.contains(span.type)) continue;
        final range = _rangeFor(
          ranges,
          SourceSpan(start: span.start, end: span.end, rawText: span.value),
        );
        suggestions.add(
          FieldMapSuggestion(
            fieldKey: field.key,
            value: span.value,
            confidence: role.confidence,
            strategy: 'identity_regex',
            fragmentId: range?.fragment.id,
            sourceSpan: SourceSpan(
              start: span.start,
              end: span.end,
              rawText: span.value,
            ),
          ),
        );
        usedStarts.add(span.start);
        claimed.add(field.key);
        break;
      }
    }
  }
}

/// Selecciona el primer backend compatible con las capacidades pedidas.
///
/// Por defecto prefiere el heurístico; los backends de red quedan excluidos
/// salvo que el llamador los habilite explícitamente.
class FieldMapService {
  FieldMapService({required List<FieldMapBackend> backends})
      : _backends = List<FieldMapBackend>.unmodifiable(backends);

  final List<FieldMapBackend> _backends;

  FieldMapBackend? select({
    List<FieldMapCapability> preferred = const [FieldMapCapability.heuristic],
    bool allowNetwork = false,
  }) {
    for (final capability in preferred) {
      for (final backend in _backends) {
        if (!backend.capabilities.contains(capability)) continue;
        if (backend.requiresNetwork && !allowNetwork) continue;
        return backend;
      }
    }
    return null;
  }

  Future<FieldMapResult> map(
    FieldMapRequest request, {
    List<FieldMapCapability> preferred = const [FieldMapCapability.heuristic],
    bool allowNetwork = false,
  }) {
    final backend = select(preferred: preferred, allowNetwork: allowNetwork);
    if (backend == null) {
      throw StateError('No hay backend de mapeo compatible disponible.');
    }
    return backend.map(request);
  }
}

/// Convierte el contrato de plantilla de producción al contrato ligero del
/// mapeador heurístico.
TemplateSpec templateSpecFromVersion(TemplateVersion version) {
  return TemplateSpec(
    id: version.id,
    title: version.title,
    sections: {
      for (final section in version.orderedSections) section.key: section.title,
    },
    fields: [
      for (final field in version.orderedFields)
        TemplateFieldSpec(
          key: field.key,
          label: field.label,
          type: _fieldTypeFromProduction(field.type),
          sectionKey: field.sectionKey,
          unit: field.unit,
          options: [
            for (final option in field.options)
              FieldOptionSpec(
                value: option.value,
                label: option.label,
                synonyms: option.synonyms,
              ),
          ],
          min: field.validation?.min,
          max: field.validation?.max,
          aiHints: field.aiHints,
        ),
    ],
  );
}

TemplateFieldType _fieldTypeFromProduction(FieldType type) {
  return switch (type) {
    FieldType.text => TemplateFieldType.text,
    FieldType.multiline => TemplateFieldType.multiline,
    FieldType.number => TemplateFieldType.number,
    FieldType.date || FieldType.datetime => TemplateFieldType.date,
    FieldType.select => TemplateFieldType.select,
    FieldType.boolean => TemplateFieldType.boolean,
    FieldType.multiselect => TemplateFieldType.multiselect,
  };
}

class _FragmentRange {
  const _FragmentRange(this.fragment, this.start, this.end);

  final NoteFragment fragment;
  final int start;
  final int end;
}

_FragmentRange? _rangeFor(List<_FragmentRange> ranges, SourceSpan span) {
  for (final range in ranges) {
    if (span.start >= range.start && span.end <= range.end) return range;
  }
  for (final range in ranges) {
    if (span.end > range.start && span.start < range.end) return range;
  }
  return null;
}

class _IdentityRole {
  const _IdentityRole(this.types, this.confidence);

  final Set<String> types;
  final double confidence;
}

_IdentityRole? _identityRoleFor(TemplateFieldSpec field) {
  if (field.type != TemplateFieldType.text &&
      field.type != TemplateFieldType.multiline) {
    return null;
  }
  final norm = HeuristicFieldMapper.normalize('${field.key} ${field.label}');
  if (norm.contains('institucion') ||
      norm.contains('empresa') ||
      norm.contains('hospital') ||
      norm.contains('clinica') ||
      norm.contains('laboratorio') ||
      norm.contains('medicamento') ||
      norm.contains('diagnostico') ||
      norm.contains('examen') ||
      norm.contains('alergia') ||
      norm.contains('antecedente')) {
    return null;
  }

  if (RegExp(r'\b(cedula|documento|identificacion|dni|expediente)\b')
      .hasMatch(norm)) {
    return const _IdentityRole({'CEDULA', 'RIF', 'ID'}, 0.86);
  }
  if (RegExp(r'\b(historia\s+clinica|historia\s+numero|historia\s+n|hc)\b')
      .hasMatch(norm)) {
    return const _IdentityRole({'ID'}, 0.82);
  }
  if (RegExp(r'\b(nombre|apellido|paciente)\b').hasMatch(norm)) {
    return const _IdentityRole({'PERSON'}, 0.68);
  }
  if (RegExp(r'\b(telefono|celular|whatsapp)\b').hasMatch(norm)) {
    return const _IdentityRole({'TELEFONO'}, 0.84);
  }
  if (RegExp(r'\b(correo|email)\b').hasMatch(norm)) {
    return const _IdentityRole({'EMAIL'}, 0.88);
  }
  if (RegExp(r'\b(direccion|domicilio)\b').hasMatch(norm)) {
    return const _IdentityRole({'DIRECCION', 'LOC'}, 0.82);
  }
  return null;
}
