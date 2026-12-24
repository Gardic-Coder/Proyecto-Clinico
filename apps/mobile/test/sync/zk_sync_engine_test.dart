import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:mednexo/security/zk_entity_cipher.dart';
import 'package:mednexo/security/zk_entity_type.dart';
import 'package:mednexo/security/zk_master_key.dart';
import 'package:mednexo/sync/sync_conflict_sheet.dart';
import 'package:mednexo/sync/zk_sync_engine.dart';
import 'package:mednexo/sync/zk_sync_models.dart';

ZkEntityCipher _sharedCipher({String userId = 'dr-sync-1'}) {
  final mk = ZkMasterKey.fromBytes(
    Uint8List.fromList(List<int>.generate(32, (i) => (i * 13 + 5) & 0xff)),
    keyVersion: 1,
  );
  return ZkEntityCipher(userId: userId, masterKey: mk);
}

void main() {
  group('ZkSyncEngine: convergencia, conflictos, backoff y migración (#254)',
      () {
    test('dos dispositivos convergen sin duplicar notas y sin texto plano en outbox',
        () async {
      final cloud = InMemoryZkSyncCloudServer();
      final devA = ZkSyncEngine(
        userId: 'dr-sync-1',
        cipher: _sharedCipher(),
        transport: cloud,
      );
      final devB = ZkSyncEngine(
        userId: 'dr-sync-1',
        cipher: _sharedCipher(),
        transport: cloud,
      );

      const secret = 'Paciente sintetico: disnea progresiva 48h';
      final queued = await devA.enqueueLocalChange(
        entityType: ZkEntityType.note,
        entityId: 'note-100',
        payload: {
          'id': 'note-100',
          'title': 'Consulta neumología',
          'values': {'motivo': secret},
        },
      );

      // Verificación estricta: cero texto plano en outbox serializado ni toString().
      expect(jsonEncode(queued.toJson()), isNot(contains(secret)));
      expect(queued.toString(), isNot(contains(secret)));

      final repA = await devA.syncNow();
      expect(repA.pushedCount, equals(1));
      expect(devA.pendingOutbox, isEmpty);

      final repB = await devB.syncNow();
      expect(repB.pulledCount, equals(1));
      expect(devB.localSnapshot.length, equals(1));
      expect(
        devB.localSnapshot['note:note-100']?.payload['values']['motivo'],
        equals(secret),
      );

      // Re-sync idempotente no duplica entidades.
      final repB2 = await devB.syncNow();
      expect(repB2.pulledCount, equals(0));
      expect(devB.localSnapshot.length, equals(1));
    });

    test('ediciones offline en campos disjuntos de una nota hacen merge automático',
        () async {
      final cloud = InMemoryZkSyncCloudServer();
      final devA = ZkSyncEngine(
        userId: 'dr-sync-1',
        cipher: _sharedCipher(),
        transport: cloud,
      );
      final devB = ZkSyncEngine(
        userId: 'dr-sync-1',
        cipher: _sharedCipher(),
        transport: cloud,
      );

      // Estado base compartido v1
      await devA.enqueueLocalChange(
        entityType: ZkEntityType.note,
        entityId: 'note-merge',
        payload: {
          'id': 'note-merge',
          'title': 'SOAP',
          'values': {'subjetivo': 'Cefalea leve'},
        },
      );
      await devA.syncNow();
      await devB.syncNow();

      // A añade 'objetivo' y sincroniza; B añade 'plan' offline (sobre v1).
      await devA.enqueueLocalChange(
        entityType: ZkEntityType.note,
        entityId: 'note-merge',
        payload: {
          'id': 'note-merge',
          'title': 'SOAP',
          'values': {'subjetivo': 'Cefalea leve', 'objetivo': 'TA 120/80'},
        },
      );
      await devA.syncNow();

      await devB.enqueueLocalChange(
        entityType: ZkEntityType.note,
        entityId: 'note-merge',
        payload: {
          'id': 'note-merge',
          'title': 'SOAP',
          'values': {'subjetivo': 'Cefalea leve', 'plan': 'Paracetamol 1g'},
        },
      );
      final repB = await devB.syncNow();
      expect(repB.autoMergedCount, equals(1));
      expect(devB.pendingConflicts, isEmpty);

      await devA.syncNow();
      final valuesA =
          devA.localSnapshot['note:note-merge']?.payload['values'] as Map;
      expect(valuesA['objetivo'], equals('TA 120/80'));
      expect(valuesA['plan'], equals('Paracetamol 1g'));
    });

    test('colisión en NoteFragment crea conflicto y "conservar ambos" no pierde texto',
        () async {
      final cloud = InMemoryZkSyncCloudServer();
      final devA = ZkSyncEngine(
        userId: 'dr-sync-1',
        cipher: _sharedCipher(),
        transport: cloud,
      );
      final devB = ZkSyncEngine(
        userId: 'dr-sync-1',
        cipher: _sharedCipher(),
        transport: cloud,
      );

      await devA.enqueueLocalChange(
        entityType: ZkEntityType.fragment,
        entityId: 'frag-1',
        payload: {'id': 'frag-1', 'note_id': 'note-1', 'text': 'Texto base'},
      );
      await devA.syncNow();
      await devB.syncNow();

      await devA.enqueueLocalChange(
        entityType: ZkEntityType.fragment,
        entityId: 'frag-1',
        payload: {'id': 'frag-1', 'note_id': 'note-1', 'text': 'Edición A'},
      );
      await devA.syncNow();

      await devB.enqueueLocalChange(
        entityType: ZkEntityType.fragment,
        entityId: 'frag-1',
        payload: {'id': 'frag-1', 'note_id': 'note-1', 'text': 'Edición B'},
      );
      final repB = await devB.syncNow();
      expect(repB.conflictsCount, equals(1));
      expect(devB.status, ZkSyncStatus.conflictPending);

      await devB.resolveConflict(
        'fragment:frag-1',
        SyncConflictResolution.keepBoth,
      );
      await devB.syncNow();
      await devA.syncNow();

      // Ambos dispositivos conservan tanto Edición A como Edición B (en copia).
      expect(
        devA.localSnapshot['fragment:frag-1']?.payload['text'],
        equals('Edición A'),
      );
      expect(
        devA.localSnapshot['fragment:frag-1__conflict_copy']?.payload['text'],
        equals('Edición B'),
      );
    });

    test('tombstones propagan borrado en cascada de nota y fragmentos', () async {
      final cloud = InMemoryZkSyncCloudServer();
      final devA = ZkSyncEngine(
        userId: 'dr-sync-1',
        cipher: _sharedCipher(),
        transport: cloud,
      );
      final devB = ZkSyncEngine(
        userId: 'dr-sync-1',
        cipher: _sharedCipher(),
        transport: cloud,
      );

      await devA.enqueueLocalChange(
        entityType: ZkEntityType.note,
        entityId: 'n-del',
        payload: {'id': 'n-del', 'title': 'Temporal'},
      );
      await devA.enqueueLocalChange(
        entityType: ZkEntityType.fragment,
        entityId: 'f-del-1',
        payload: {'id': 'f-del-1', 'note_id': 'n-del', 'text': 'Frag 1'},
      );
      await devA.syncNow();
      await devB.syncNow();

      final count = await devA.deleteNoteWithCascadeTombstones('n-del');
      expect(count, equals(2));
      await devA.syncNow();
      await devB.syncNow();

      expect(devB.localSnapshot['note:n-del']?.deletedAt, isNotNull);
      expect(devB.localSnapshot['fragment:f-del-1']?.deletedAt, isNotNull);
    });

    test('sync interrumpida aplica backoff y reanuda sin duplicar entidades',
        () async {
      final cloud = InMemoryZkSyncCloudServer();
      var fakeNow = DateTime.utc(2026, 12, 23, 12, 0, 0);
      final engine = ZkSyncEngine(
        userId: 'dr-sync-1',
        cipher: _sharedCipher(),
        transport: cloud,
        clock: () => fakeNow,
      );

      await engine.enqueueLocalChange(
        entityType: ZkEntityType.patient,
        entityId: 'pat-1',
        payload: {'id': 'pat-1', 'alias': 'Paciente A'},
      );

      // Falla 1 vez -> aplaza con backoff de 2s.
      cloud.failNextRequests = 1;
      final first = await engine.syncNow();
      expect(first.deferredRetryCount, greaterThan(0));
      expect(engine.pendingOutbox, hasLength(1));
      expect(engine.pendingOutbox.first.attemptCount, equals(1));

      // Antes de que pase el backoff se respeta la espera.
      final tooSoon = await engine.syncNow();
      expect(tooSoon.pushedCount, equals(0));
      expect(tooSoon.deferredRetryCount, equals(1));

      // Avanzamos el reloj -> reanuda y completa sin duplicados.
      fakeNow = fakeNow.add(const Duration(seconds: 5));
      final resumed = await engine.syncNow();
      expect(resumed.pushedCount, equals(1));
      expect(engine.pendingOutbox, isEmpty);
      expect(cloud.latestForUser('dr-sync-1'), hasLength(1));
    });

    test('migración one-time v2 reanudable no pierde pacientes, notas ni fragmentos',
        () async {
      final cloud = InMemoryZkSyncCloudServer();
      final engine = ZkSyncEngine(
        userId: 'dr-sync-1',
        cipher: _sharedCipher(),
        transport: cloud,
      );

      final items = [
        const LocalV2MigrationItem(
          entityType: ZkEntityType.patient,
          entityId: 'p-1',
          payload: {'id': 'p-1', 'display_name': 'Paciente Uno'},
        ),
        const LocalV2MigrationItem(
          entityType: ZkEntityType.note,
          entityId: 'n-1',
          payload: {'id': 'n-1', 'title': 'Ingreso'},
        ),
        const LocalV2MigrationItem(
          entityType: ZkEntityType.fragment,
          entityId: 'f-1',
          payload: {'id': 'f-1', 'note_id': 'n-1', 'text': 'Signos estables'},
        ),
      ];

      // Interrupción simulada tras 2 entidades
      final partial = await engine.migrateLocalEntitiesV2(
        items,
        stopAfterForTest: 2,
      );
      expect(partial.completed, isFalse);
      expect(partial.migratedCount, equals(2));

      // Reanudación: salta los 2 ya migrados y migra el 3º sin duplicar
      final resumed = await engine.migrateLocalEntitiesV2(items);
      expect(resumed.completed, isTrue);
      expect(resumed.skippedAlreadyMigrated, equals(2));
      expect(resumed.migratedCount, equals(1));
      expect(cloud.latestForUser('dr-sync-1'), hasLength(3));
    });

    testWidgets('SyncStatusTile y showSyncConflictSheet permiten resolver conflictos',
        (tester) async {
      final cloud = InMemoryZkSyncCloudServer();
      final engine = ZkSyncEngine(
        userId: 'dr-sync-1',
        cipher: _sharedCipher(),
        transport: cloud,
        isMandatory: true,
      );

      // En PWA (isMandatory: true) no se puede desactivar.
      engine.setEnabled(false);
      expect(engine.isEnabled, isTrue);

      SyncConflictResolution? chosen;
      final sampleConflict = SyncConflict(
        entityType: ZkEntityType.note,
        entityId: 'n-ui',
        localPayload: const {'id': 'n-ui', 'title': 'Local'},
        remotePayload: const {'id': 'n-ui', 'title': 'Remota'},
        localVersion: 2,
        remoteVersion: 2,
        localUpdatedAt: DateTime.utc(2026, 12, 23),
        remoteUpdatedAt: DateTime.utc(2026, 12, 23),
        isRemoteTombstone: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            palette: MedNexoPalette.clinicalTeal,
            brightness: Brightness.light,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  SyncStatusTile(engine: engine),
                  ElevatedButton(
                    onPressed: () async {
                      chosen = await showSyncConflictSheet(
                        context,
                        conflict: sampleConflict,
                      );
                    },
                    child: const Text('Resolver'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('Nube ZK obligatoria'), findsOneWidget);
      await tester.tap(find.text('Resolver'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sync_conflict_keep_both')));
      await tester.pumpAndSettle();
      expect(chosen, SyncConflictResolution.keepBoth);
    });
  });
}
