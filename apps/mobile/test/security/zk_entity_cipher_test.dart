import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/security/security.dart';

class _FixedRandom implements ZkSecureRandom {
  _FixedRandom(this.byte);

  final int byte;

  @override
  Uint8List nextBytes(int length) =>
      Uint8List.fromList(List<int>.filled(length, byte));
}

ZkMasterKey _masterKey({int keyVersion = 1}) => ZkMasterKey.fromBytes(
      List<int>.generate(32, (i) => (i * 7 + keyVersion) & 0xff),
      keyVersion: keyVersion,
    );

EncryptedEntity _copyBlob(
  EncryptedEntity blob, {
  String? entityId,
  int? version,
  int? keyVersion,
  Uint8List? ciphertext,
}) =>
    EncryptedEntity(
      entityType: blob.entityType,
      entityId: entityId ?? blob.entityId,
      version: version ?? blob.version,
      keyVersion: keyVersion ?? blob.keyVersion,
      iv: blob.iv,
      ciphertext: ciphertext ?? blob.ciphertext,
      authTag: blob.authTag,
      updatedAt: blob.updatedAt,
      deletedAt: blob.deletedAt,
    );

void main() {
  group('ZkEntityCipher', () {
    test('cifra/descifra y usa un IV distinto en cada escritura', () async {
      final cipher = ZkEntityCipher(
        userId: 'user-1',
        masterKey: _masterKey(),
        nonceTracker: ZkNonceTracker(),
      );
      final seen = <String>{};

      for (var version = 1; version <= 20; version++) {
        final blob = await cipher.encrypt(
          entityType: ZkEntityType.note,
          entityId: 'note-1',
          version: version,
          payload: {'title': 'Evolución', 'version': version},
        );
        expect(blob.iv, hasLength(12));
        expect(blob.authTag, hasLength(16));
        expect(seen.add(base64Encode(blob.iv)), isTrue);

        final clear = await cipher.decrypt(blob);
        expect(clear, {'title': 'Evolución', 'version': version});
      }
    });

    test('detecta reutilización de IV con un RNG defectuoso', () async {
      final cipher = ZkEntityCipher(
        userId: 'user-1',
        masterKey: _masterKey(),
        random: _FixedRandom(7),
        nonceTracker: ZkNonceTracker(),
      );

      await cipher.encrypt(
        entityType: ZkEntityType.note,
        entityId: 'note-1',
        version: 1,
        payload: {'title': 'A'},
      );

      await expectLater(
        () => cipher.encrypt(
          entityType: ZkEntityType.note,
          entityId: 'note-1',
          version: 2,
          payload: {'title': 'B'},
        ),
        throwsA(isA<ZkNonceReuseException>()),
      );
    });

    test('falla si cambia la AAD (usuario, entidad, versión o key_version)',
        () async {
      final cipher = ZkEntityCipher(
        userId: 'user-1',
        masterKey: _masterKey(),
      );
      final blob = await cipher.encrypt(
        entityType: ZkEntityType.note,
        entityId: 'note-1',
        version: 1,
        payload: {'title': 'Confidencial'},
      );

      await expectLater(
        () => cipher.decrypt(_copyBlob(blob, entityId: 'note-2')),
        throwsA(isA<ZkAuthenticationException>()),
      );
      await expectLater(
        () => cipher.decrypt(_copyBlob(blob, version: 2)),
        throwsA(isA<ZkAuthenticationException>()),
      );

      final otherUserCipher = ZkEntityCipher(
        userId: 'user-2',
        masterKey: _masterKey(),
      );
      await expectLater(
        () => otherUserCipher.decrypt(blob),
        throwsA(isA<ZkAuthenticationException>()),
      );
    });

    test('falla si se intercambian blobs de dos entidades', () async {
      final cipher = ZkEntityCipher(
        userId: 'user-1',
        masterKey: _masterKey(),
      );
      final a = await cipher.encrypt(
        entityType: ZkEntityType.patient,
        entityId: 'patient-a',
        version: 1,
        payload: {'display_name': 'Paciente A'},
      );
      final b = await cipher.encrypt(
        entityType: ZkEntityType.patient,
        entityId: 'patient-b',
        version: 1,
        payload: {'display_name': 'Paciente B'},
      );

      // Simula un servidor malicioso que mueve el ciphertext de A al id de B.
      final swapped = EncryptedEntity(
        entityType: b.entityType,
        entityId: b.entityId,
        version: b.version,
        keyVersion: b.keyVersion,
        iv: a.iv,
        ciphertext: a.ciphertext,
        authTag: a.authTag,
        updatedAt: a.updatedAt,
      );
      await expectLater(
        () => cipher.decrypt(swapped),
        throwsA(isA<ZkAuthenticationException>()),
      );
    });

    test('falla si el ciphertext se altera', () async {
      final cipher = ZkEntityCipher(
        userId: 'user-1',
        masterKey: _masterKey(),
      );
      final blob = await cipher.encrypt(
        entityType: ZkEntityType.note,
        entityId: 'note-1',
        version: 1,
        payload: {'title': 'Integridad'},
      );
      final tampered = Uint8List.fromList(blob.ciphertext)..[0] ^= 0xff;
      await expectLater(
        () => cipher.decrypt(_copyBlob(blob, ciphertext: tampered)),
        throwsA(isA<ZkAuthenticationException>()),
      );
    });

    test('soporta rotación con key_version anterior durante la ventana',
        () async {
      final oldKey = _masterKey(keyVersion: 1);
      final newKey = _masterKey(keyVersion: 2);
      final oldCipher = ZkEntityCipher(
        userId: 'user-1',
        masterKey: oldKey,
      );
      final oldBlob = await oldCipher.encrypt(
        entityType: ZkEntityType.note,
        entityId: 'note-1',
        version: 1,
        payload: {'title': 'Antigua'},
      );
      expect(oldBlob.keyVersion, 1);

      final rotatingCipher = ZkEntityCipher(
        userId: 'user-1',
        masterKey: newKey,
        previousMasterKeys: {1: oldKey},
      );
      expect(
        await rotatingCipher.decrypt(oldBlob),
        {'title': 'Antigua'},
      );
      final newBlob = await rotatingCipher.encrypt(
        entityType: ZkEntityType.note,
        entityId: 'note-1',
        version: 2,
        payload: {'title': 'Nueva'},
      );
      expect(newBlob.keyVersion, 2);

      await expectLater(
        () => oldCipher.decrypt(newBlob),
        throwsA(isA<ZkKeyVersionUnavailableException>()),
      );
    });

    test('serializa el blob sin título, texto ni claves', () async {
      const marker = 'MARCADOR-CLINICO-SECRETO';
      final cipher = ZkEntityCipher(
        userId: 'user-1',
        masterKey: _masterKey(),
      );
      final blob = await cipher.encrypt(
        entityType: ZkEntityType.note,
        entityId: 'note-1',
        version: 3,
        payload: {'title': marker, 'text': '$marker-2'},
      );
      final json = jsonEncode(blob.toJson());
      expect(json, isNot(contains(marker)));
      expect(json, isNot(contains('MARCADOR')));
      expect(json, isNot(contains('"title":')));
      expect(json, isNot(contains('"text":')));

      final roundtrip = EncryptedEntity.fromJson(
        Map<String, dynamic>.from(jsonDecode(json) as Map),
      );
      expect(roundtrip.toJson(), blob.toJson());
      expect(await cipher.decrypt(roundtrip), {
        'title': marker,
        'text': '$marker-2',
      });
    });

    test('la serialización JSON es canónica e independiente del orden',
        () {
      final a = zkCanonicalJsonEncode({
        'z': 1,
        'a': {'y': 2, 'b': [3, {'d': 4, 'c': 5}]},
      });
      final b = zkCanonicalJsonEncode({
        'a': {'b': [3, {'c': 5, 'd': 4}], 'y': 2},
        'z': 1,
      });
      expect(a, b);
      expect(a.indexOf('"a"'), lessThan(a.indexOf('"z"')));
    });

    test('rechaza metadatos de blob inválidos', () {
      expect(
        () => EncryptedEntity.fromJson({
          'entity_type': 'patient',
          'entity_id': 'p1',
          'version': 1,
          'key_version': 1,
          'iv': base64Encode(Uint8List(11)),
          'ciphertext': base64Encode(Uint8List.fromList([1, 2, 3])),
          'auth_tag': base64Encode(Uint8List(16)),
          'updated_at': DateTime.utc(2026).toIso8601String(),
        }),
        throwsA(isA<ZkFormatException>()),
      );
    });
  });
}
