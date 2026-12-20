import '../patients/models/patient.dart';
import '../templates/models/note_fragment.dart';
import '../templates/models/template_models.dart';
import 'field_mapping.dart';
import 'heuristic_field_mapper.dart';
import 'pii_filter.dart';

/// Plan de ejecución de IA del usuario (#216).
///
/// - [light]: solo heurístico determinista on-device (cero red).
/// - [pro]: añade clasificación semántica local (DLC) en Android/iOS con fallback heurístico.
/// - [plus]: habilita además el backend de servidor (si hay red, consentimiento y filtro PII).
enum AiPlan { light, pro, plus }

/// Plataforma de ejecución para la cascada de clasificación.
enum ClassifierPlatform { native, web }

/// Paso ejecutado dentro de la cascada (sin exponer IDs de modelos a la UI).
enum ClassifierTier { heuristic, semanticLocal, server }

/// Política de selección de backends según plan, plataforma, conectividad y DLC.
class ClassifierPolicy {
  const ClassifierPolicy({
    required this.plan,
    required this.platform,
    this.hasDlc = false,
    this.hasNetwork = false,
    this.serverConsent = false,
  });

  final AiPlan plan;
  final ClassifierPlatform platform;
  final bool hasDlc;
  final bool hasNetwork;
  final bool serverConsent;

  /// En PWA nunca se intenta cargar DLC/ONNX.
  bool get allowSemanticLocal =>
      platform == ClassifierPlatform.native &&
      hasDlc &&
      plan != AiPlan.light;

  /// El servidor solo se permite en plan Plus, con red y consentimiento explícito.
  bool get allowServer =>
      plan == AiPlan.plus && hasNetwork && serverConsent;

  /// Orden de preferencia de capacidades para la plataforma/plan actual.
  List<FieldMapCapability> get preferredCapabilities => [
        if (allowServer) FieldMapCapability.server,
        if (allowSemanticLocal) FieldMapCapability.semanticLocal,
        FieldMapCapability.heuristic,
      ];
}

/// Especificación ligera de campo enviada al backend de servidor (#230).
class ServerFieldSpec {
  const ServerFieldSpec({
    required this.key,
    required this.label,
    required this.type,
    this.aiHints = const [],
  });

  final String key;
  final String label;
  final String type;
  final List<String> aiHints;

  Map<String, dynamic> toJson() => {
        'key': key,
        'label': label,
        'type': type,
        if (aiHints.isNotEmpty) 'ai_hints': aiHints,
      };
}

/// Carga útil seudonimizada enviada al servidor: nunca contiene texto crudo.
class ServerFieldMapPayload {
  const ServerFieldMapPayload({
    required this.redactedText,
    required this.templateId,
    required this.templateVersion,
    required this.fields,
  });

  final String redactedText;
  final String templateId;
  final int templateVersion;
  final List<ServerFieldSpec> fields;

  Map<String, dynamic> toJson() => {
        'text': redactedText,
        'template_id': templateId,
        'template_version': templateVersion,
        'fields': [for (final f in fields) f.toJson()],
      };
}

/// Sugerencia devuelta por el endpoint de servidor (#230).
class ServerFieldSuggestion {
  const ServerFieldSuggestion({
    required this.fieldKey,
    required this.value,
    required this.confidence,
    this.spanStart,
    this.spanEnd,
  });

  final String fieldKey;
  final String value;
  final double confidence;
  final int? spanStart;
  final int? spanEnd;
}

/// Cliente abstracto para el endpoint de mapeo complejo en servidor (#230).
abstract class ServerFieldMapClient {
  Future<List<ServerFieldSuggestion>> mapRedacted(
    ServerFieldMapPayload payload,
  );
}

/// Backend de servidor con filtro PII obligatorio (#210) antes de salir del dispositivo.
///
/// Aplica [PiiFilter.redact] de forma fail-closed: si el filtro falla o lanza
/// [PiiFilterException], la llamada remota se bloquea y nunca se envía texto crudo.
class ServerFieldMapBackend implements FieldMapBackend {
  ServerFieldMapBackend({
    required this.client,
    PiiFilter? piiFilter,
  }) : _piiFilter = piiFilter ?? PiiFilter();

  final ServerFieldMapClient client;
  final PiiFilter _piiFilter;

  @override
  String get id => 'server-field-map-v1';

  @override
  Set<FieldMapCapability> get capabilities => const {FieldMapCapability.server};

  @override
  bool get requiresNetwork => true;

  @override
  Future<FieldMapResult> map(FieldMapRequest request) async {
    final watch = Stopwatch()..start();
    final ordered = request.fragments
        .where((f) => !f.isDeleted && f.text.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));

    if (ordered.isEmpty) {
      watch.stop();
      return FieldMapResult(
        suggestions: const [],
        unmappedFragments: const [],
        latencyUs: watch.elapsedMicroseconds,
        backendId: id,
      );
    }

    final buffer = StringBuffer();
    final ranges = <_OrderedRange>[];
    for (var i = 0; i < ordered.length; i++) {
      if (i > 0) buffer.write('\n');
      final start = buffer.length;
      buffer.write(ordered[i].text);
      ranges.add(_OrderedRange(ordered[i], start, buffer.length));
    }
    final rawText = buffer.toString();

    // Puerta fail-closed (#210): el servidor solo recibe texto con tokens.
    final redaction = _piiFilter.redact(rawText, patient: request.patient);

    final payload = ServerFieldMapPayload(
      redactedText: redaction.text,
      templateId: request.template.templateId,
      templateVersion: request.template.version,
      fields: [
        for (final f in request.template.orderedFields)
          ServerFieldSpec(
            key: f.key,
            label: f.label,
            type: f.type.wireName,
            aiHints: f.aiHints,
          ),
      ],
    );

    final remoteSuggestions = await client.mapRedacted(payload);

    final suggestions = <FieldMapSuggestion>[];
    final coveredFragmentIds = <String>{};
    for (final remote in remoteSuggestions) {
      final restoredValue = redaction.restore(remote.value).trim();
      if (restoredValue.isEmpty) continue;

      final matchedRange = _matchRangeForValue(
        ranges,
        restoredValue,
        rawText: rawText,
        spanStart: remote.spanStart,
        spanEnd: remote.spanEnd,
      );
      if (matchedRange != null) {
        coveredFragmentIds.add(matchedRange.fragment.id);
      }

      suggestions.add(
        FieldMapSuggestion(
          fieldKey: remote.fieldKey,
          value: restoredValue,
          confidence: remote.confidence.clamp(0.0, 1.0),
          strategy: 'server_redacted',
          fragmentId: matchedRange?.fragment.id,
          sourceSpan: matchedRange == null
              ? null
              : SourceSpan(
                  start: matchedRange.start,
                  end: matchedRange.end,
                  rawText: restoredValue,
                ),
        ),
      );
    }

    final unmapped = [
      for (final r in ranges)
        if (!coveredFragmentIds.contains(r.fragment.id)) r.fragment,
    ];

    watch.stop();
    return FieldMapResult(
      suggestions: suggestions,
      unmappedFragments: unmapped,
      latencyUs: watch.elapsedMicroseconds,
      backendId: id,
    );
  }

  _OrderedRange? _matchRangeForValue(
    List<_OrderedRange> ranges,
    String value, {
    required String rawText,
    int? spanStart,
    int? spanEnd,
  }) {
    final idx = rawText.indexOf(value);
    if (idx >= 0) {
      final end = idx + value.length;
      for (final r in ranges) {
        if (end > r.start && idx < r.end) return r;
      }
    }
    if (spanStart != null && spanEnd != null && spanEnd > spanStart) {
      for (final r in ranges) {
        if (spanEnd > r.start && spanStart < r.end) return r;
      }
    }
    return null;
  }
}

/// Resultado de clasificación en cascada orientado a la UI (sin IDs de modelo).
class CascadeClassificationResult {
  const CascadeClassificationResult({
    required this.suggestions,
    required this.unmappedFragments,
    required this.executedTiers,
    required this.usedFallback,
    required this.needsReview,
    required this.latencyUs,
  });

  final List<FieldMapSuggestion> suggestions;
  final List<NoteFragment> unmappedFragments;
  final List<ClassifierTier> executedTiers;
  final bool usedFallback;
  final bool needsReview;
  final int latencyUs;

  Map<String, FieldMapSuggestion> get byField => {
        for (final s in suggestions) s.fieldKey: s,
      };
}

/// Contrato principal de clasificación de fragmentos (#216).
abstract class FragmentClassifier {
  Future<CascadeClassificationResult> classify(
    String text,
    TemplateVersion template, {
    Patient? patient,
  });

  Future<CascadeClassificationResult> classifyFragments(
    FieldMapRequest request,
  );
}

/// Clasificador en cascada por plataforma, plan, DLC y conectividad (#216):
/// - Nativo (Android/iOS): heurístico → semántico local (DLC) → servidor.
/// - PWA (Web): heurístico → servidor (nunca intenta cargar DLC/ONNX).
class CascadeFragmentClassifier implements FragmentClassifier, FieldMapBackend {
  CascadeFragmentClassifier({
    required this.policy,
    FieldMapBackend? heuristicBackend,
    FieldMapBackend? semanticBackend,
    FieldMapBackend? serverBackend,
  })  : _heuristic = heuristicBackend ?? const HeuristicFieldMapBackend(),
        _semantic = semanticBackend,
        _server = serverBackend;

  final ClassifierPolicy policy;
  final FieldMapBackend _heuristic;
  final FieldMapBackend? _semantic;
  final FieldMapBackend? _server;

  @override
  String get id => 'cascade-classifier-v1';

  @override
  Set<FieldMapCapability> get capabilities => {
        FieldMapCapability.heuristic,
        if (policy.allowSemanticLocal && _semantic != null)
          FieldMapCapability.semanticLocal,
        if (policy.allowServer && _server != null) FieldMapCapability.server,
      };

  @override
  bool get requiresNetwork => policy.allowServer && _server != null;

  @override
  Future<CascadeClassificationResult> classify(
    String text,
    TemplateVersion template, {
    Patient? patient,
  }) {
    final now = DateTime.now().toUtc();
    final lines = text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList(growable: false);
    final fragments = lines.isEmpty
        ? const <NoteFragment>[]
        : [
            for (var i = 0; i < lines.length; i++)
              NoteFragment(
                id: 'frag-inline-$i',
                noteId: 'note-inline',
                text: lines[i],
                source: NoteFragmentSource.manual,
                orderIndex: i,
                revision: 1,
                createdAt: now,
                updatedAt: now,
              ),
          ];
    return classifyFragments(
      FieldMapRequest(
        fragments: fragments,
        template: template,
        patientId: patient?.id,
        patient: patient,
      ),
    );
  }

  @override
  Future<FieldMapResult> map(FieldMapRequest request) async {
    final res = await classifyFragments(request);
    final tierLabel = res.executedTiers.isEmpty
        ? 'heuristic'
        : res.executedTiers.last.name;
    return FieldMapResult(
      suggestions: res.suggestions,
      unmappedFragments: res.unmappedFragments,
      latencyUs: res.latencyUs,
      backendId: 'cascade-$tierLabel',
    );
  }

  @override
  Future<CascadeClassificationResult> classifyFragments(
    FieldMapRequest request,
  ) async {
    final watch = Stopwatch()..start();
    final executedTiers = <ClassifierTier>[];
    var usedFallback = false;
    var forceNeedsReview = false;

    // Paso 1: siempre heurístico determinista on-device.
    final base = await _heuristic.map(request);
    executedTiers.add(ClassifierTier.heuristic);

    var suggestions = List<FieldMapSuggestion>.of(base.suggestions);
    var unmapped = List<NoteFragment>.of(base.unmappedFragments);
    final claimedFields = <String>{for (final s in suggestions) s.fieldKey};

    // Paso 2 (solo nativo con DLC activo): semántico local para lo no cubierto.
    if (unmapped.isNotEmpty &&
        policy.allowSemanticLocal &&
        _semantic != null) {
      try {
        final semResult = await _semantic.map(
          FieldMapRequest(
            fragments: unmapped,
            template: request.template,
            patientId: request.patientId,
            patient: request.patient,
          ),
        );
        executedTiers.add(ClassifierTier.semanticLocal);
        final added = _mergeNewSuggestions(
          existing: suggestions,
          claimedFields: claimedFields,
          incoming: semResult.suggestions,
        );
        if (added.isNotEmpty) {
          suggestions = [...suggestions, ...added];
          final coveredIds = {
            for (final s in added)
              if (s.fragmentId != null) s.fragmentId!,
          };
          unmapped = [
            for (final f in unmapped)
              if (!coveredIds.contains(f.id)) f,
          ];
        }
      } catch (_) {
        // Degrada a heurístico sin perder los resultados previos.
        usedFallback = true;
      }
    }

    // Paso 3 (plan Plus + red + consentimiento): servidor con texto seudonimizado.
    if (unmapped.isNotEmpty && policy.allowServer && _server != null) {
      try {
        final srvResult = await _server.map(
          FieldMapRequest(
            fragments: unmapped,
            template: request.template,
            patientId: request.patientId,
            patient: request.patient,
          ),
        );
        executedTiers.add(ClassifierTier.server);
        final added = _mergeNewSuggestions(
          existing: suggestions,
          claimedFields: claimedFields,
          incoming: srvResult.suggestions,
        );
        if (added.isNotEmpty) {
          suggestions = [...suggestions, ...added];
          final coveredIds = {
            for (final s in added)
              if (s.fragmentId != null) s.fragmentId!,
          };
          unmapped = [
            for (final f in unmapped)
              if (!coveredIds.contains(f.id)) f,
          ];
        }
      } catch (_) {
        // Si el servidor falla o el filtro PII bloquea, degradar a heurístico y marcar revisión.
        usedFallback = true;
        forceNeedsReview = true;
      }
    }

    if (forceNeedsReview) {
      suggestions = [
        for (final s in suggestions)
          s.needsReview
              ? s
              : FieldMapSuggestion(
                  fieldKey: s.fieldKey,
                  value: s.value,
                  confidence: 0.55,
                  strategy: '${s.strategy}_fallback',
                  fragmentId: s.fragmentId,
                  sourceSpan: s.sourceSpan,
                ),
      ];
    }

    final anyNeedsReview = forceNeedsReview ||
        unmapped.isNotEmpty ||
        suggestions.any((s) => s.needsReview);

    watch.stop();
    return CascadeClassificationResult(
      suggestions: suggestions,
      unmappedFragments: unmapped,
      executedTiers: executedTiers,
      usedFallback: usedFallback,
      needsReview: anyNeedsReview,
      latencyUs: watch.elapsedMicroseconds,
    );
  }

  List<FieldMapSuggestion> _mergeNewSuggestions({
    required List<FieldMapSuggestion> existing,
    required Set<String> claimedFields,
    required List<FieldMapSuggestion> incoming,
  }) {
    final added = <FieldMapSuggestion>[];
    for (final s in incoming) {
      if (claimedFields.contains(s.fieldKey)) continue;
      claimedFields.add(s.fieldKey);
      added.add(s);
    }
    return added;
  }
}

class _OrderedRange {
  const _OrderedRange(this.fragment, this.start, this.end);

  final NoteFragment fragment;
  final int start;
  final int end;
}
