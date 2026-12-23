import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'zk_exceptions.dart';

/// Algoritmo permitido para derivar la KEK a partir de la contraseña.
///
/// - `argon2id`: recomendado en Android/iOS y navegadores con rendimiento
///   suficiente.
/// - `pbkdf2HmacSha256`: fallback web documentado (ADR 0018 §2.6) cuando
///   Argon2id no cumple el presupuesto de latencia en Safari.
enum ZkKdfAlgorithm {
  argon2id('argon2id'),
  pbkdf2HmacSha256('pbkdf2-hmac-sha256');

  const ZkKdfAlgorithm(this.wireName);

  final String wireName;

  static ZkKdfAlgorithm? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final value in values) {
      if (value.wireName == normalized) return value;
    }
    return null;
  }
}

/// Parámetros KDF versionados.
///
/// La versión forma parte del envelope que custodia el servidor. Un cliente
/// nunca debe aceptar parámetros fuera de la versión que conoce ni rebajar la
/// seguridad en silencio.
class ZkKdfParameters {
  const ZkKdfParameters({
    required this.algorithm,
    required this.version,
    required this.memoryKiB,
    required this.iterations,
    required this.parallelism,
    required this.hashLength,
    required this.saltLength,
  });

  /// Argon2id v=19, m=64 MiB, t=3, p=1 (ADR 0018 §2.6).
  static const ZkKdfParameters argon2idV1 = ZkKdfParameters(
    algorithm: ZkKdfAlgorithm.argon2id,
    version: 1,
    memoryKiB: 64 * 1024,
    iterations: 3,
    parallelism: 1,
    hashLength: 32,
    saltLength: 16,
  );

  /// PBKDF2-HMAC-SHA256 con ≥600.000 iteraciones (fallback web).
  static const ZkKdfParameters pbkdf2V1 = ZkKdfParameters(
    algorithm: ZkKdfAlgorithm.pbkdf2HmacSha256,
    version: 1,
    memoryKiB: 0,
    iterations: 600000,
    parallelism: 1,
    hashLength: 32,
    saltLength: 16,
  );

  final ZkKdfAlgorithm algorithm;
  final int version;

  /// Memoria en KiB (bloques de 1 KiB de Argon2).
  final int memoryKiB;
  final int iterations;
  final int parallelism;
  final int hashLength;
  final int saltLength;

  /// Valida los parámetros antes de derivar o aceptar un envelope remoto.
  void validate() {
    if (version != 1) {
      throw ZkFormatException('Versión de KDF no soportada: $version.');
    }
    if (hashLength != 32) {
      throw ZkFormatException(
        'La KEK debe tener 256 bits (hash_length=$hashLength).',
      );
    }
    if (saltLength < 16 || saltLength > 64) {
      throw ZkFormatException('salt_length inválido: $saltLength.');
    }
    if (algorithm == ZkKdfAlgorithm.argon2id) {
      if (iterations < 2 || iterations > 20) {
        throw ZkFormatException(
          'Argon2id requiere entre 2 y 20 iteraciones (recibido: $iterations).',
        );
      }
      if (parallelism < 1 || parallelism > 16) {
        throw ZkFormatException('parallelism inválido: $parallelism.');
      }
      if (memoryKiB < 8 * parallelism) {
        throw ZkFormatException(
          'Memoria insuficiente para Argon2id: $memoryKiB KiB.',
        );
      }
      if (memoryKiB < 32 * 1024) {
        throw ZkFormatException(
          'Argon2id por debajo del mínimo de seguridad: $memoryKiB KiB.',
        );
      }
      if (memoryKiB > 512 * 1024) {
        throw ZkFormatException(
          'Argon2id excede el límite anti-DoS (512 MiB): $memoryKiB KiB.',
        );
      }
    } else {
      if (iterations < 600000 || iterations > 5000000) {
        throw ZkFormatException(
          'PBKDF2-HMAC-SHA256 requiere entre 600000 y 5000000 iteraciones.',
        );
      }
    }
  }

  Map<String, dynamic> toJson() => {
        'algorithm': algorithm.wireName,
        'version': version,
        'memory_kib': memoryKiB,
        'iterations': iterations,
        'parallelism': parallelism,
        'hash_length': hashLength,
        'salt_length': saltLength,
      };

  factory ZkKdfParameters.fromJson(Map<String, dynamic> json) {
    final algorithm = ZkKdfAlgorithm.tryParse(json['algorithm'] as String?);
    if (algorithm == null) {
      throw ZkFormatException(
        'Algoritmo KDF inválido: "${json['algorithm']}".',
      );
    }
    int readInt(String key) {
      final raw = json[key];
      if (raw is! int) {
        throw ZkFormatException('kdf.$key debe ser entero.');
      }
      return raw;
    }

    final params = ZkKdfParameters(
      algorithm: algorithm,
      version: readInt('version'),
      memoryKiB: readInt('memory_kib'),
      iterations: readInt('iterations'),
      parallelism: readInt('parallelism'),
      hashLength: readInt('hash_length'),
      saltLength: readInt('salt_length'),
    );
    params.validate();
    return params;
  }

  @override
  bool operator ==(Object other) =>
      other is ZkKdfParameters &&
      other.algorithm == algorithm &&
      other.version == version &&
      other.memoryKiB == memoryKiB &&
      other.iterations == iterations &&
      other.parallelism == parallelism &&
      other.hashLength == hashLength &&
      other.saltLength == saltLength;

  @override
  int get hashCode => Object.hash(
        algorithm,
        version,
        memoryKiB,
        iterations,
        parallelism,
        hashLength,
        saltLength,
      );
}

/// Operaciones KDF de la jerarquía de claves ZK.
class ZkKdf {
  ZkKdf._();

  /// Deriva la KEK de 256 bits desde la contraseña y el salt del usuario.
  ///
  /// La contraseña y la KEK solo viven en RAM. No se registran ni se persisten
  /// en claro.
  static Future<SecretKey> deriveKek({
    required String password,
    required List<int> salt,
    required ZkKdfParameters parameters,
  }) async {
    parameters.validate();
    if (password.isEmpty) {
      throw const ZkInvalidEntityException(
        'La contraseña no puede estar vacía.',
      );
    }
    if (salt.length != parameters.saltLength) {
      throw ZkFormatException(
        'Salt de ${salt.length} bytes; se esperaban ${parameters.saltLength}.',
      );
    }

    switch (parameters.algorithm) {
      case ZkKdfAlgorithm.argon2id:
        final algorithm = Argon2id(
          parallelism: parameters.parallelism,
          memory: parameters.memoryKiB,
          iterations: parameters.iterations,
          hashLength: parameters.hashLength,
        );
        return algorithm.deriveKeyFromPassword(
          password: password,
          nonce: salt,
        );
      case ZkKdfAlgorithm.pbkdf2HmacSha256:
        final algorithm = Pbkdf2(
          macAlgorithm: Hmac.sha256(),
          iterations: parameters.iterations,
          bits: parameters.hashLength * 8,
        );
        return algorithm.deriveKeyFromPassword(
          password: password,
          nonce: salt,
        );
    }
  }

  /// HKDF-SHA256 expuesto para tests con vectores RFC 5869.
  static Future<Uint8List> hkdfSha256({
    required List<int> inputKeyMaterial,
    required List<int> salt,
    required List<int> info,
    int outputLength = 32,
  }) async {
    if (outputLength <= 0) {
      throw ArgumentError.value(outputLength, 'outputLength', 'Debe ser > 0.');
    }
    final algorithm = Hkdf(hmac: Hmac.sha256(), outputLength: outputLength);
    final derived = await algorithm.deriveKey(
      secretKey: SecretKey(inputKeyMaterial),
      nonce: salt,
      info: info,
    );
    return Uint8List.fromList(await derived.extractBytes());
  }
}
