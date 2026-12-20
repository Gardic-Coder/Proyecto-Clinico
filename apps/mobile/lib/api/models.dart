import 'dart:convert';

/// Respuesta de /v1/auth/login, /v1/auth/register y /v1/auth/refresh.
class Tokens {
  const Tokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
  });

  final String accessToken;
  final String refreshToken;
  final int expiresIn;

  factory Tokens.fromJson(Map<String, dynamic> json) => Tokens(
        accessToken: json['access_token'] as String,
        refreshToken: json['refresh_token'] as String,
        expiresIn: (json['expires_in'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_in': expiresIn,
      };
}

class User {
  const User({
    required this.id,
    required this.email,
    this.displayName,
    this.hasPassword = true,
    this.createdAt,
  });

  final String id;
  final String email;
  final String? displayName;
  final bool hasPassword;
  final DateTime? createdAt;

  factory User.fromJson(Map<String, dynamic> json) => User(
        id: json['id'] as String,
        email: json['email'] as String,
        displayName: json['display_name'] as String?,
        hasPassword: json['has_password'] as bool? ?? true,
        createdAt: json['created_at'] is String
            ? DateTime.tryParse(json['created_at'] as String)
            : null,
      );
}

/// Proveedores de autenticación habilitados por el servidor (`GET /v1/auth/providers`).
class AuthProviders {
  const AuthProviders({
    required this.password,
    required this.google,
    required this.demoMode,
    this.passwordReset = false,
  });

  final bool password;
  final bool google;
  final bool demoMode;
  final bool passwordReset;

  factory AuthProviders.fromJson(Map<String, dynamic> json) => AuthProviders(
        password: json['password'] as bool? ?? true,
        google: json['google'] as bool? ?? false,
        demoMode: json['demo_mode'] as bool? ?? false,
        passwordReset: json['password_reset'] as bool? ?? false,
      );
}

/// Respuesta del contrato `POST /v1/auth/password-reset/request` (v1, Issue #97).
class PasswordRecoveryResponse {
  const PasswordRecoveryResponse({
    required this.accepted,
    required this.expiresInSeconds,
    required this.message,
  });

  final bool accepted;
  final int expiresInSeconds;
  final String message;

  factory PasswordRecoveryResponse.fromJson(Map<String, dynamic> json) =>
      PasswordRecoveryResponse(
        accepted: json['accepted'] as bool? ?? true,
        expiresInSeconds: (json['expires_in_seconds'] as num?)?.toInt() ?? 1800,
        message: json['message'] as String? ??
            'Si el correo está registrado con contraseña, recibirás instrucciones en breve.',
      );
}

/// Estado de un trabajo de procesamiento.
enum JobStatus {
  queued,
  processing,
  done,
  failed,
  unknown;

  static JobStatus parse(String? value) => switch (value) {
        'queued' => JobStatus.queued,
        'processing' => JobStatus.processing,
        'done' => JobStatus.done,
        'failed' => JobStatus.failed,
        _ => JobStatus.unknown,
      };

  bool get isTerminal => this == JobStatus.done || this == JobStatus.failed;
}

class EntityCount {
  const EntityCount({required this.type, required this.count});

  final String type;
  final int count;

  factory EntityCount.fromJson(Map<String, dynamic> json) => EntityCount(
        type: json['type'] as String? ?? 'DATO',
        count: (json['count'] as num?)?.toInt() ?? 0,
      );

  /// Etiqueta legible para la interfaz.
  String get label => switch (type) {
        'PERSON' => 'Nombre',
        'CEDULA' => 'Cédula',
        'TELEFONO' => 'Teléfono',
        'EMAIL' => 'Correo',
        'DIRECCION' => 'Dirección',
        'ID' => 'Identificador',
        'ORG' => 'Institución',
        'LOC' => 'Lugar',
        'FECHA' => 'Fecha',
        _ => type,
      };
}

class JobResult {
  const JobResult({
    required this.text,
    required this.entities,
    this.segments = const [],
    this.durationSeconds,
    this.language,
  });

  final String text;
  final List<EntityCount> entities;
  final List<JobSegment> segments;
  final double? durationSeconds;
  final String? language;

  factory JobResult.fromJson(Map<String, dynamic> json) {
    final rawSegments = json['segments'];
    return JobResult(
      text: json['text'] as String? ?? '',
      entities: (json['entities'] as List<dynamic>? ?? const [])
          .map((e) => EntityCount.fromJson(e as Map<String, dynamic>))
          .toList(),
      segments: rawSegments is List
          ? rawSegments
              .whereType<Map<String, dynamic>>()
              .map(JobSegment.fromJson)
              .toList()
          : const [],
      durationSeconds: (json['duration_s'] as num?)?.toDouble(),
      language: json['language'] as String?,
    );
  }
}

class JobSegment {
  const JobSegment({
    required this.start,
    required this.end,
    required this.text,
  });

  final double start;
  final double end;
  final String text;

  factory JobSegment.fromJson(Map<String, dynamic> json) => JobSegment(
        start: (json['start'] as num?)?.toDouble() ?? 0,
        end: (json['end'] as num?)?.toDouble() ?? 0,
        text: json['text'] as String? ?? '',
      );
}

class ModuleState {
  const ModuleState({required this.enabled, required this.healthy});

  final bool enabled;
  final bool healthy;

  factory ModuleState.fromJson(Map<String, dynamic>? json) => ModuleState(
        enabled: json?['enabled'] as bool? ?? false,
        healthy: json?['healthy'] as bool? ?? false,
      );
}

class ServerCapabilities {
  const ServerCapabilities({
    required this.ocr,
    required this.asr,
    required this.deid,
    this.dlc = const ModuleState(enabled: false, healthy: false),
  });

  final ModuleState ocr;
  final ModuleState asr;
  final ModuleState deid;
  final ModuleState dlc;

  factory ServerCapabilities.fromJson(Map<String, dynamic> json) =>
      ServerCapabilities(
        ocr: ModuleState.fromJson(json['ocr'] as Map<String, dynamic>?),
        asr: ModuleState.fromJson(json['asr'] as Map<String, dynamic>?),
        deid: ModuleState.fromJson(json['deid'] as Map<String, dynamic>?),
        dlc: ModuleState.fromJson(json['dlc'] as Map<String, dynamic>?),
      );
}

/// Artefacto individual descargable del paquete DLC offline (`GET /v1/dlc/catalog`).
class DlcArtifact {
  const DlcArtifact({
    required this.id,
    required this.filename,
    required this.sha256,
    required this.bytes,
    required this.downloadPath,
    required this.contentType,
    this.uncompressedBytes = 0,
  });

  final String id;
  final String filename;
  final String sha256;
  final int bytes;
  final int uncompressedBytes;
  final String downloadPath;
  final String contentType;

  factory DlcArtifact.fromJson(Map<String, dynamic> json) => DlcArtifact(
        id: json['id'] as String? ?? '',
        filename: json['filename'] as String? ?? '',
        sha256: json['sha256'] as String? ?? '',
        bytes: (json['bytes'] as num?)?.toInt() ?? 0,
        uncompressedBytes: (json['uncompressed_bytes'] as num?)?.toInt() ?? 0,
        downloadPath: json['download_path'] as String? ?? '',
        contentType:
            json['content_type'] as String? ?? 'application/octet-stream',
      );
}

/// Catálogo del paquete Offline Plus (`GET /v1/dlc/catalog`, #56/#57).
class DlcBundle {
  const DlcBundle({
    required this.bundleId,
    required this.version,
    required this.minApp,
    required this.platforms,
    required this.available,
    required this.publicKeyEd25519Pem,
    required this.totalBytes,
    required this.artifacts,
  });

  final String bundleId;
  final String version;
  final String minApp;
  final List<String> platforms;
  final bool available;
  final String publicKeyEd25519Pem;
  final int totalBytes;
  final List<DlcArtifact> artifacts;

  DlcArtifact? artifactById(String id) {
    for (final a in artifacts) {
      if (a.id == id) return a;
    }
    return null;
  }

  factory DlcBundle.fromJson(Map<String, dynamic> json) => DlcBundle(
        bundleId: json['bundle_id'] as String? ?? '',
        version: json['version'] as String? ?? '',
        minApp: json['min_app'] as String? ?? '',
        platforms: (json['platforms'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(growable: false),
        available: json['available'] as bool? ?? false,
        publicKeyEd25519Pem: json['public_key_ed25519_pem'] as String? ?? '',
        totalBytes: (json['total_bytes'] as num?)?.toInt() ?? 0,
        artifacts: (json['artifacts'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(DlcArtifact.fromJson)
            .toList(growable: false),
      );
}

class DeidScanResult {
  const DeidScanResult({
    required this.text,
    required this.entities,
    this.mapping = const {},
  });

  final String text;
  final List<EntityCount> entities;
  final Map<String, String> mapping;

  factory DeidScanResult.fromJson(Map<String, dynamic> json) {
    final rawMapping = json['mapping'];
    return DeidScanResult(
      text: json['text'] as String? ?? '',
      entities: (json['entities'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(EntityCount.fromJson)
          .toList(),
      mapping: rawMapping is Map<String, dynamic>
          ? rawMapping.map((k, v) => MapEntry(k, v.toString()))
          : const {},
    );
  }
}

class Job {
  const Job({
    required this.id,
    required this.kind,
    required this.status,
    required this.createdAt,
    this.error,
    this.result,
    this.mapping = const {},
    this.modelName,
    this.modelVersion,
    this.latencyMs,
  });

  final String id;
  final String kind;
  final JobStatus status;
  final DateTime createdAt;
  final String? error;
  final JobResult? result;

  /// token -> valor original. Solo llega mientras el mapeo es válido (1 h).
  final Map<String, String> mapping;
  final String? modelName;
  final String? modelVersion;
  final int? latencyMs;

  bool get hasMapping => mapping.isNotEmpty;

  factory Job.fromJson(Map<String, dynamic> json) {
    final rawResult = json['result'];
    final rawMapping = json['mapping'];
    return Job(
      id: json['id'] as String,
      kind: json['kind'] as String? ?? '',
      status: JobStatus.parse(json['status'] as String?),
      createdAt:
          DateTime.tryParse(json['created_at'] as String? ?? '') ?? DateTime.now(),
      error: json['error'] as String?,
      result: rawResult is Map<String, dynamic>
          ? JobResult.fromJson(rawResult)
          : (rawResult is String && rawResult.isNotEmpty
              ? JobResult.fromJson(
                  jsonDecode(rawResult) as Map<String, dynamic>)
              : null),
      mapping: rawMapping is Map<String, dynamic>
          ? rawMapping.map((k, v) => MapEntry(k, v.toString()))
          : const {},
      modelName: json['model_name'] as String?,
      modelVersion: json['model_version'] as String?,
      latencyMs: (json['latency_ms'] as num?)?.toInt(),
    );
  }
}
