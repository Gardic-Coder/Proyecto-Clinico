# Cifrado Zero-Knowledge de entidades clínicas

Implementación del issue [#251](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/251),
alineada con el [ADR 0018](adr/0018-pwa-ios-nube-zero-knowledge.md). El módulo
vive en `apps/mobile/lib/security/` y no depende de la UI ni del cliente HTTP:
la integración con almacenamiento y sincronización corresponde a #253/#254/#266.

## 1. Alcance

Incluido:

- Derivación de la KEK desde la contraseña con parámetros versionados.
- Generación y envoltura de la MK de 256 bits.
- Clave independiente por entidad y cifrado autenticado AES-256-GCM.
- AAD canónica y `key_version` para rotación.
- Detección fail-closed de reutilización de IV.
- Codec para `Patient`, `Encounter`, `Note`, `NoteFragment`, `Template` y
  `TemplateAnchor`.
- Custodia local del envelope (Keystore/Keychain) mediante
  `SecureKeyValueStore`.

Fuera de alcance:

- Transporte, tablas `encrypted_entities`, cuotas y resolución de conflictos
  (#253/#254).
- Almacenamiento seguro web no extraíble (#250).
- Migración de las notas locales existentes al modelo v2.

### 1.1 Frase de recuperación y rotación de MK (#252)

Implementado en `zk_recovery_phrase.dart` y `zk_recovery_and_rotation.dart`:

- **Frase de 24 palabras:** codifica 256 bits de entropía + checksum SHA-256 de
  8 bits (264 bits = 24 × 11 bits, diccionario de 2048 palabras).
- **Envoltura de recuperación:** `ZkRecoveryEnvelope` guarda `wrapped_mk_recovery`
  con AAD de dominio `context = recovery` y un blob centinela verificable; el
  servidor jamás conoce la frase ni la MK en claro.
- **Pérdida irreversible:** si el usuario pierde tanto su contraseña como la
  frase de 24 palabras, los datos cifrados ZK son irrecuperables (no existe
  recuperación por soporte).
- **Rotación de MK (`key_version`):** `ZkKeyRing` y `ZkRecoveryAndRotationService`
  incrementan `key_version`, mantienen acceso a blobs de versiones previas
  durante la ventana de gracia definida y permiten recifrado perezoso o por
  lotes (`reencryptBatch`), junto con revocación de sesiones, rate limiting y
  auditoría PII-free.

## 2. Jerarquía de claves

```text
password + salt (16 B, aleatorio por usuario)
      │  Argon2id v1 (o PBKDF2-HMAC-SHA256 v1 en web)
      ▼
     KEK (32 B) ──AES-256-GCM / AAD de wrap──► MK (32 B aleatorios)
                                                 │
                                                 │ HKDF-SHA256
                                                 │ salt = user_id
                                                 │ info = entity_type || 0x00 || entity_id
                                                 ▼
                                            entity_key (32 B)
                                                 │
                                                 │ AES-256-GCM, IV 12 B aleatorio
                                                 │ AAD = user_id | entity_type | entity_id | version | key_version
                                                 ▼
                                          blob cifrado (servidor)
```

La MK solo existe en RAM y dentro de `wrapped_mk`. La KEK nunca se persiste. El
servidor puede almacenar el envelope, pero no puede reconstruir la MK sin la
contraseña.

### 2.1 Parámetros KDF

| Versión | Algoritmo | Parámetros | Uso |
|---|---|---|---|
| `argon2id` v1 | Argon2id v=19 | m=64 MiB, t=3, p=1, salida 32 B | Android, iOS y web con presupuesto suficiente |
| `pbkdf2-hmac-sha256` v1 | PBKDF2-HMAC-SHA256 | 600.000 iteraciones, salida 32 B | Fallback web documentado |

Ambas versiones usan salt de 16 bytes. `ZkKdfParameters.validate()` rechaza
versiones desconocidas, salts fuera de rango, Argon2id con menos de 32 MiB y
PBKDF2 con menos de 600.000 iteraciones: no se puede degradar la seguridad en
silencio al leer un envelope remoto.

El fallback web se selecciona explícitamente al aprovisionar o al migrar; nunca
se activa solo porque Argon2id sea lento. Ver §7 para el procedimiento de
medición y el presupuesto.

## 3. Formatos

### 3.1 Envelope de la MK

```json
{
  "kdf": {
    "algorithm": "argon2id",
    "version": 1,
    "memory_kib": 65536,
    "iterations": 3,
    "parallelism": 1,
    "hash_length": 32,
    "salt_length": 16
  },
  "salt": "<base64 16 B>",
  "key_version": 1,
  "wrapped_mk": {
    "iv": "<base64 12 B>",
    "ciphertext": "<base64 32 B>",
    "auth_tag": "<base64 16 B>"
  }
}
```

La AAD de envoltura es
`mednexo-zk-wrap-v1|password|user_id|key_version`. El contexto `password`
separa este blob del futuro blob de recuperación (`recovery`, #252).

El envelope **no** contiene la MK, la KEK, la contraseña ni la frase de
recuperación. Puede almacenarse en el servidor y en el almacén seguro local.

### 3.2 Blob de entidad

Sigue el contrato del ADR 0018 §2.5:

```json
{
  "entity_type": "note",
  "entity_id": "018f...",
  "version": 7,
  "key_version": 1,
  "iv": "<base64 12 B>",
  "ciphertext": "<base64>",
  "auth_tag": "<base64 16 B>",
  "size_bytes": 1234,
  "updated_at": "2026-12-06T12:00:00.000Z",
  "deleted_at": null
}
```

`entity_type` admitido: `patient`, `encounter`, `note`, `fragment`,
`template`, `anchor`. `version` es la versión monotónica de la entidad y debe
ser > 0; se pasa explícitamente porque los modelos locales todavía no la
persisten (#253). `size_bytes` se valida contra el ciphertext al deserializar.

### 3.3 Serialización canónica

Antes de cifrar, el payload se serializa con `zkCanonicalJsonEncode`, que ordena
las claves de todos los mapas. Así el mismo payload produce los mismos bytes y
los vectores de test no dependen del orden de inserción. Los arrays conservan su
orden.

## 4. API

```dart
import 'package:mednexo/security/security.dart';

final service = ZkMasterKeyService();

// Registro: genera salt + MK y devuelve el envelope publicable.
final provisioned = await service.provision(
  userId: userId,
  password: password,
);

// Login: deriva la KEK y desenvuelve la MK.
final masterKey = await service.unlock(
  userId: userId,
  password: password,
  envelope: provisioned.envelope,
);

final cipher = ZkEntityCipher(
  userId: userId,
  masterKey: masterKey,
  nonceTracker: ZkNonceTracker(),
);
final codec = ZkClinicalEntityCodec(cipher);

final blob = await codec.encryptNote(note, version: 3);
final restored = await codec.decryptNote(blob);
```

Persistencia del envelope en Android/iOS:

```dart
final store = SecureZkKeyStore(secureStore: secureKeyValueStore);
await store.save(userId, provisioned.envelope);
final envelope = await store.load(userId);
```

Cambio de contraseña (re-envuelve la misma MK; no recifra entidades):

```dart
final newEnvelope = await service.changePassword(
  userId: userId,
  envelope: currentEnvelope,
  currentPassword: currentPassword,
  newPassword: newPassword,
);
```

Rotación de MK: se crea una `ZkMasterKey` con `keyVersion: 2` y se pasa la
anterior en `previousMasterKeys`. Los blobs con `key_version: 1` siguen
descifrándose durante la ventana; las escrituras nuevas usan la versión 2.

## 5. Propiedades de seguridad y modelo de amenaza

Cubre:

- **Servidor o backup comprometido:** solo obtiene ciphertext, IV, tag,
  metadatos mínimos y el envelope. Sin contraseña no hay MK.
- **Blob swapping:** mover un blob a otro usuario, entidad, versión o
  `key_version` falla por la AAD y por la clave HKDF por entidad.
- **Manipulación:** cualquier cambio en ciphertext, tag, IV o AAD falla la
  autenticación GCM (`ZkAuthenticationException`).
- **Contraseña incorrecta:** falla al desenvolver la MK
  (`ZkWrongPasswordException`); no se distingue de un envelope manipulado.
- **Reutilización de IV:** un RNG defectuoso o un nonce repetido lanza
  `ZkNonceReuseException` antes de cifrar el segundo mensaje.
- **Fugas accidentales:** `toString()` de la MK y de los blobs está redactado;
  los errores no incluyen contraseña, claves ni texto clínico.

No cubre:

- **Metadatos:** tipo, tamaño y timestamps permiten inferir actividad. El
  padding/bucketización se evalúa en #250/#253.
- **Compromiso del dispositivo desbloqueado:** la MK está en RAM y la app puede
  leer el texto. El modelo asume un endpoint confiable mientras está en uso.
- **Contraseña débil:** Argon2id enlentece el ataque, no lo elimina. La política
  de contraseñas y el rate limit pertenecen a autenticación.
- **Coerción o malware con acceso al proceso:** fuera del modelo ZK.
- **Pérdida simultánea de contraseña y frase:** sin recovery (#252), los datos
  son irrecuperables. Debe advertirse en onboarding.

Reglas operativas:

- La KEK, las claves de entidad y los buffers de plaintext se destruyen o
  sobrescriben con ceros en cuanto termina la operación. La MK se destruye al
  cerrar sesión cuando se integre el ciclo de vida (#253).
- Nunca registrar `password`, `masterKey`, `kek`, `entityKey`, `ciphertext`
  descifrado ni el payload clínico.
- No incluir claves en telemetría, crash reports ni cachés de imágenes/texto.
- El envelope puede registrarse solo con `kdf.algorithm` y `key_version`, nunca
  con `wrapped_mk` completo.
- La `ZkNonceTracker` es un guard de proceso, no un registro persistente de
  nonces.

## 6. Pruebas

`apps/mobile/test/security/` cubre:

- Argon2id RFC 9106 §5.3, PBKDF2-HMAC-SHA256, HKDF RFC 5869 caso 1 y
  AES-256-GCM NIST.
- Wrap/unwrap correcto, contraseña incorrecta, AAD de otro usuario/contexto,
  ciphertext alterado.
- IV distinto por escritura y detección de reutilización con RNG fijo.
- AAD incorrecta, versión incorrecta, blob intercambiado y ciphertext alterado.
- Ida y vuelta de las seis entidades, rechazo de tipo cruzado y rotación de
  `key_version`.
- Ausencia de texto clínico, MK y contraseña en el JSON serializado.
- Round-trip del envelope en `InMemoryZkKeyStore`.

Ejecutar:

```bash
cd apps/mobile
flutter analyze
flutter test test/security
flutter test            # suite completa
```

## 7. Benchmarks de KDF

Objetivo del ADR: Argon2id v1 en ~250–500 ms en un Android de gama media y en
Safari iOS. Si Safari no cumple, se documenta el uso de PBKDF2-HMAC-SHA256 v1
con ≥600.000 iteraciones.

### 7.1 Procedimiento

Escritorio/CI (referencia, no sustituye al dispositivo):

```bash
cd apps/mobile
dart run tool/zk_kdf_benchmark.dart 5
```

Android/iOS real:

```bash
cd apps/mobile
flutter test integration_test/zk_kdf_benchmark_test.dart -d <device-id>
```

El test imprime líneas `ZK_BENCHMARK <algoritmo>: <ms>`. Se debe usar un
dispositivo de gama media (no un flagship) con la app en perfil `release` o
`profile`, batería > 50 % y sin cargas de fondo. Registrar: modelo, SoC, versión
de OS, versión de Flutter, algoritmo, mediana y rango.

Safari iOS: ejecutar la misma medición desde la PWA compilada con
`dart compile js`/`flutter build web`, en Safari real (no Chrome ni el webview
de otra app), con la pestaña en primer plano. Si Argon2id supera 500 ms de forma
consistente, el cliente web debe aprovisionar con `ZkKdfParameters.pbkdf2V1` y
dejar registrado el motivo.

### 7.2 Resultados

| Plataforma | Dispositivo | Algoritmo | Mediana | Rango | Fecha |
|---|---|---|---|---|---|
| Linux x64 (Dart JIT, referencia) | — | argon2id v1 (64 MiB, t=3, p=1) | 1036 ms | 1015–1085 ms | 2026-12-06 |
| Linux x64 (Dart JIT, referencia) | — | pbkdf2-hmac-sha256 v1 (600k) | 3275 ms | 3220–3321 ms | 2026-12-06 |
| Android gama media | **pendiente** | argon2id v1 | — | — | — |
| Safari iOS | **pendiente** | argon2id v1 | — | — | — |

La medición de escritorio usa la implementación Dart pura de
`package:cryptography` y sirve solo como línea base: no es representativa de un
dispositivo móvil ni de un build AOT. Mientras no existan las filas de Android y
Safari, el criterio de aceptación de benchmarks del issue #251 **no** está
completo. Si el dispositivo de gama media supera el presupuesto, las opciones
son: medir con aceleración nativa (plugin/FFI de Argon2id), ajustar
`memoryKiB`/`iterations` dentro de un mínimo aceptable y crear una nueva versión
de parámetros; nunca activar PBKDF2 en nativo sin documentarlo.

## 8. Checklist criptográfico

Revisión interna del diseño e implementación. La firma y la revisión externa
independiente quedan pendientes; una casilla marcada no equivale a una auditoría.

| # | Control | Estado |
|---|---|---|
| 1 | Argon2id v=19 con m=64 MiB, t=3, p=1 y salt de 16 B por usuario | ✅ |
| 2 | Parámetros KDF versionados y validados al leer el envelope | ✅ |
| 3 | PBKDF2-HMAC-SHA256 ≥600k solo como fallback documentado | ✅ |
| 4 | MK de 32 B generada con CSPRNG | ✅ |
| 5 | KEK deriva de la contraseña; nunca se persiste | ✅ |
| 6 | MK envuelta con AES-256-GCM y AAD de dominio | ✅ |
| 7 | Clave por entidad con HKDF-SHA256, salt=user_id, info=tipo\|\|0x00\|\|id | ✅ |
| 8 | AES-256-GCM con IV aleatorio de 96 bits y tag de 128 bits | ✅ |
| 9 | AAD incluye user_id, entity_type, entity_id, version y key_version | ✅ |
| 10 | IV único por escritura y detección fail-closed de reutilización | ✅ |
| 11 | Rotación de MK con convivencia de key_version | ✅ |
| 12 | Vectores de test RFC 9106, RFC 5869 y NIST | ✅ |
| 13 | Pruebas de blob swapping, AAD incorrecta y manipulación | ✅ |
| 14 | Seis entidades del modelo v2 con ida y vuelta | ✅ |
| 15 | Sin MK, KEK, recovery key ni plaintext en blobs/envelopes | ✅ |
| 16 | `toString` redactado y errores PII-free | ✅ |
| 17 | Envelope en Keystore/Keychain (Android/iOS) | ✅ |
| 18 | WebCrypto/IndexedDB no extraíble en web | ⏳ #250/#266 |
| 19 | Benchmark en Android de gama media | ⏳ pendiente |
| 20 | Benchmark en Safari iOS | ⏳ pendiente |
| 21 | Revisión criptográfica externa o checklist firmado | ⏳ pendiente |

Firma interna: ____________________  Fecha: __________

Revisor externo: __________________  Fecha: __________

## 9. Referencias

- [ADR 0018 — PWA/iOS, nube Zero-Knowledge y sincronización del modelo v2](adr/0018-pwa-ios-nube-zero-knowledge.md)
- [ADR 0017 — Modelo v2: paciente, fragmento y ancla](adr/0017-modelo-v2-paciente-fragmento-ancla.md)
- [ADR 0005 — Local-first cifrado](adr/0005-local-first-cifrado.md)
- [RFC 9106 — Argon2](https://www.rfc-editor.org/rfc/rfc9106)
- [RFC 5869 — HKDF](https://www.rfc-editor.org/rfc/rfc5869)
- [NIST SP 800-38D — GCM](https://csrc.nist.gov/pubs/sp/800/38/d/final)
