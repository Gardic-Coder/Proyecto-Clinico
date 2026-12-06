import 'dart:convert';
import 'dart:typed_data';

import 'zk_entity_type.dart';

/// Construcción canónica de Additional Authenticated Data (AAD).
///
/// Se usa UTF-8, IDs en formato canónico y enteros en decimal, sin espacios.
/// La AAD impide mover un blob entre usuarios, entidades, versiones o claves.
class ZkAad {
  ZkAad._();

  static const String _entityDomain = 'mednexo-zk-entity-v1';
  static const String _wrapDomain = 'mednexo-zk-wrap-v1';

  /// AAD de una entidad clínica.
  ///
  /// Formato: `mednexo-zk-entity-v1|user_id|entity_type|entity_id|version|key_version`.
  static Uint8List entity({
    required String userId,
    required ZkEntityType entityType,
    required String entityId,
    required int version,
    required int keyVersion,
  }) {
    _requireNonEmpty(userId, 'user_id');
    _requireNonEmpty(entityId, 'entity_id');
    _requirePositive(version, 'version');
    _requirePositive(keyVersion, 'key_version');
    return Uint8List.fromList(
      utf8.encode(
        '$_entityDomain|$userId|${entityType.wireName}|$entityId|$version|$keyVersion',
      ),
    );
  }

  /// AAD para envolver la MK con la KEK (o, en #252, con la recovery key).
  ///
  /// `context` separa dominios (`password`, `recovery`) para impedir que un
  /// blob envuelto se reutilice en otro flujo.
  static Uint8List masterKeyWrap({
    required String userId,
    required int keyVersion,
    required String context,
  }) {
    _requireNonEmpty(userId, 'user_id');
    _requireNonEmpty(context, 'context');
    _requirePositive(keyVersion, 'key_version');
    return Uint8List.fromList(
      utf8.encode(
        '$_wrapDomain|$context|$userId|$keyVersion',
      ),
    );
  }

  /// Identificador estable de clave de entidad para el detector de IV.
  static String entityKeyId({
    required ZkEntityType entityType,
    required String entityId,
    required int keyVersion,
  }) =>
      '$keyVersion|${entityType.wireName}|$entityId';

  static void _requireNonEmpty(String value, String name) {
    if (value.trim().isEmpty) {
      throw ArgumentError.value(value, name, 'No puede estar vacío.');
    }
  }

  static void _requirePositive(int value, String name) {
    if (value <= 0) {
      throw ArgumentError.value(value, name, 'Debe ser > 0.');
    }
  }
}
