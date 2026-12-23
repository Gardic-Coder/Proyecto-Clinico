import 'dart:async';

import '../../calculators/models/calculator_definition.dart';
import '../../calculators/registry/calculator_registry.dart';
import '../../patients/models/patient.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../../templates/registry/template_registry.dart';

/// Evento de telemetría estrictamente PII-free para la búsqueda global (#157).
///
/// Nunca incluye el texto buscado, títulos de notas ni nombres de pacientes.
class GlobalSearchTelemetryEvent {
  const GlobalSearchTelemetryEvent({
    required this.notesCount,
    required this.patientsCount,
    required this.templatesCount,
    required this.calculatorsCount,
    required this.latencyMs,
    required this.usedSemantic,
    required this.usedInMemoryFallback,
  });

  final int notesCount;
  final int patientsCount;
  final int templatesCount;
  final int calculatorsCount;
  final int latencyMs;
  final bool usedSemantic;
  final bool usedInMemoryFallback;

  Map<String, Object> toJson() => <String, Object>{
        'event': 'global_search_executed',
        'notes_count': notesCount,
        'patients_count': patientsCount,
        'templates_count': templatesCount,
        'calculators_count': calculatorsCount,
        'latency_ms': latencyMs,
        'used_semantic': usedSemantic,
        'used_in_memory_fallback': usedInMemoryFallback,
      };
}

typedef GlobalSearchTelemetrySink = void Function(
  GlobalSearchTelemetryEvent event,
);

/// Buscador semántico opcional respaldado por DLC/ONNX cuando está instalado.
typedef SemanticNoteSearcher = Future<List<Note>> Function(
  String query, {
  int limit,
});

/// Resultados agrupados de una búsqueda global unificada (#157).
class GlobalSearchResults {
  const GlobalSearchResults({
    required this.query,
    required this.patients,
    required this.notes,
    required this.templates,
    required this.calculators,
    required this.latencyMs,
    this.usedSemantic = false,
    this.usedInMemoryFallback = false,
    this.semanticNoteIds = const <String>{},
  });

  final String query;
  final List<Patient> patients;
  final List<Note> notes;
  final List<Template> templates;
  final List<CalculatorDefinition> calculators;
  final int latencyMs;
  final bool usedSemantic;
  final bool usedInMemoryFallback;
  final Set<String> semanticNoteIds;

  int get totalCount =>
      patients.length + notes.length + templates.length + calculators.length;

  bool get isEmpty => totalCount == 0;
}

/// Motor unificado de búsqueda global offline (#157).
///
/// - **Android/iOS:** busca en notas (FTS5 cifrado), pacientes (nombre/documento),
///   plantillas (título/descripción/campos) y calculadoras (nombre/categoría).
/// - **DLC opcional:** enriquece las notas con resultados semánticos sin
///   bloquear ni degradar la búsqueda base FTS5.
/// - **PWA/Web:** cuando no existe BD SQLite local, busca sobre las entidades
///   ya descifradas en RAM ([inMemoryNotes] / [inMemoryPatients]), sin crear
///   ningún índice en texto plano en IndexedDB ni `localStorage`.
class GlobalSearchService {
  const GlobalSearchService({
    this.storage,
    this.templateRegistry,
    this.calculatorRegistry,
    this.semanticNoteSearcher,
    this.inMemoryNotes = const <Note>[],
    this.inMemoryPatients = const <Patient>[],
    this.onTelemetry,
  });

  final ClinicalStorage? storage;
  final TemplateRegistry? templateRegistry;
  final CalculatorRegistry? calculatorRegistry;
  final SemanticNoteSearcher? semanticNoteSearcher;
  final List<Note> inMemoryNotes;
  final List<Patient> inMemoryPatients;
  final GlobalSearchTelemetrySink? onTelemetry;

  Future<GlobalSearchResults> search(
    String rawQuery, {
    int limitPerGroup = 10,
    bool enableSemantic = true,
  }) async {
    final watch = Stopwatch()..start();
    final query = rawQuery.trim();
    if (query.isEmpty) {
      watch.stop();
      return GlobalSearchResults(
        query: '',
        patients: const <Patient>[],
        notes: const <Note>[],
        templates: const <Template>[],
        calculators: const <CalculatorDefinition>[],
        latencyMs: watch.elapsedMilliseconds,
      );
    }

    final normalized = _normalize(query);
    final noteRepo = storage?.noteRepository;
    final patientRepo = storage?.patientRepository;
    final usedInMemory = noteRepo == null && patientRepo == null;

    // 1. Notas: FTS5 local en nativo o descifrado en RAM en PWA.
    final List<Note> ftsNotes;
    if (noteRepo != null) {
      ftsNotes = await noteRepo.searchNotes(query, limit: limitPerGroup);
    } else {
      ftsNotes = _searchInMemoryNotes(normalized, limitPerGroup);
    }

    // 2. Pacientes: FTS5/SQL local o RAM en PWA (excluye placeholder).
    final List<Patient> patients;
    if (patientRepo != null) {
      patients = await patientRepo.searchPatients(
        query,
        limit: limitPerGroup,
        includePlaceholder: false,
      );
    } else {
      patients = _searchInMemoryPatients(normalized, limitPerGroup);
    }

    // 3. Plantillas (nombre, descripción y etiquetas de campos).
    final templates = _searchTemplates(normalized, limitPerGroup);

    // 4. Calculadoras (nombre, descripción y categoría).
    final calculators = _searchCalculators(normalized, limitPerGroup);

    // 5. Enriquecimiento semántico opcional cuando DLC está activo.
    var mergedNotes = List<Note>.of(ftsNotes);
    final semanticIds = <String>{};
    var usedSemantic = false;
    final semantic = semanticNoteSearcher;
    if (enableSemantic && semantic != null) {
      try {
        final extra = await semantic(query, limit: limitPerGroup)
            .timeout(const Duration(milliseconds: 220));
        if (extra.isNotEmpty) {
          usedSemantic = true;
          final seen = {for (final n in mergedNotes) n.id};
          for (final note in extra) {
            if (seen.add(note.id)) {
              mergedNotes.add(note);
              semanticIds.add(note.id);
              if (mergedNotes.length >= limitPerGroup) break;
            }
          }
        }
      } catch (_) {
        // Fallback silencioso a FTS5: el modo semántico nunca bloquea la búsqueda.
      }
    }

    watch.stop();
    final results = GlobalSearchResults(
      query: query,
      patients: List<Patient>.unmodifiable(patients),
      notes: List<Note>.unmodifiable(mergedNotes),
      templates: List<Template>.unmodifiable(templates),
      calculators: List<CalculatorDefinition>.unmodifiable(calculators),
      latencyMs: watch.elapsedMilliseconds,
      usedSemantic: usedSemantic,
      usedInMemoryFallback: usedInMemory,
      semanticNoteIds: Set<String>.unmodifiable(semanticIds),
    );

    _emitTelemetry(results);
    return results;
  }

  /// Carga notas recientes para el estado inicial sin consulta.
  Future<List<Note>> loadRecentNotes({int limit = 5}) async {
    final noteRepo = storage?.noteRepository;
    if (noteRepo != null) {
      return noteRepo.listNotes(
        limit: limit,
        sortOrder: NoteSortOrder.updatedDesc,
      );
    }
    final active = inMemoryNotes.where((n) => n.deletedAt == null).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return active.take(limit).toList(growable: false);
  }

  List<Note> _searchInMemoryNotes(String normalizedQuery, int limit) {
    final hits = <Note>[];
    for (final note in inMemoryNotes) {
      if (note.deletedAt != null) continue;
      final hay = StringBuffer(_normalize(note.title));
      for (final value in note.values) {
        hay
          ..write(' ')
          ..write(_normalize('${value.value ?? ''}'));
      }
      if (hay.toString().contains(normalizedQuery)) {
        hits.add(note);
        if (hits.length >= limit) break;
      }
    }
    return hits;
  }

  List<Patient> _searchInMemoryPatients(String normalizedQuery, int limit) {
    final hits = <Patient>[];
    for (final patient in inMemoryPatients) {
      if (patient.isDeleted || patient.isPlaceholder) continue;
      final hay = _normalize(
        '${patient.displayName} ${patient.documentNumber ?? ''} ${patient.notes ?? ''}',
      );
      if (hay.contains(normalizedQuery)) {
        hits.add(patient);
        if (hits.length >= limit) break;
      }
    }
    return hits;
  }

  List<Template> _searchTemplates(String normalizedQuery, int limit) {
    final registry = templateRegistry ?? storage?.templateRegistry;
    if (registry == null) return const <Template>[];
    final hits = <Template>[];
    for (final template in registry.all()) {
      final version = template.activeVersion;
      if (version == null) continue;
      final hay = StringBuffer(_normalize(version.title))
        ..write(' ')
        ..write(_normalize(version.description ?? ''));
      for (final field in version.fields) {
        hay
          ..write(' ')
          ..write(_normalize(field.label));
      }
      if (hay.toString().contains(normalizedQuery)) {
        hits.add(template);
        if (hits.length >= limit) break;
      }
    }
    return hits;
  }

  List<CalculatorDefinition> _searchCalculators(
    String normalizedQuery,
    int limit,
  ) {
    final registry = calculatorRegistry ?? storage?.calculatorRegistry;
    if (registry == null) return const <CalculatorDefinition>[];
    final hits = <CalculatorDefinition>[];
    for (final calc in registry.all) {
      final hay = _normalize(
        '${calc.title} ${calc.shortTitle ?? ''} ${calc.description} ${calc.category} ${calc.tags.join(' ')} ${calc.id}',
      );
      if (hay.contains(normalizedQuery)) {
        hits.add(calc);
        if (hits.length >= limit) break;
      }
    }
    return hits;
  }

  void _emitTelemetry(GlobalSearchResults results) {
    final sink = onTelemetry;
    if (sink == null) return;
    try {
      sink(
        GlobalSearchTelemetryEvent(
          notesCount: results.notes.length,
          patientsCount: results.patients.length,
          templatesCount: results.templates.length,
          calculatorsCount: results.calculators.length,
          latencyMs: results.latencyMs,
          usedSemantic: results.usedSemantic,
          usedInMemoryFallback: results.usedInMemoryFallback,
        ),
      );
    } catch (_) {}
  }

  static String _normalize(String input) {
    const replacements = <String, String>{
      'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a',
      'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
      'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
      'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o',
      'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
      'ñ': 'n',
    };
    final lower = input.toLowerCase();
    final buffer = StringBuffer();
    for (var i = 0; i < lower.length; i++) {
      final ch = lower[i];
      buffer.write(replacements[ch] ?? ch);
    }
    return buffer.toString();
  }
}
