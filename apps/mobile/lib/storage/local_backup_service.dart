import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../patients/models/patient.dart';
import '../security/zk_kdf.dart';
import '../security/zk_random.dart';
import 'mednexo_database.dart';

/// Excepción base para operaciones de backup/restore local `.mnx` (#39).
class MnxBackupException implements Exception {
  const MnxBackupException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

class MnxBackupFormatException extends MnxBackupException {
  const MnxBackupFormatException(super.message, {super.cause});
}

class MnxBackupVersionException extends MnxBackupException {
  const MnxBackupVersionException(super.message, {super.cause});
}

class MnxBackupDecryptionException extends MnxBackupException {
  const MnxBackupDecryptionException(super.message, {super.cause});
}

class MnxBackupCorruptionException extends MnxBackupException {
  const MnxBackupCorruptionException(super.message, {super.cause});
}

/// Instantánea lógica de los datos clínicos exportables en un archivo `.mnx`.
///
/// Incluye pacientes, encuentros, notas, valores de campos, fragmentos,
/// plantillas v2 (con anclas/layout), calculadoras de usuario y `user_anchors`.
/// Excluye deliberadamente vectores regenerables (embeddings/RAG), modelos
/// ONNX, claves DEK/MK y la frase de recuperación.
class MnxBackupPayload {
  const MnxBackupPayload({
    required this.contractVersion,
    required this.exportedAt,
    required this.patients,
    required this.encounters,
    required this.templates,
    required this.templateVersions,
    required this.notes,
    required this.noteFieldValues,
    required this.noteFragments,
    required this.userCalculators,
    this.userAnchors = const <Map<String, dynamic>>[],
    this.migratedFromV1 = false,
  });

  static const int currentContractVersion = 2;

  final int contractVersion;
  final DateTime exportedAt;
  final List<Map<String, dynamic>> patients;
  final List<Map<String, dynamic>> encounters;
  final List<Map<String, dynamic>> templates;
  final List<Map<String, dynamic>> templateVersions;
  final List<Map<String, dynamic>> notes;
  final List<Map<String, dynamic>> noteFieldValues;
  final List<Map<String, dynamic>> noteFragments;
  final List<Map<String, dynamic>> userCalculators;
  final List<Map<String, dynamic>> userAnchors;
  final bool migratedFromV1;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'contract_version': contractVersion,
        'exported_at': exportedAt.toUtc().toIso8601String(),
        'patients': patients,
        'encounters': encounters,
        'templates': templates,
        'template_versions': templateVersions,
        'notes': notes,
        'note_field_values': noteFieldValues,
        'note_fragments': noteFragments,
        'user_calculators': userCalculators,
        'user_anchors': userAnchors,
      };

  /// Parsea un payload v2 o migra automáticamente un payload v1 legacy a v2.
  factory MnxBackupPayload.fromJson(Map<String, dynamic> json) {
    final versionRaw = json['contract_version'];
    if (versionRaw is! int) {
      throw const MnxBackupFormatException(
        'El backup no declara contract_version válido.',
      );
    }
    if (versionRaw < 1 || versionRaw > currentContractVersion) {
      throw MnxBackupVersionException(
        'Versión de contrato de backup no soportada: v$versionRaw '
        '(máxima soportada: v$currentContractVersion).',
      );
    }

    // Bloqueo defensivo: un backup nunca debe transportar secretos de recuperación.
    if (json.containsKey('recovery_phrase') ||
        json.containsKey('master_key') ||
        json.containsKey('dek')) {
      throw const MnxBackupFormatException(
        'El archivo contiene campos prohibidos de claves o frase de recuperación.',
      );
    }

    final exportedAtRaw = json['exported_at'] as String?;
    final exportedAt = exportedAtRaw != null
        ? DateTime.tryParse(exportedAtRaw)?.toUtc() ?? DateTime.now().toUtc()
        : DateTime.now().toUtc();

    List<Map<String, dynamic>> readList(String key) {
      final raw = json[key];
      if (raw == null) return <Map<String, dynamic>>[];
      if (raw is! List) {
        throw MnxBackupFormatException('El campo $key debe ser una lista.');
      }
      return raw
          .map((item) {
            if (item is! Map) {
              throw MnxBackupFormatException(
                'Entrada inválida dentro de $key.',
              );
            }
            return Map<String, dynamic>.from(item);
          })
          .toList(growable: false);
    }

    final templates = readList('templates');
    final templateVersions = readList('template_versions');
    final rawNotes = readList('notes');
    final noteFieldValues = readList('note_field_values');
    final userCalculators = readList('user_calculators');
    final userAnchors = readList('user_anchors');

    if (versionRaw == 1) {
      // Migración automática v1 -> v2: asigna paciente placeholder y crea
      // fragmentos desde note_field_values si el backup v1 no los incluía.
      final nowIso = exportedAt.toIso8601String();
      final patients = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': kPlaceholderPatientId,
          'display_name': 'Paciente sin identificar',
          'is_placeholder': 1,
          'created_at': nowIso,
          'updated_at': nowIso,
        },
      ];
      final migratedNotes = rawNotes
          .map((n) => <String, dynamic>{
                ...n,
                'patient_id': n['patient_id'] ?? kPlaceholderPatientId,
                'contract_version': 2,
              })
          .toList(growable: false);

      final migratedFragments = <Map<String, dynamic>>[];
      final perNoteOrder = <String, int>{};
      for (final value in noteFieldValues) {
        final noteId = value['note_id'] as String?;
        final fieldKey = value['field_key'] as String?;
        if (noteId == null || fieldKey == null) continue;
        final order = perNoteOrder[noteId] ?? 0;
        perNoteOrder[noteId] = order + 1;
        final text = ((value['searchable_text'] as String?) ?? '').trim();
        migratedFragments.add(<String, dynamic>{
          'id': 'frag_${noteId}_$fieldKey',
          'note_id': noteId,
          'text': text.isNotEmpty ? text : fieldKey,
          'source': value['source'] ?? 'manual',
          'confidence': 1.0,
          'field_key': fieldKey,
          'order_index': order,
          'revision': 0,
          'created_at': nowIso,
          'updated_at': nowIso,
        });
      }

      return MnxBackupPayload(
        contractVersion: currentContractVersion,
        exportedAt: exportedAt,
        patients: patients,
        encounters: const <Map<String, dynamic>>[],
        templates: templates,
        templateVersions: templateVersions,
        notes: migratedNotes,
        noteFieldValues: noteFieldValues,
        noteFragments: migratedFragments,
        userCalculators: userCalculators,
        userAnchors: userAnchors,
        migratedFromV1: true,
      );
    }

    return MnxBackupPayload(
      contractVersion: versionRaw,
      exportedAt: exportedAt,
      patients: readList('patients'),
      encounters: readList('encounters'),
      templates: templates,
      templateVersions: templateVersions,
      notes: rawNotes,
      noteFieldValues: noteFieldValues,
      noteFragments: readList('note_fragments'),
      userCalculators: userCalculators,
      userAnchors: userAnchors,
      migratedFromV1: false,
    );
  }
}

/// Resumen tras restaurar un backup `.mnx`.
class BackupRestoreSummary {
  const BackupRestoreSummary({
    required this.patientsCount,
    required this.encountersCount,
    required this.templatesCount,
    required this.notesCount,
    required this.fragmentsCount,
    required this.calculatorsCount,
    required this.migratedFromV1,
    required this.keyVersion,
  });

  final int patientsCount;
  final int encountersCount;
  final int templatesCount;
  final int notesCount;
  final int fragmentsCount;
  final int calculatorsCount;
  final bool migratedFromV1;
  final int keyVersion;
}

/// Codificador/decodificador criptográfico de archivos `.mnx` (#39).
///
/// Usa Argon2id (ADR 0018 §2.6) + AES-256-GCM con AAD de cabecera + compresión
/// gzip y verificación de integridad SHA-256 del payload descifrado.
class MnxBackupCodec {
  MnxBackupCodec({
    ZkSecureRandom? random,
    this.defaultKdf = ZkKdfParameters.argon2idV1,
  }) : _random = random ?? SystemZkSecureRandom();

  static const String formatId = 'mednexo-backup-mnx';
  static const int minPassphraseLength = 8;

  final ZkSecureRandom _random;
  final ZkKdfParameters defaultKdf;
  final AesGcm _aesGcm = AesGcm.with256bits();
  final Sha256 _sha256 = Sha256();

  /// Cifra [payload] en un paquete `.mnx` (UTF-8 JSON envelope).
  Future<Uint8List> encode({
    required MnxBackupPayload payload,
    required String passphrase,
    int keyVersion = 1,
    ZkKdfParameters? kdf,
  }) async {
    if (passphrase.length < minPassphraseLength) {
      throw const MnxBackupFormatException(
        'La contraseña del backup debe tener al menos $minPassphraseLength caracteres.',
      );
    }
    if (keyVersion <= 0) {
      throw MnxBackupVersionException('key_version inválido: $keyVersion.');
    }

    final params = kdf ?? defaultKdf;
    params.validate();

    final salt = _random.nextBytes(params.saltLength);
    final iv = _random.nextBytes(12);

    final rawJsonBytes = utf8.encode(jsonEncode(payload.toJson()));
    final digest = await _sha256.hash(rawJsonBytes);
    final payloadSha256Hex = _toHex(digest.bytes);

    final innerEnvelope = jsonEncode(<String, dynamic>{
      'payload_sha256': payloadSha256Hex,
      'payload': payload.toJson(),
    });
    final compressed = gzip.encode(utf8.encode(innerEnvelope));

    final aad = _buildAad(
      contractVersion: payload.contractVersion,
      keyVersion: keyVersion,
      kdf: params,
    );

    final key = await ZkKdf.deriveKek(
      password: passphrase,
      salt: salt,
      parameters: params,
    );
    final SecretBox box;
    try {
      box = await _aesGcm.encrypt(
        compressed,
        secretKey: key,
        nonce: iv,
        aad: aad,
      );
    } finally {
      key.destroy();
    }

    final envelope = <String, dynamic>{
      'format': formatId,
      'contract_version': payload.contractVersion,
      'key_version': keyVersion,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'kdf': params.toJson(),
      'salt': base64Encode(salt),
      'iv': base64Encode(box.nonce),
      'auth_tag': base64Encode(box.mac.bytes),
      'ciphertext': base64Encode(box.cipherText),
    };

    return Uint8List.fromList(utf8.encode(jsonEncode(envelope)));
  }

  /// Valida, descifra y verifica integridad de un paquete `.mnx`.
  Future<({MnxBackupPayload payload, int keyVersion})> decode({
    required Uint8List bytes,
    required String passphrase,
  }) async {
    if (bytes.isEmpty) {
      throw const MnxBackupFormatException('El archivo de backup está vacío.');
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } catch (e) {
      throw MnxBackupFormatException(
        'El archivo .mnx no tiene un formato JSON válido.',
        cause: e,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const MnxBackupFormatException(
        'La cabecera del backup .mnx está corrupta.',
      );
    }

    final format = decoded['format'];
    if (format != formatId) {
      throw MnxBackupFormatException(
        'Formato de backup no reconocido: "$format".',
      );
    }

    final contractVersion = decoded['contract_version'];
    if (contractVersion is! int ||
        contractVersion < 1 ||
        contractVersion > MnxBackupPayload.currentContractVersion) {
      throw MnxBackupVersionException(
        'Versión de backup incompatible: $contractVersion.',
      );
    }

    final keyVersion = decoded['key_version'];
    if (keyVersion is! int || keyVersion <= 0) {
      throw MnxBackupVersionException(
        'key_version inválido en backup: $keyVersion.',
      );
    }

    final rawKdf = decoded['kdf'];
    if (rawKdf is! Map) {
      throw const MnxBackupFormatException('Faltan parámetros KDF en el backup.');
    }
    final ZkKdfParameters kdf;
    try {
      kdf = ZkKdfParameters.fromJson(Map<String, dynamic>.from(rawKdf));
    } catch (e) {
      throw MnxBackupFormatException('Parámetros KDF inválidos.', cause: e);
    }

    final salt = _decodeBase64Field(decoded, 'salt');
    final iv = _decodeBase64Field(decoded, 'iv');
    final authTag = _decodeBase64Field(decoded, 'auth_tag');
    final ciphertext = _decodeBase64Field(decoded, 'ciphertext');

    if (iv.length != 12 || authTag.length != 16) {
      throw const MnxBackupCorruptionException(
        'Nonce o etiqueta de autenticación con longitud inválida.',
      );
    }

    final aad = _buildAad(
      contractVersion: contractVersion,
      keyVersion: keyVersion,
      kdf: kdf,
    );

    final SecretKey key;
    try {
      key = await ZkKdf.deriveKek(
        password: passphrase,
        salt: salt,
        parameters: kdf,
      );
    } catch (e) {
      throw MnxBackupDecryptionException(
        'No se pudo derivar la clave del backup.',
        cause: e,
      );
    }

    final List<int> compressed;
    try {
      compressed = await _aesGcm.decrypt(
        SecretBox(ciphertext, nonce: iv, mac: Mac(authTag)),
        secretKey: key,
        aad: aad,
      );
    } on SecretBoxAuthenticationError catch (e) {
      throw MnxBackupDecryptionException(
        'Contraseña incorrecta o archivo .mnx alterado.',
        cause: e,
      );
    } finally {
      key.destroy();
    }

    final Map<String, dynamic> inner;
    try {
      final rawInner = utf8.decode(gzip.decode(compressed));
      final parsed = jsonDecode(rawInner);
      if (parsed is! Map<String, dynamic>) {
        throw const MnxBackupCorruptionException('Contenido interno inválido.');
      }
      inner = parsed;
    } on MnxBackupException {
      rethrow;
    } catch (e) {
      throw MnxBackupCorruptionException(
        'El contenido comprimido del backup está dañado.',
        cause: e,
      );
    }

    final expectedSha = inner['payload_sha256'];
    final rawPayload = inner['payload'];
    if (expectedSha is! String || rawPayload is! Map) {
      throw const MnxBackupCorruptionException(
        'Falta checksum o payload interno en el backup.',
      );
    }

    final payloadMap = Map<String, dynamic>.from(rawPayload);
    final payload = MnxBackupPayload.fromJson(payloadMap);
    final actualDigest =
        await _sha256.hash(utf8.encode(jsonEncode(payloadMap)));
    final actualSha = _toHex(actualDigest.bytes);
    if (actualSha != expectedSha) {
      throw const MnxBackupCorruptionException(
        'Verificación SHA-256 fallida: el payload del backup está corrupto.',
      );
    }

    return (payload: payload, keyVersion: keyVersion);
  }

  Uint8List _buildAad({
    required int contractVersion,
    required int keyVersion,
    required ZkKdfParameters kdf,
  }) =>
      Uint8List.fromList(
        utf8.encode(
          '$formatId|$contractVersion|$keyVersion|${kdf.algorithm.wireName}|${kdf.version}',
        ),
      );

  Uint8List _decodeBase64Field(Map<String, dynamic> map, String key) {
    final raw = map[key];
    if (raw is! String || raw.isEmpty) {
      throw MnxBackupFormatException('Falta el campo $key en el backup.');
    }
    try {
      return base64Decode(raw);
    } catch (e) {
      throw MnxBackupFormatException(
        'El campo $key no es Base64 válido.',
        cause: e,
      );
    }
  }

  String _toHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Servicio de exportación e importación transaccional sobre [MedNexoDatabase].
class LocalBackupService {
  LocalBackupService({
    MnxBackupCodec? codec,
  }) : _codec = codec ?? MnxBackupCodec();

  final MnxBackupCodec _codec;

  /// Extrae un [MnxBackupPayload] v2 desde [db] excluyendo vectores
  /// regenerables y cualquier dato de clave/recuperación.
  Future<MnxBackupPayload> extractPayload(MedNexoDatabase db) async {
    Future<List<Map<String, dynamic>>> selectTable(String table) async {
      final rows = await db.customSelect('SELECT * FROM $table').get();
      return rows
          .map((row) => Map<String, dynamic>.from(row.data))
          .toList(growable: false);
    }

    return MnxBackupPayload(
      contractVersion: MnxBackupPayload.currentContractVersion,
      exportedAt: DateTime.now().toUtc(),
      patients: await selectTable('patients'),
      encounters: await selectTable('encounters'),
      templates: await selectTable('templates'),
      templateVersions: await selectTable('template_versions'),
      notes: await selectTable('notes'),
      noteFieldValues: await selectTable('note_field_values'),
      noteFragments: await selectTable('note_fragments'),
      userCalculators: await selectTable('user_calculators'),
    );
  }

  /// Exporta [db] a bytes cifrados `.mnx` con Argon2id + AES-256-GCM.
  Future<Uint8List> exportToBytes({
    required MedNexoDatabase db,
    required String passphrase,
    int keyVersion = 1,
    ZkKdfParameters? kdf,
  }) async {
    final payload = await extractPayload(db);
    return _codec.encode(
      payload: payload,
      passphrase: passphrase,
      keyVersion: keyVersion,
      kdf: kdf,
    );
  }

  /// Exporta [db] directamente a un archivo `.mnx` en disco.
  Future<File> exportToFile({
    required MedNexoDatabase db,
    required File destination,
    required String passphrase,
    int keyVersion = 1,
    ZkKdfParameters? kdf,
  }) async {
    final bytes = await exportToBytes(
      db: db,
      passphrase: passphrase,
      keyVersion: keyVersion,
      kdf: kdf,
    );
    await destination.parent.create(recursive: true);
    return destination.writeAsBytes(bytes, flush: true);
  }

  /// Valida, descifra y restaura un backup `.mnx` en [db] de forma atómica.
  ///
  /// Si la contraseña, la versión o la integridad fallan, [db] no sufre
  /// ninguna modificación.
  Future<BackupRestoreSummary> restoreFromBytes({
    required MedNexoDatabase db,
    required Uint8List bytes,
    required String passphrase,
  }) async {
    final decoded = await _codec.decode(bytes: bytes, passphrase: passphrase);
    final payload = decoded.payload;

    await db.transaction(() async {
      // 1. Pacientes
      for (final row in payload.patients) {
        await db.customStatement(
          '''
          INSERT OR REPLACE INTO patients (
            id, display_name, first_names, last_names, document_type,
            document_number, birth_date, sex, phone, email, address, notes,
            is_placeholder, created_at, updated_at, deleted_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            row['id'],
            row['display_name'],
            row['first_names'],
            row['last_names'],
            row['document_type'],
            row['document_number'],
            row['birth_date'],
            row['sex'],
            row['phone'],
            row['email'],
            row['address'],
            row['notes'],
            row['is_placeholder'] ?? 0,
            row['created_at'],
            row['updated_at'],
            row['deleted_at'],
          ],
        );
      }

      // 2. Encuentros
      for (final row in payload.encounters) {
        await db.customStatement(
          '''
          INSERT OR REPLACE INTO encounters (
            id, patient_id, occurred_at, type, reason, specialty, location,
            created_at, updated_at, deleted_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            row['id'],
            row['patient_id'],
            row['occurred_at'],
            row['type'],
            row['reason'],
            row['specialty'],
            row['location'],
            row['created_at'],
            row['updated_at'],
            row['deleted_at'],
          ],
        );
      }

      // 3. Plantillas y versiones (v2 con anchors_json y layout_json)
      for (final row in payload.templates) {
        await db.customStatement(
          '''
          INSERT OR REPLACE INTO templates (
            id, slug, origin, current_version, archived_at, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            row['id'],
            row['slug'],
            row['origin'],
            row['current_version'],
            row['archived_at'],
            row['created_at'],
            row['updated_at'],
          ],
        );
      }

      for (final row in payload.templateVersions) {
        await db.customStatement(
          '''
          INSERT OR REPLACE INTO template_versions (
            id, template_id, version, contract_version, slug, language, title,
            description, sections_json, fields_json, anchors_json, layout_json,
            source_image_ref, source_text, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            row['id'],
            row['template_id'],
            row['version'],
            row['contract_version'] ?? 1,
            row['slug'],
            row['language'] ?? 'es',
            row['title'],
            row['description'],
            row['sections_json'] ?? '[]',
            row['fields_json'] ?? '[]',
            row['anchors_json'] ?? '[]',
            row['layout_json'],
            row['source_image_ref'],
            row['source_text'],
            row['created_at'],
          ],
        );
      }

      // 4. Notas, valores de campos y fragmentos
      for (final row in payload.notes) {
        await db.customStatement(
          '''
          INSERT OR REPLACE INTO notes (
            id, patient_id, encounter_id, template_id, template_version,
            contract_version, title, status, created_at, updated_at, deleted_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            row['id'],
            row['patient_id'] ?? kPlaceholderPatientId,
            row['encounter_id'],
            row['template_id'],
            row['template_version'],
            row['contract_version'] ?? 2,
            row['title'],
            row['status'],
            row['created_at'],
            row['updated_at'],
            row['deleted_at'],
          ],
        );
      }

      for (final row in payload.noteFieldValues) {
        await db.customStatement(
          '''
          INSERT OR REPLACE INTO note_field_values (
            note_id, field_key, field_type, value_json, searchable_text, source
          ) VALUES (?, ?, ?, ?, ?, ?)
          ''',
          [
            row['note_id'],
            row['field_key'],
            row['field_type'],
            row['value_json'],
            row['searchable_text'] ?? '',
            row['source'] ?? 'manual',
          ],
        );
      }

      for (final row in payload.noteFragments) {
        await db.customStatement(
          '''
          INSERT OR REPLACE INTO note_fragments (
            id, note_id, text, start_offset, end_offset, source, confidence,
            field_key, bbox_json, page, order_index, revision, deleted_at,
            created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            row['id'],
            row['note_id'],
            row['text'],
            row['start_offset'],
            row['end_offset'],
            row['source'] ?? 'manual',
            row['confidence'],
            row['field_key'],
            row['bbox_json'],
            row['page'],
            row['order_index'] ?? 0,
            row['revision'] ?? 0,
            row['deleted_at'],
            row['created_at'],
            row['updated_at'],
          ],
        );
      }

      // 5. Calculadoras de usuario
      for (final row in payload.userCalculators) {
        await db.customStatement(
          '''
          INSERT OR REPLACE INTO user_calculators (
            id, version, definition_json, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?)
          ''',
          [
            row['id'],
            row['version'],
            row['definition_json'],
            row['created_at'],
            row['updated_at'],
          ],
        );
      }

      // 6. Reconstruir índices FTS5 locales para notas y pacientes restaurados
      await db.customStatement('DELETE FROM notes_fts');
      await db.customStatement('''
        INSERT INTO notes_fts (note_id, title, body)
        SELECT n.id,
               n.title,
               coalesce((
                 SELECT group_concat(v.searchable_text, ' ')
                 FROM note_field_values v
                 WHERE v.note_id = n.id
               ), '')
        FROM notes n
        WHERE n.deleted_at IS NULL
      ''');

      await db.customStatement('DELETE FROM patients_fts');
      await db.customStatement('''
        INSERT INTO patients_fts (patient_id, display_name, document_number)
        SELECT p.id,
               p.display_name,
               coalesce(p.document_number, '')
        FROM patients p
        WHERE p.deleted_at IS NULL
      ''');
    });

    return BackupRestoreSummary(
      patientsCount: payload.patients.length,
      encountersCount: payload.encounters.length,
      templatesCount: payload.templates.length,
      notesCount: payload.notes.length,
      fragmentsCount: payload.noteFragments.length,
      calculatorsCount: payload.userCalculators.length,
      migratedFromV1: payload.migratedFromV1,
      keyVersion: decoded.keyVersion,
    );
  }

  /// Restaura desde un archivo `.mnx` en disco.
  Future<BackupRestoreSummary> restoreFromFile({
    required MedNexoDatabase db,
    required File source,
    required String passphrase,
  }) async {
    if (!await source.exists()) {
      throw const MnxBackupFormatException(
        'El archivo .mnx seleccionado no existe.',
      );
    }
    final bytes = await source.readAsBytes();
    return restoreFromBytes(db: db, bytes: bytes, passphrase: passphrase);
  }
}
