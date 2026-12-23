import '../platform_capabilities.dart';
import 'ai_backends.dart';

/// Contexto dinámico de ejecución para resolver qué backend de IA puede usarse
/// sin que la UI consulte `kIsWeb` ni nombres de modelos (#268).
class AiExecutionContext {
  const AiExecutionContext({
    this.hasNetwork = false,
    this.hasServerConsent = false,
    this.hasPlusPlan = false,
    this.dlcInstalled = false,
  });

  final bool hasNetwork;
  final bool hasServerConsent;
  final bool hasPlusPlan;
  final bool dlcInstalled;
}

/// Registro central de capacidades y selección de backends de IA por plataforma
/// (#268 — Parte 4 de #248).
///
/// Reglas de arquitectura (ADR 0018 / ADR 0019):
/// - **Nativo (Android/iOS):** prioriza `localOnDevice` / `localDlc` /
///   `heuristic` y cae a `server` solo si el plan Plus, la red y el
///   consentimiento están activos.
/// - **PWA / Web:** prohíbe tajantemente cualquier backend local con modelos
///   (`localOnDevice`, `localDlc`); usa `server` cuando hay red y
///   consentimiento, y cae a `heuristic` para mapeo de campos.
class CapabilityRegistry {
  CapabilityRegistry({
    required this.platformName,
    required this.capabilities,
    List<OcrBackend> ocrBackends = const <OcrBackend>[],
    List<AsrBackend> asrBackends = const <AsrBackend>[],
    List<FieldMapBackend> fieldMapBackends = const <FieldMapBackend>[
      HeuristicFieldMapBackend(),
    ],
    List<RagBackend> ragBackends = const <RagBackend>[],
    this.onTelemetry,
  })  : _ocrBackends = _filterAllowedOcr(capabilities, ocrBackends),
        _asrBackends = _filterAllowedAsr(capabilities, asrBackends),
        _fieldMapBackends =
            _filterAllowedFieldMap(capabilities, fieldMapBackends),
        _ragBackends = _filterAllowedRag(capabilities, ragBackends);

  final String platformName;
  final PlatformCapabilities capabilities;
  final AiTelemetrySink? onTelemetry;

  final List<OcrBackend> _ocrBackends;
  final List<AsrBackend> _asrBackends;
  final List<FieldMapBackend> _fieldMapBackends;
  final List<RagBackend> _ragBackends;

  bool get localAi => capabilities.localAi;
  bool get serverAi => capabilities.serverAi;
  bool get dlc => capabilities.dlc;
  bool get cloudSync => capabilities.cloudSync;

  List<OcrBackend> get registeredOcrBackends =>
      List<OcrBackend>.unmodifiable(_ocrBackends);
  List<AsrBackend> get registeredAsrBackends =>
      List<AsrBackend>.unmodifiable(_asrBackends);
  List<FieldMapBackend> get registeredFieldMapBackends =>
      List<FieldMapBackend>.unmodifiable(_fieldMapBackends);
  List<RagBackend> get registeredRagBackends =>
      List<RagBackend>.unmodifiable(_ragBackends);

  bool _canUseServer(AiExecutionContext ctx) {
    if (!serverAi) return false;
    if (!ctx.hasNetwork || !ctx.hasServerConsent) return false;
    // En PWA server-AI es el motor principal (con consentimiento); en nativo
    // requiere plan Plus opt-in.
    return !localAi || ctx.hasPlusPlan;
  }

  /// Ejecuta OCR seleccionando el mejor backend permitido con fallback automático.
  Future<OcrOutput> runOcr(
    OcrRequest request, {
    AiExecutionContext context = const AiExecutionContext(),
  }) async {
    final watch = Stopwatch()..start();
    final ordered = _orderByPreference<OcrBackend>(
      _ocrBackends,
      kindOf: (b) => b.kind,
      context: context,
    );
    var attempts = 0;
    Object? lastError;

    for (final backend in ordered) {
      if (backend.requiresNetwork && !_canUseServer(context)) continue;
      if (backend.kind == AiBackendKind.localDlc && (!dlc || !context.dlcInstalled)) {
        continue;
      }
      if (!await backend.isAvailable()) continue;
      attempts++;
      try {
        final output = await backend.recognize(request);
        watch.stop();
        _emit(
          AiExecutionTelemetry(
            operation: 'ocr',
            backendKind: backend.kind,
            platform: platformName,
            latencyMs: watch.elapsedMilliseconds,
            succeeded: true,
            usedFallback: attempts > 1,
          ),
        );
        return output;
      } catch (e) {
        lastError = e;
      }
    }

    watch.stop();
    _emit(
      AiExecutionTelemetry(
        operation: 'ocr',
        backendKind: AiBackendKind.unavailable,
        platform: platformName,
        latencyMs: watch.elapsedMilliseconds,
        succeeded: false,
        usedFallback: attempts > 1,
        errorCode: 'ocr_unavailable',
      ),
    );
    throw AiBackendException(
      'No hay un motor OCR disponible para esta plataforma y configuración.',
      code: 'ocr_unavailable',
      cause: lastError,
    );
  }

  /// Ejecuta ASR seleccionando el mejor backend permitido con fallback automático.
  Future<AsrOutput> runAsr(
    AsrRequest request, {
    AiExecutionContext context = const AiExecutionContext(),
  }) async {
    final watch = Stopwatch()..start();
    final ordered = _orderByPreference<AsrBackend>(
      _asrBackends,
      kindOf: (b) => b.kind,
      context: context,
    );
    var attempts = 0;
    Object? lastError;

    for (final backend in ordered) {
      if (backend.requiresNetwork && !_canUseServer(context)) continue;
      if (backend.kind == AiBackendKind.localDlc && (!dlc || !context.dlcInstalled)) {
        continue;
      }
      if (!await backend.isAvailable()) continue;
      attempts++;
      try {
        final output = await backend.transcribe(request);
        watch.stop();
        _emit(
          AiExecutionTelemetry(
            operation: 'asr',
            backendKind: backend.kind,
            platform: platformName,
            latencyMs: watch.elapsedMilliseconds,
            succeeded: true,
            usedFallback: attempts > 1,
          ),
        );
        return output;
      } catch (e) {
        lastError = e;
      }
    }

    watch.stop();
    _emit(
      AiExecutionTelemetry(
        operation: 'asr',
        backendKind: AiBackendKind.unavailable,
        platform: platformName,
        latencyMs: watch.elapsedMilliseconds,
        succeeded: false,
        usedFallback: attempts > 1,
        errorCode: 'asr_unavailable',
      ),
    );
    throw AiBackendException(
      'No hay un motor de transcripción disponible para esta plataforma y configuración.',
      code: 'asr_unavailable',
      cause: lastError,
    );
  }

  /// Ejecuta mapeo de campos seleccionando servidor/DLC/heurístico según
  /// plataforma y siempre garantizando fallback determinista heurístico.
  Future<FieldMapResult> runFieldMap(
    FieldMapRequest request, {
    AiExecutionContext context = const AiExecutionContext(),
  }) async {
    final watch = Stopwatch()..start();
    final candidates = _selectFieldMapChain(context);
    var attempts = 0;
    Object? lastError;

    for (final backend in candidates) {
      attempts++;
      try {
        final result = await backend.map(request);
        watch.stop();
        _emit(
          AiExecutionTelemetry(
            operation: 'field_map',
            backendKind: _kindForFieldMap(backend),
            platform: platformName,
            latencyMs: watch.elapsedMilliseconds,
            succeeded: true,
            usedFallback: attempts > 1,
          ),
        );
        return result;
      } catch (e) {
        lastError = e;
      }
    }

    watch.stop();
    _emit(
      AiExecutionTelemetry(
        operation: 'field_map',
        backendKind: AiBackendKind.unavailable,
        platform: platformName,
        latencyMs: watch.elapsedMilliseconds,
        succeeded: false,
        usedFallback: attempts > 1,
        errorCode: 'field_map_failed',
      ),
    );
    throw AiBackendException(
      'No se pudo ejecutar el mapeo de campos.',
      code: 'field_map_failed',
      cause: lastError,
    );
  }

  /// Ejecuta consulta RAG clínica (DLC local en nativo o servidor en Plus/PWA)
  /// con abstención segura cuando no hay backend disponible.
  Future<RagQueryOutput> runRag(
    RagQueryRequest request, {
    AiExecutionContext context = const AiExecutionContext(),
  }) async {
    final watch = Stopwatch()..start();
    final ordered = _orderByPreference<RagBackend>(
      _ragBackends,
      kindOf: (b) => b.kind,
      context: context,
    );
    var attempts = 0;

    for (final backend in ordered) {
      if (backend.requiresNetwork && !_canUseServer(context)) continue;
      if (backend.kind == AiBackendKind.localDlc && (!dlc || !context.dlcInstalled)) {
        continue;
      }
      if (!await backend.isAvailable()) continue;
      attempts++;
      try {
        final output = await backend.query(request);
        watch.stop();
        _emit(
          AiExecutionTelemetry(
            operation: 'rag',
            backendKind: backend.kind,
            platform: platformName,
            latencyMs: watch.elapsedMilliseconds,
            succeeded: true,
            usedFallback: attempts > 1,
          ),
        );
        return output;
      } catch (_) {}
    }

    watch.stop();
    _emit(
      AiExecutionTelemetry(
        operation: 'rag',
        backendKind: AiBackendKind.unavailable,
        platform: platformName,
        latencyMs: watch.elapsedMilliseconds,
        succeeded: true,
        usedFallback: true,
      ),
    );
    return RagQueryOutput(
      snippets: const <RagSnippet>[],
      backendKind: AiBackendKind.unavailable,
      latencyMs: watch.elapsedMilliseconds,
      abstained: true,
      abstentionReason:
          'Sin backend RAG disponible; consulta clínica omitida por seguridad.',
    );
  }

  List<FieldMapBackend> _selectFieldMapChain(AiExecutionContext ctx) {
    final server = <FieldMapBackend>[];
    final localDlc = <FieldMapBackend>[];
    final heuristic = <FieldMapBackend>[];

    for (final b in _fieldMapBackends) {
      if (b.requiresNetwork || b.capabilities.contains(FieldMapCapability.server)) {
        if (_canUseServer(ctx)) server.add(b);
      } else if (b.capabilities.contains(FieldMapCapability.semanticLocal)) {
        if (localAi && dlc && ctx.dlcInstalled) localDlc.add(b);
      } else {
        heuristic.add(b);
      }
    }

    if (heuristic.isEmpty) {
      heuristic.add(const HeuristicFieldMapBackend());
    }

    return localAi
        ? <FieldMapBackend>[...localDlc, ...server, ...heuristic]
        : <FieldMapBackend>[...server, ...heuristic];
  }

  List<T> _orderByPreference<T>(
    List<T> items, {
    required AiBackendKind Function(T) kindOf,
    required AiExecutionContext context,
  }) {
    final priority = localAi
        ? const <AiBackendKind>[
            AiBackendKind.localDlc,
            AiBackendKind.localOnDevice,
            AiBackendKind.server,
            AiBackendKind.heuristic,
          ]
        : const <AiBackendKind>[
            AiBackendKind.server,
            AiBackendKind.heuristic,
          ];
    final copy = List<T>.of(items);
    copy.sort((a, b) {
      final ia = priority.indexOf(kindOf(a));
      final ib = priority.indexOf(kindOf(b));
      final pa = ia < 0 ? 999 : ia;
      final pb = ib < 0 ? 999 : ib;
      return pa.compareTo(pb);
    });
    return copy;
  }

  static AiBackendKind _kindForFieldMap(FieldMapBackend backend) {
    if (backend.requiresNetwork ||
        backend.capabilities.contains(FieldMapCapability.server)) {
      return AiBackendKind.server;
    }
    if (backend.capabilities.contains(FieldMapCapability.semanticLocal)) {
      return AiBackendKind.localDlc;
    }
    return AiBackendKind.heuristic;
  }

  static List<OcrBackend> _filterAllowedOcr(
    PlatformCapabilities caps,
    List<OcrBackend> backends,
  ) =>
      backends
          .where((b) => caps.localAi || !b.kind.isLocalModel)
          .toList(growable: false);

  static List<AsrBackend> _filterAllowedAsr(
    PlatformCapabilities caps,
    List<AsrBackend> backends,
  ) =>
      backends
          .where((b) => caps.localAi || !b.kind.isLocalModel)
          .toList(growable: false);

  static List<FieldMapBackend> _filterAllowedFieldMap(
    PlatformCapabilities caps,
    List<FieldMapBackend> backends,
  ) =>
      backends
          .where(
            (b) =>
                caps.localAi ||
                !b.capabilities.contains(FieldMapCapability.semanticLocal),
          )
          .toList(growable: false);

  static List<RagBackend> _filterAllowedRag(
    PlatformCapabilities caps,
    List<RagBackend> backends,
  ) =>
      backends
          .where((b) => caps.localAi || !b.kind.isLocalModel)
          .toList(growable: false);

  void _emit(AiExecutionTelemetry event) {
    try {
      onTelemetry?.call(event);
    } catch (_) {}
  }
}
