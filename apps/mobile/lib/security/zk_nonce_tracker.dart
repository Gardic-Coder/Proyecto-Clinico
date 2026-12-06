import 'dart:convert';

import 'zk_exceptions.dart';

/// Detecta reutilización de IV dentro de la misma clave de entidad.
///
/// Un IV aleatorio de 96 bits hace que una colisión sea despreciable, pero el
/// tracker convierte un fallo de generación (RNG mal inyectado, bucles de
/// test, bug de plataforma) en un error fail-closed en lugar de cifrar dos
/// mensajes con el mismo nonce.
///
/// Es un guard de proceso: el estado vive solo en RAM y se reinicia al
/// arrancar la app. No sustituye a un RNG criptográfico ni persiste nonces.
class ZkNonceTracker {
  ZkNonceTracker({this.maxEntriesPerKey = 100000})
      : assert(maxEntriesPerKey > 0);

  final int maxEntriesPerKey;
  final Map<String, Set<String>> _seenByKey = <String, Set<String>>{};

  /// Registra el IV o lanza [ZkNonceReuseException].
  void register(String keyId, List<int> nonce) {
    final encoded = base64Encode(nonce);
    final seen = _seenByKey.putIfAbsent(keyId, () => <String>{});
    if (!seen.add(encoded)) {
      throw const ZkNonceReuseException();
    }
    if (seen.length > maxEntriesPerKey) {
      throw ZkNonceReuseException();
    }
  }

  /// Número de IVs registrados para una clave (diagnóstico/tests).
  int countFor(String keyId) => _seenByKey[keyId]?.length ?? 0;

  void clear() => _seenByKey.clear();
}
