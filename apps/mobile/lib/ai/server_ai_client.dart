/// Cliente Dart tipado y multiplataforma (Android, iOS y Flutter Web/PWA)
/// para los endpoints de IA de servidor definidos en
/// `packages/contracts/openapi/server-ai.v1.yaml` (#234).
///
/// Garantías:
/// - Cero dependencias de `dart:io` (compila limpio en Flutter Web).
/// - Soporta autenticación Bearer (nativo) y cookie HttpOnly + `X-CSRF-Token`
///   (PWA, sin tocar `localStorage`).
/// - Distingue errores de red, cuota (`429`), validación/PII (`400`), TEE no
///   disponible / kill switch (`503`), autenticación (`401`/`403`) y servidor (`5xx`).
/// - Ofrece fallback automático a ejecución local/heurística para que el clínico
///   nunca pierda productividad sin red o sin cuota.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../api/server_url.dart';
import '../billing/plan_entitlements.dart';

/// Versión del contrato OpenAPI soportada por este cliente.
const String kServerAiContractVersion = '1';

/// Estrategia de autenticación HTTP según plataforma.
enum ServerAiAuthMode {
  /// Android / iOS nativo: `Authorization: Bearer <token>`.
  bearerToken,

  /// PWA / Web (#256): cookie `HttpOnly` gestionada por el navegador + header
  /// `X-CSRF-Token`. Nunca lee ni escribe tokens en `localStorage`.
  webCookieWithCsrf,
}

/// Taxonomía tipada de errores accionables del cliente IA de servidor.
enum ServerAiErrorKind {
  network,
  quotaExceeded,
  validation,
  piiDetected,
  teeUnavailable,
  killSwitchActive,
  unauthorized,
  csrfInvalid,
  consentRequired,
  serverError,
}

/// Excepción tipada y PII-free emitida por [ServerAiClient].
class ServerAiException implements Exception {
  const ServerAiException({
    required this.kind,
    required this.statusCode,
    required this.code,
    required this.message,
    this.retryAfter,
    this.requestId,
  });

  final ServerAiErrorKind kind;
  final int statusCode;
  final String code;
  final String message;
  final Duration? retryAfter;
  final String? requestId;

  /// Indica si la app debe activar automáticamente el fallback local/heurístico.
  bool get shouldFallbackToLocal => switch (kind) {
        ServerAiErrorKind.network ||
        ServerAiErrorKind.quotaExceeded ||
        ServerAiErrorKind.teeUnavailable ||
        ServerAiErrorKind.killSwitchActive ||
        ServerAiErrorKind.serverError =>
          true,
        _ => false,
      };

  @override
  String toString() => 'ServerAiException($kind, HTTP $statusCode, $code): $message';
}

/// Esquema mínimo de campo de plantilla enviado al endpoint `/v1/ai/map`.
class ServerAiTemplateField {
  const ServerAiTemplateField({
    required this.fieldKey,
    required this.label,
    required this.type,
    this.description,
    this.unit,
    this.options = const <String>[],
  });

  final String fieldKey;
  final String label;
  final String type;
  final String? description;
  final String? unit;
  final List<String> options;

  Map<String, dynamic> toJson() => {
        'field_key': fieldKey,
        'label': label,
        'type': type,
        if (description != null && description!.isNotEmpty)
          'description': description,
        if (unit != null && unit!.isNotEmpty) 'unit': unit,
        if (options.isNotEmpty) 'options': options,
      };
}

class ServerAiMapRequest {
  const ServerAiMapRequest({
    required this.pseudonymizedText,
    required this.templateFields,
    required this.requestId,
    this.language = 'es',
  });

  final String pseudonymizedText;
  final List<ServerAiTemplateField> templateFields;
  final String requestId;
  final String language;

  Map<String, dynamic> toJson() => {
        'pseudonymized_text': pseudonymizedText,
        'template_fields': templateFields.map((f) => f.toJson()).toList(),
        'language': language,
        'request_id': requestId,
      };
}

class ServerAiMapSuggestionDto {
  const ServerAiMapSuggestionDto({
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

  factory ServerAiMapSuggestionDto.fromJson(Map<String, dynamic> json) {
    return ServerAiMapSuggestionDto(
      fieldKey: (json['field_key'] as String? ?? '').trim(),
      value: '${json['value'] ?? ''}',
      confidence: (json['confidence'] as num? ?? 0).toDouble().clamp(0.0, 1.0),
      spanStart: json['span_start'] as int?,
      spanEnd: json['span_end'] as int?,
    );
  }
}

class ServerAiMapResponse {
  const ServerAiMapResponse({
    required this.requestId,
    required this.suggestions,
    required this.model,
    required this.teeVerified,
  });

  final String requestId;
  final List<ServerAiMapSuggestionDto> suggestions;
  final String model;
  final bool teeVerified;

  factory ServerAiMapResponse.fromJson(Map<String, dynamic> json) {
    final raw = (json['suggestions'] as List? ?? const <Object>[])
        .whereType<Map<String, dynamic>>()
        .map(ServerAiMapSuggestionDto.fromJson)
        .toList(growable: false);
    return ServerAiMapResponse(
      requestId: json['request_id'] as String? ?? '',
      suggestions: raw,
      model: json['model'] as String? ?? 'unknown',
      teeVerified: json['tee_verified'] == true,
    );
  }
}

class ServerAiRagRequest {
  const ServerAiRagRequest({
    required this.pseudonymizedQuestion,
    required this.requestId,
    this.specialtyHint,
    this.language = 'es',
  });

  final String pseudonymizedQuestion;
  final String requestId;
  final String? specialtyHint;
  final String language;

  Map<String, dynamic> toJson() => {
        'pseudonymized_question': pseudonymizedQuestion,
        if (specialtyHint != null && specialtyHint!.isNotEmpty)
          'specialty_hint': specialtyHint,
        'language': language,
        'request_id': requestId,
      };
}

class ServerAiCitation {
  const ServerAiCitation({
    required this.chunkId,
    required this.sourceId,
    required this.title,
    required this.license,
    this.page,
    this.excerpt,
  });

  final String chunkId;
  final String sourceId;
  final String title;
  final String license;
  final int? page;
  final String? excerpt;

  factory ServerAiCitation.fromJson(Map<String, dynamic> json) {
    return ServerAiCitation(
      chunkId: json['chunk_id'] as String? ?? '',
      sourceId: json['source_id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      license: json['license'] as String? ?? '',
      page: json['page'] as int?,
      excerpt: json['excerpt'] as String?,
    );
  }
}

class ServerAiRagResponse {
  const ServerAiRagResponse({
    required this.requestId,
    required this.answer,
    required this.abstained,
    required this.citations,
    required this.model,
    required this.teeVerified,
    this.abstentionReason,
  });

  final String requestId;
  final String answer;
  final bool abstained;
  final String? abstentionReason;
  final List<ServerAiCitation> citations;
  final String model;
  final bool teeVerified;

  factory ServerAiRagResponse.fromJson(Map<String, dynamic> json) {
    final citations = (json['citations'] as List? ?? const <Object>[])
        .whereType<Map<String, dynamic>>()
        .map(ServerAiCitation.fromJson)
        .toList(growable: false);
    return ServerAiRagResponse(
      requestId: json['request_id'] as String? ?? '',
      answer: json['answer'] as String? ?? '',
      abstained: json['abstained'] == true,
      abstentionReason: json['abstention_reason'] as String?,
      citations: citations,
      model: json['model'] as String? ?? 'unknown',
      teeVerified: json['tee_verified'] == true,
    );
  }
}

class ServerAiQuotaStatus {
  const ServerAiQuotaStatus({
    required this.plan,
    required this.dailyLimit,
    required this.usedToday,
    required this.remaining,
    required this.resetAt,
    required this.serverAiEnabled,
    required this.killSwitchActive,
    required this.teeAvailable,
  });

  final MedNexoPlanTier plan;
  final int dailyLimit;
  final int usedToday;
  final int remaining;
  final DateTime resetAt;
  final bool serverAiEnabled;
  final bool killSwitchActive;
  final bool teeAvailable;

  bool get canCallServerAi =>
      serverAiEnabled && !killSwitchActive && teeAvailable && remaining > 0;

  factory ServerAiQuotaStatus.fromJson(Map<String, dynamic> json) {
    return ServerAiQuotaStatus(
      plan: MedNexoPlanTier.tryParse(json['plan'] as String?) ??
          MedNexoPlanTier.base,
      dailyLimit: (json['daily_limit'] as num? ?? 0).toInt(),
      usedToday: (json['used_today'] as num? ?? 0).toInt(),
      remaining: (json['remaining'] as num? ?? 0).toInt(),
      resetAt: DateTime.tryParse(json['reset_at'] as String? ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      serverAiEnabled: json['server_ai_enabled'] == true,
      killSwitchActive: json['kill_switch_active'] == true,
      teeAvailable: json['tee_available'] == true,
    );
  }
}

/// Resultado de ejecutar una llamada de IA con fallback local garantizado.
class ServerAiFallbackOutcome<T> {
  const ServerAiFallbackOutcome({
    required this.value,
    required this.usedFallback,
    this.fallbackReason,
  });

  final T value;
  final bool usedFallback;
  final ServerAiErrorKind? fallbackReason;
}

/// Cliente HTTP tipado para `/v1/ai/*` (compatible con Android, iOS y Web).
class ServerAiClient {
  ServerAiClient({
    http.Client? httpClient,
    String? baseUrl,
    this.authMode = ServerAiAuthMode.bearerToken,
    this.accessTokenProvider,
    this.csrfTokenProvider,
    this.timeout = const Duration(seconds: 20),
  })  : _http = httpClient ?? http.Client(),
        _baseUrl = ServerUrl.resolveOrDefault(
          baseUrl ?? ServerUrl.productionBaseUrl,
        );

  final http.Client _http;
  final String _baseUrl;
  final ServerAiAuthMode authMode;
  final FutureOr<String?> Function()? accessTokenProvider;
  final FutureOr<String?> Function()? csrfTokenProvider;
  final Duration timeout;

  String get baseUrl => _baseUrl;

  Future<Map<String, String>> _buildHeaders({required bool isMutation}) async {
    final headers = <String, String>{
      'Accept': 'application/json',
      'X-API-Contract-Version': kServerAiContractVersion,
      'Cache-Control': 'no-store',
    };
    if (isMutation) {
      headers['Content-Type'] = 'application/json';
    }

    switch (authMode) {
      case ServerAiAuthMode.bearerToken:
        final token = await accessTokenProvider?.call();
        if (token != null && token.trim().isNotEmpty) {
          headers['Authorization'] = 'Bearer ${token.trim()}';
        }
      case ServerAiAuthMode.webCookieWithCsrf:
        // En PWA las cookies HttpOnly las adjunta el navegador con credentials:
        // include; nunca enviamos Bearer desde localStorage.
        if (isMutation) {
          final csrf = await csrfTokenProvider?.call();
          if (csrf != null && csrf.trim().isNotEmpty) {
            headers['X-CSRF-Token'] = csrf.trim();
          }
        }
    }
    return headers;
  }

  Future<ServerAiMapResponse> mapFields(ServerAiMapRequest request) async {
    final json = await _sendJson(
      method: 'POST',
      path: '/v1/ai/map',
      body: request.toJson(),
    );
    return ServerAiMapResponse.fromJson(json);
  }

  Future<ServerAiRagResponse> queryRag(ServerAiRagRequest request) async {
    final json = await _sendJson(
      method: 'POST',
      path: '/v1/ai/rag/query',
      body: request.toJson(),
    );
    return ServerAiRagResponse.fromJson(json);
  }

  Future<ServerAiQuotaStatus> getQuota() async {
    final json = await _sendJson(
      method: 'GET',
      path: '/v1/ai/quota',
    );
    return ServerAiQuotaStatus.fromJson(json);
  }

  /// Ejecuta [mapFields] y, ante errores de red, cuota (`429`), TEE no
  /// disponible o kill switch (`503`), cae automáticamente a [localFallback]
  /// sin interrumpir el trabajo clínico.
  Future<ServerAiFallbackOutcome<T>> executeWithLocalFallback<T>({
    required Future<T> Function() remoteCall,
    required Future<T> Function(ServerAiException reason) localFallback,
  }) async {
    try {
      final remote = await remoteCall();
      return ServerAiFallbackOutcome<T>(value: remote, usedFallback: false);
    } on ServerAiException catch (e) {
      if (!e.shouldFallbackToLocal) rethrow;
      final fallback = await localFallback(e);
      return ServerAiFallbackOutcome<T>(
        value: fallback,
        usedFallback: true,
        fallbackReason: e.kind,
      );
    }
  }

  Future<Map<String, dynamic>> _sendJson({
    required String method,
    required String path,
    Map<String, dynamic>? body,
  }) async {
    final uri = Uri.parse('$_baseUrl$path');
    final isMutation = method != 'GET';
    final headers = await _buildHeaders(isMutation: isMutation);

    http.Response response;
    try {
      if (method == 'GET') {
        response = await _http.get(uri, headers: headers).timeout(timeout);
      } else {
        response = await _http
            .post(uri, headers: headers, body: jsonEncode(body ?? const {}))
            .timeout(timeout);
      }
    } on TimeoutException {
      throw const ServerAiException(
        kind: ServerAiErrorKind.network,
        statusCode: 0,
        code: 'timeout',
        message: 'Tiempo de espera agotado al contactar el servicio de IA.',
      );
    } on http.ClientException {
      throw const ServerAiException(
        kind: ServerAiErrorKind.network,
        statusCode: 0,
        code: 'network_error',
        message: 'Sin conexión con el servicio de IA. Puedes continuar en modo local.',
      );
    } catch (_) {
      throw const ServerAiException(
        kind: ServerAiErrorKind.network,
        statusCode: 0,
        code: 'network_error',
        message: 'Error de red al conectar con el servicio de IA.',
      );
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {}
      throw ServerAiException(
        kind: ServerAiErrorKind.serverError,
        statusCode: response.statusCode,
        code: 'invalid_response',
        message: 'Respuesta inesperada del servidor de IA.',
      );
    }

    throw _mapHttpError(response);
  }

  ServerAiException _mapHttpError(http.Response response) {
    Map<String, dynamic> payload = const {};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) payload = decoded;
    } catch (_) {}

    final code = (payload['code'] as String? ?? '').trim().toLowerCase();
    final message = (payload['message'] as String? ?? '').trim();
    final requestId = payload['request_id'] as String?;
    final retrySeconds = (payload['retry_after_seconds'] as num?)?.toInt() ??
        int.tryParse(response.headers['retry-after'] ?? '');
    final retryAfter =
        retrySeconds != null && retrySeconds > 0 ? Duration(seconds: retrySeconds) : null;

    final kind = switch (response.statusCode) {
      400 => code == 'pii_detected'
          ? ServerAiErrorKind.piiDetected
          : ServerAiErrorKind.validation,
      401 => ServerAiErrorKind.unauthorized,
      403 => code == 'csrf_invalid'
          ? ServerAiErrorKind.csrfInvalid
          : ServerAiErrorKind.consentRequired,
      429 => ServerAiErrorKind.quotaExceeded,
      503 => code == 'kill_switch_active'
          ? ServerAiErrorKind.killSwitchActive
          : ServerAiErrorKind.teeUnavailable,
      _ => ServerAiErrorKind.serverError,
    };

    final safeMessage = message.isNotEmpty
        ? message
        : switch (kind) {
            ServerAiErrorKind.piiDetected =>
              'Se detectaron datos identificables en el texto; la petición fue bloqueada.',
            ServerAiErrorKind.validation =>
              'La petición de IA contiene parámetros inválidos.',
            ServerAiErrorKind.unauthorized =>
              'Tu sesión caducó. Inicia sesión de nuevo para usar IA en servidor.',
            ServerAiErrorKind.csrfInvalid =>
              'Validación de seguridad web inválida. Recarga la sesión PWA.',
            ServerAiErrorKind.consentRequired =>
              'Activa el consentimiento de IA en servidor en Ajustes de privacidad.',
            ServerAiErrorKind.quotaExceeded =>
              'Has alcanzado tu cuota diaria de IA en servidor; continuando en local.',
            ServerAiErrorKind.teeUnavailable =>
              'El entorno seguro TEE no está disponible temporalmente; continuando en local.',
            ServerAiErrorKind.killSwitchActive =>
              'La IA de servidor está pausada temporalmente; continuando en local.',
            ServerAiErrorKind.network =>
              'Sin conexión al servidor de IA.',
            ServerAiErrorKind.serverError =>
              'Error temporal en el servicio de IA; puedes continuar en local.',
          };

    return ServerAiException(
      kind: kind,
      statusCode: response.statusCode,
      code: code.isNotEmpty ? code : 'http_${response.statusCode}',
      message: safeMessage,
      retryAfter: retryAfter,
      requestId: requestId,
    );
  }

  void close() => _http.close();
}
